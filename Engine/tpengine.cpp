#include "tpengine.h"

#include <cstdio>
#include <cstring>
#include <exception>
#include <memory>
#include <string>

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/posix_disk_io.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/version.hpp>

struct TPSession {
    std::unique_ptr<lt::session> session;
    lt::torrent_handle handle;
    std::string savePath;
};

namespace {
void copyText(const std::string &text, char *target, int length) {
    if (target != nullptr && length > 0) {
        std::snprintf(target, static_cast<std::size_t>(length), "%s", text.c_str());
    }
}
} // namespace

// Nothing may throw out of these functions: Swift cannot catch it.
extern "C" const char *tp_version(void) { return lt::version(); }

extern "C" TPSession *tp_create(const char *savePath) {
    try {
        lt::settings_pack pack;
        pack.set_str(lt::settings_pack::user_agent, "TorPlayer/0.4 libtorrent/" LIBTORRENT_VERSION);
        // These need multicast, which iOS restricts.
        pack.set_bool(lt::settings_pack::enable_lsd, false);
        pack.set_bool(lt::settings_pack::enable_upnp, false);
        pack.set_bool(lt::settings_pack::enable_natpmp, false);
        lt::session_params params(pack);
        // Plain file reads and writes; memory mapping large files is risky on a phone.
        params.disk_io_constructor = lt::posix_disk_io_constructor;
        std::unique_ptr<TPSession> result(new TPSession);
        result->session.reset(new lt::session(std::move(params)));
        result->savePath = savePath;
        return result.release();
    } catch (const std::exception &) {
        return nullptr;
    }
}

extern "C" void tp_destroy(TPSession *session) { delete session; }

extern "C" int tp_add_magnet(TPSession *session, const char *magnet, char *error, int errorLength) {
    try {
        lt::error_code failure;
        lt::add_torrent_params params = lt::parse_magnet_uri(magnet, failure);
        if (!failure) {
            params.save_path = session->savePath;
            session->handle = session->session->add_torrent(std::move(params), failure);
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

extern "C" int tp_status(TPSession *session, TPStatus *status) {
    try {
        if (!session->handle.is_valid()) return 0;
        const lt::torrent_status found = session->handle.status(lt::torrent_handle::query_name);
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

extern "C" int tp_largest_file(TPSession *session, char *path, int pathLength) {
    try {
        if (!session->handle.is_valid()) return 0;
        const auto info = session->handle.torrent_file();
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

extern "C" void tp_remove(TPSession *session, int deleteFiles) {
    try {
        if (!session->handle.is_valid()) return;
        session->session->remove_torrent(
            session->handle, deleteFiles ? lt::session::delete_files : lt::remove_flags_t{});
        session->handle = lt::torrent_handle();
    } catch (const std::exception &) {
    }
}
