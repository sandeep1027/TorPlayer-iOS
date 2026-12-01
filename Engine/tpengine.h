// A small C interface to libtorrent, which Swift can call directly.
// Each torrent is known by a key chosen by the caller: its info hash.
// They may be called from any thread.
#ifndef TPENGINE_H
#define TPENGINE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TPSession TPSession;

typedef struct {
    int state;       // libtorrent's torrent_status::state_t
    int hasMetadata; // 1 once the file list is known
    int finished;
    int paused;
    float progress;  // 0 to 1
    long long downloaded;
    long long total;
    int downloadRate; // bytes per second
    int peers;
    int seeds;
    long long received; // bytes of file data since the app started
    long long sent;
    long long uploadedEver;   // kept across restarts
    long long seedingSeconds; // kept across restarts
    char name[256];
    char error[256];
} TPStatus;

typedef struct {
    long long size;
    char path[1024]; // relative to the downloads folder
} TPFile;

const char *tp_version(void);
// Returns NULL if libtorrent cannot start. Files are saved under savePath, and
// the data needed to carry on after a restart under resumePath. networkDevice
// is as for tp_set_interface.
TPSession *tp_create(const char *savePath, const char *resumePath, const char *networkDevice);
// Sends all torrent traffic through one network interface, such as a VPN's.
// A name that does not exist stops all traffic; an empty one allows any.
void tp_set_interface(TPSession *session, const char *networkDevice);
// Bytes per second for one torrent; 0 means no limit.
void tp_set_torrent_limits(TPSession *session, const char *key, int download, int upload);
// Downloading a file from start to end.
void tp_set_sequential(TPSession *session, const char *key, int sequential);
void tp_add_tracker(TPSession *session, const char *key, const char *url);
// Lines of tab separated text: trackers (url, failures, message) or peers
// (address, program, bytes down per second, up per second, percent).
void tp_trackers(TPSession *session, const char *key, char *text, int length);
void tp_peers(TPSession *session, const char *key, char *text, int length);
// The latest problems the engine reported, one a line.
void tp_log(TPSession *session, char *text, int length);
void tp_destroy(TPSession *session);
// Returns 1 on success; otherwise writes the reason into error.
int tp_add(TPSession *session, const char *key, const char *magnet, int paused,
           char *error, int errorLength);
// Returns 0 if there is no torrent with this key.
int tp_status(TPSession *session, const char *key, TPStatus *status);
void tp_set_paused(TPSession *session, const char *key, int paused);
// 0 until the file list is known.
int tp_file_count(TPSession *session, const char *key);
int tp_file(TPSession *session, const char *key, int index, TPFile *file);
// Whether a file is to be downloaded.
void tp_set_wanted(TPSession *session, const char *key, int index, int wanted);
// Fetches a file for watching: the pieces from offset onwards come first.
void tp_stream(TPSession *session, const char *key, int index, long long offset);
// How many bytes of the file are on disk from offset onwards, up to limit.
long long tp_available(TPSession *session, const char *key, int index, long long offset,
                       long long limit);
// Bytes per second; 0 means no limit.
void tp_set_limits(TPSession *session, int download, int upload);
// Takes in a .torrent file and writes the magnet link to add it with.
// Returns 1 on success; otherwise writes the reason into magnet.
int tp_import(TPSession *session, const char *file, char *magnet, int magnetLength);
void tp_remove(TPSession *session, const char *key, int deleteFiles);
// Asks for resume data from every torrent that has news to save.
void tp_save_resume(TPSession *session);
// Writes any resume data that has arrived. Call about once a second.
void tp_pump(TPSession *session);

#ifdef __cplusplus
}
#endif

#endif
