#include "tpengine.h"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <exception>
#include <fstream>
#include <iterator>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/download_priority.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/peer_info.hpp>
#include <libtorrent/posix_disk_io.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/version.hpp>
#include <libtorrent/write_resume_data.hpp>

namespace {
// Where a player is reading a torrent.
struct Reading {
    int file = -1;
    int piece = -1;
};
} // namespace

struct TPSession {
    std::unique_ptr<lt::session> session;
    // Guards the two maps below.
    std::mutex lock;
    std::map<std::string, lt::torrent_handle> torrents;
    std::map<std::string, Reading> reading;
    std::deque<std::string> log;
    std::string savePath;
    std::string resumePath;
};

namespace {
void copyText(const std::string &text, char *target, int length) {
    if (target != nullptr && length > 0) {
        std::snprintf(target, static_cast<std::size_t>(length), "%s", text.c_str());
    }
}

std::string resumeFile(const TPSession &session, const std::string &key) {
    return session.resumePath + "/" + key + ".resume";
}

lt::torrent_handle find(TPSession *session, const char *key) {
    const std::lock_guard<std::mutex> guard(session->lock);
    const auto found = session->torrents.find(key);
    return found == session->torrents.end() ? lt::torrent_handle() : found->second;
}

int pieceAt(const lt::file_storage &files, lt::file_index_t file, std::int64_t offset) {
    return static_cast<int>((files.file_offset(file) + offset) / files.piece_length());
}

void useInterface(lt::settings_pack &pack, const std::string &name) {
    pack.set_str(lt::settings_pack::listen_interfaces,
                 name.empty() ? "0.0.0.0:6881,[::]:6881" : name + ":6881");
    pack.set_str(lt::settings_pack::outgoing_interfaces, name);
}

// One field of a tab separated line.
std::string field(std::string text) {
    for (char &letter : text) {
        if (letter == '\t' || letter == '\n' || letter == '\r') letter = ' ';
    }
    return text;
}

// Written beside the old file and then moved over it, so that a half written
// file never replaces a good one.
void writeFile(const std::string &path, const std::vector<char> &bytes) {
    const std::string temporary = path + ".new";
    {
        std::ofstream out(temporary, std::ios::binary | std::ios::trunc);
        out.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
        if (!out.good()) return;
    }
    std::rename(temporary.c_str(), path.c_str());
}
} // namespace

// Nothing may throw out of these functions: Swift cannot catch it.
extern "C" const char *tp_version(void) { return lt::version(); }

extern "C" TPSession *tp_create(const char *savePath, const char *resumePath,
                                const char *networkDevice) {
    try {
        lt::settings_pack pack;
        pack.set_str(lt::settings_pack::user_agent, "TorPlayer/1.0 libtorrent/" LIBTORRENT_VERSION);
        // These need multicast, which iOS restricts.
        pack.set_bool(lt::settings_pack::enable_lsd, false);
        pack.set_bool(lt::settings_pack::enable_upnp, false);
        pack.set_bool(lt::settings_pack::enable_natpmp, false);
        pack.set_int(lt::settings_pack::alert_mask,
                     lt::alert_category::error | lt::alert_category::status |
                         lt::alert_category::storage);
        // Set before the session exists, so that nothing leaves another way.
        useInterface(pack, networkDevice == nullptr ? "" : networkDevice);
        lt::session_params params(pack);
        // Plain file reads and writes; memory mapping large files is risky on a phone.
        params.disk_io_constructor = lt::posix_disk_io_constructor;
        std::unique_ptr<TPSession> result(new TPSession);
        result->session.reset(new lt::session(std::move(params)));
        result->savePath = savePath;
        result->resumePath = resumePath;
        return result.release();
    } catch (const std::exception &) {
        return nullptr;
    }
}

extern "C" void tp_destroy(TPSession *session) { delete session; }

extern "C" int tp_add(TPSession *session, const char *key, const char *magnet, int paused,
                      char *error, int errorLength) {
    try {
        if (find(session, key).is_valid()) return 1;
        lt::error_code failure;
        lt::add_torrent_params params;
        bool resumed = false;
        std::ifstream saved(resumeFile(*session, key), std::ios::binary);
        if (saved) {
            const std::vector<char> bytes((std::istreambuf_iterator<char>(saved)),
                                          std::istreambuf_iterator<char>());
            params = lt::read_resume_data(bytes, failure);
            resumed = !failure;
        }
        if (!resumed) {
            failure.clear();
            params = lt::parse_magnet_uri(magnet, failure);
        }
        if (!failure) {
            // The app's folder moves when it is reinstalled.
            params.save_path = session->savePath;
            // Pausing is up to the person, not to libtorrent's queue.
            params.flags &= ~lt::torrent_flags::auto_managed;
            if (paused) {
                params.flags |= lt::torrent_flags::paused;
            } else {
                params.flags &= ~lt::torrent_flags::paused;
            }
            lt::torrent_handle handle = session->session->add_torrent(std::move(params), failure);
            if (!failure) {
                const std::lock_guard<std::mutex> guard(session->lock);
                session->torrents[key] = handle;
            }
        }
        if (failure) {
            copyText(failure.message(), error, errorLength);
            return 0;
        }
        return 1;
    } catch (const std::exception &problem) {
        copyText(problem.what(), error, errorLength);
        return 0;
    }
}

extern "C" int tp_status(TPSession *session, const char *key, TPStatus *status) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return 0;
        const lt::torrent_status found = handle.status(lt::torrent_handle::query_name);
        std::memset(status, 0, sizeof(TPStatus));
        status->state = static_cast<int>(found.state);
        status->hasMetadata = found.has_metadata ? 1 : 0;
        status->finished = found.is_finished ? 1 : 0;
        status->paused = (found.flags & lt::torrent_flags::paused) ? 1 : 0;
        status->progress = found.progress;
        status->downloaded = found.total_wanted_done;
        status->total = found.total_wanted;
        status->downloadRate = found.download_payload_rate;
        status->peers = found.num_peers;
        status->seeds = found.num_seeds;
        status->received = found.total_payload_download;
        status->sent = found.total_payload_upload;
        status->uploadedEver = found.all_time_upload;
        status->seedingSeconds = static_cast<long long>(found.seeding_duration.count());
        copyText(found.name, status->name, sizeof(status->name));
        if (found.errc) copyText(found.errc.message(), status->error, sizeof(status->error));
        return 1;
    } catch (const std::exception &) {
        return 0;
    }
}

extern "C" void tp_set_paused(TPSession *session, const char *key, int paused) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return;
        if (paused) {
            handle.pause();
        } else {
            // A torrent that stopped on an error is given another try.
            handle.clear_error();
            handle.resume();
        }
    } catch (const std::exception &) {
    }
}

extern "C" int tp_file_count(TPSession *session, const char *key) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return 0;
        const auto info = handle.torrent_file();
        return info ? info->files().num_files() : 0;
    } catch (const std::exception &) {
        return 0;
    }
}

extern "C" int tp_file(TPSession *session, const char *key, int index, TPFile *file) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return 0;
        const auto info = handle.torrent_file();
        if (!info || index < 0 || index >= info->files().num_files()) return 0;
        const lt::file_index_t at{index};
        file->size = info->files().file_size(at);
        copyText(info->files().file_path(at), file->path, sizeof(file->path));
        return 1;
    } catch (const std::exception &) {
        return 0;
    }
}

extern "C" void tp_set_wanted(TPSession *session, const char *key, int index, int wanted) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return;
        const auto info = handle.torrent_file();
        if (!info || index < 0 || index >= info->files().num_files()) return;
        handle.file_priority(lt::file_index_t{index},
                             wanted ? lt::default_priority : lt::dont_download);
    } catch (const std::exception &) {
    }
}

extern "C" void tp_stream(TPSession *session, const char *key, int index, long long offset) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return;
        const auto info = handle.torrent_file();
        if (!info) return;
        const lt::file_storage &files = info->files();
        if (index < 0 || index >= files.num_files()) return;
        const lt::file_index_t file{index};
        const std::int64_t size = files.file_size(file);
        if (size <= 0 || offset < 0 || offset >= size) return;
        const int piece = pieceAt(files, file, offset);
        const int last = pieceAt(files, file, size - 1);
        // About 8 MB ahead, but a few pieces even when they are large.
        const int window = std::max(4, std::min(64, 8 * 1024 * 1024 / files.piece_length()));
        // Milliseconds between deadlines. libtorrent paces its requests to meet
        // them, so a long step would hold the download back to the player's speed
        // or below it. These ask for each piece as soon as it can be had.
        const int step = 20;

        const std::lock_guard<std::mutex> guard(session->lock);
        Reading &now = session->reading[key];
        if (now.file != index) {
            now.file = index;
            now.piece = -1;
            handle.set_flags(lt::torrent_flags::sequential_download);
            // Not top priority: libtorrent picks top priority pieces first and in
            // random order, which would undo downloading in sequence.
            handle.file_priority(file, lt::default_priority);
            // Players look for the index of a video at its end.
            handle.set_piece_deadline(lt::piece_index_t{last}, step * 2);
        }
        if (piece == now.piece) return;
        // A jump: forget about the pieces around the old place.
        if (now.piece >= 0 && (piece < now.piece || piece > now.piece + window)) {
            handle.clear_piece_deadlines();
        }
        now.piece = piece;
        for (int ahead = 0; ahead < window && piece + ahead <= last; ++ahead) {
            const lt::piece_index_t wanted{piece + ahead};
            if (!handle.have_piece(wanted)) handle.set_piece_deadline(wanted, step * (ahead + 1));
        }
    } catch (const std::exception &) {
    }
}

extern "C" long long tp_available(TPSession *session, const char *key, int index,
                                  long long offset, long long limit) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return 0;
        const auto info = handle.torrent_file();
        if (!info) return 0;
        const lt::file_storage &files = info->files();
        if (index < 0 || index >= files.num_files()) return 0;
        const lt::file_index_t file{index};
        const std::int64_t size = files.file_size(file);
        if (offset < 0 || offset >= size || limit <= 0) return 0;
        const std::int64_t wanted = std::min<std::int64_t>(limit, size - offset);
        std::int64_t found = 0;
        for (int piece = pieceAt(files, file, offset); found < wanted; ++piece) {
            if (!handle.have_piece(lt::piece_index_t{piece})) break;
            const std::int64_t end =
                static_cast<std::int64_t>(piece + 1) * files.piece_length() - files.file_offset(file);
            found = std::min<std::int64_t>(end - offset, wanted);
        }
        return found;
    } catch (const std::exception &) {
        return 0;
    }
}

extern "C" void tp_set_limits(TPSession *session, int download, int upload) {
    try {
        lt::settings_pack pack;
        pack.set_int(lt::settings_pack::download_rate_limit, download);
        pack.set_int(lt::settings_pack::upload_rate_limit, upload);
        session->session->apply_settings(std::move(pack));
    } catch (const std::exception &) {
    }
}

extern "C" int tp_import(TPSession *session, const char *file, char *magnet, int magnetLength) {
    try {
        lt::error_code failure;
        const auto info = std::make_shared<lt::torrent_info>(std::string(file), failure);
        if (failure) {
            copyText(failure.message(), magnet, magnetLength);
            return 0;
        }
        lt::add_torrent_params params;
        params.ti = info;
        params.info_hashes = info->info_hashes();
        params.name = info->name();
        for (const lt::announce_entry &tracker : info->trackers()) {
            params.trackers.push_back(tracker.url);
        }
        const std::string link = lt::make_magnet_uri(params);
        const lt::sha1_hash hash = info->info_hashes().get_best();
        const std::string raw = hash.to_string();
        std::string key;
        for (const char byte : raw) {
            char two[3];
            std::snprintf(two, sizeof(two), "%02x", static_cast<unsigned char>(byte));
            key += two;
        }
        // Saved as resume data, so that adding the link does not have to find
        // the file list again.
        params.save_path = session->savePath;
        if (!find(session, key.c_str()).is_valid()) {
            writeFile(resumeFile(*session, key), lt::write_resume_data_buf(params));
        }
        copyText(link, magnet, magnetLength);
        return 1;
    } catch (const std::exception &problem) {
        copyText(problem.what(), magnet, magnetLength);
        return 0;
    }
}

extern "C" void tp_remove(TPSession *session, const char *key, int deleteFiles) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (handle.is_valid()) {
            session->session->remove_torrent(
                handle, deleteFiles ? lt::session::delete_files : lt::remove_flags_t{});
        }
        {
            const std::lock_guard<std::mutex> guard(session->lock);
            session->torrents.erase(key);
            session->reading.erase(key);
        }
        std::remove(resumeFile(*session, key).c_str());
    } catch (const std::exception &) {
    }
}

extern "C" void tp_save_resume(TPSession *session) {
    try {
        const std::lock_guard<std::mutex> guard(session->lock);
        for (const auto &entry : session->torrents) {
            if (entry.second.is_valid() && entry.second.need_save_resume_data()) {
                entry.second.save_resume_data(lt::torrent_handle::save_info_dict);
            }
        }
    } catch (const std::exception &) {
    }
}

extern "C" void tp_pump(TPSession *session) {
    try {
        std::vector<lt::alert *> alerts;
        session->session->pop_alerts(&alerts);
        for (const lt::alert *alert : alerts) {
            const auto *saved = lt::alert_cast<lt::save_resume_data_alert>(alert);
            if (saved == nullptr) {
                if (alert->category() & lt::alert_category::error) {
                    const std::lock_guard<std::mutex> guard(session->lock);
                    session->log.push_back(alert->message());
                    if (session->log.size() > 200) session->log.pop_front();
                }
                continue;
            }
            const std::lock_guard<std::mutex> guard(session->lock);
            for (const auto &entry : session->torrents) {
                if (entry.second == saved->handle) {
                    writeFile(resumeFile(*session, entry.first),
                              lt::write_resume_data_buf(saved->params));
                    break;
                }
            }
        }
    } catch (const std::exception &) {
    }
}

extern "C" void tp_set_interface(TPSession *session, const char *networkDevice) {
    try {
        lt::settings_pack pack;
        useInterface(pack, networkDevice);
        session->session->apply_settings(std::move(pack));
    } catch (const std::exception &) {
    }
}

extern "C" void tp_set_torrent_limits(TPSession *session, const char *key, int download,
                                      int upload) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return;
        handle.set_download_limit(download > 0 ? download : -1);
        handle.set_upload_limit(upload > 0 ? upload : -1);
    } catch (const std::exception &) {
    }
}

extern "C" void tp_set_sequential(TPSession *session, const char *key, int sequential) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return;
        if (sequential) {
            handle.set_flags(lt::torrent_flags::sequential_download);
        } else {
            handle.unset_flags(lt::torrent_flags::sequential_download);
        }
    } catch (const std::exception &) {
    }
}

extern "C" void tp_add_tracker(TPSession *session, const char *key, const char *url) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (handle.is_valid()) handle.add_tracker(lt::announce_entry(std::string(url)));
    } catch (const std::exception &) {
    }
}

extern "C" void tp_trackers(TPSession *session, const char *key, char *text, int length) {
    copyText("", text, length);
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return;
        std::string lines;
        for (const lt::announce_entry &tracker : handle.trackers()) {
            int failures = 0;
            std::string message;
            for (const auto &endpoint : tracker.endpoints) {
                for (const auto &result : endpoint.info_hashes) {
                    failures = std::max(failures, static_cast<int>(result.fails));
                    if (!result.message.empty()) message = result.message;
                }
            }
            lines += field(tracker.url) + "\t" + std::to_string(failures) + "\t" +
                     field(message) + "\n";
        }
        copyText(lines, text, length);
    } catch (const std::exception &) {
    }
}

extern "C" void tp_peers(TPSession *session, const char *key, char *text, int length) {
    copyText("", text, length);
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return;
        std::vector<lt::peer_info> peers;
        handle.get_peer_info(peers);
        std::string lines;
        int count = 0;
        for (const lt::peer_info &peer : peers) {
            if (++count > 100) break;
            lines += peer.ip.address().to_string() + "\t" + field(peer.client) + "\t" +
                     std::to_string(peer.payload_down_speed) + "\t" +
                     std::to_string(peer.payload_up_speed) + "\t" +
                     std::to_string(static_cast<int>(peer.progress * 100)) + "\n";
        }
        copyText(lines, text, length);
    } catch (const std::exception &) {
    }
}

extern "C" void tp_log(TPSession *session, char *text, int length) {
    copyText("", text, length);
    try {
        const std::lock_guard<std::mutex> guard(session->lock);
        std::string lines;
        // Newest first, so that a short buffer keeps what matters.
        for (auto line = session->log.rbegin(); line != session->log.rend(); ++line) {
            lines += *line + "\n";
        }
        copyText(lines, text, length);
    } catch (const std::exception &) {
    }
}
