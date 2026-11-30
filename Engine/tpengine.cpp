#include "tpengine.h"

#include <cstdio>
#include <cstring>
#include <exception>
#include <fstream>
#include <iterator>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/magnet_uri.hpp>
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

struct TPSession {
    std::unique_ptr<lt::session> session;
    std::map<std::string, lt::torrent_handle> torrents;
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
    const auto found = session->torrents.find(key);
    return found == session->torrents.end() ? lt::torrent_handle() : found->second;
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

extern "C" TPSession *tp_create(const char *savePath, const char *resumePath) {
    try {
        lt::settings_pack pack;
        pack.set_str(lt::settings_pack::user_agent, "TorPlayer/0.5 libtorrent/" LIBTORRENT_VERSION);
        // These need multicast, which iOS restricts.
        pack.set_bool(lt::settings_pack::enable_lsd, false);
        pack.set_bool(lt::settings_pack::enable_upnp, false);
        pack.set_bool(lt::settings_pack::enable_natpmp, false);
        pack.set_int(lt::settings_pack::alert_mask,
                     lt::alert_category::error | lt::alert_category::status |
                         lt::alert_category::storage);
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
            if (!failure) session->torrents[key] = handle;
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

extern "C" int tp_largest_file(TPSession *session, const char *key, char *path, int pathLength) {
    try {
        const lt::torrent_handle handle = find(session, key);
        if (!handle.is_valid()) return 0;
        const auto info = handle.torrent_file();
        if (!info) return 0;
        const lt::file_storage &files = info->files();
        std::string biggest;
        std::int64_t size = -1;
        for (const lt::file_index_t index : files.file_range()) {
            if (files.file_size(index) > size) {
                size = files.file_size(index);
                biggest = files.file_path(index, session->savePath);
            }
        }
        if (biggest.empty()) return 0;
        copyText(biggest, path, pathLength);
        return 1;
    } catch (const std::exception &) {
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
        session->torrents.erase(key);
        std::remove(resumeFile(*session, key).c_str());
    } catch (const std::exception &) {
    }
}

extern "C" void tp_save_resume(TPSession *session) {
    try {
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
            if (saved == nullptr) continue;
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
