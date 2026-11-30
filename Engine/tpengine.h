// A small C interface to libtorrent, which Swift can call directly.
// Each torrent is known by a key chosen by the caller: its info hash.
// Call these from one thread only.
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
    char name[256];
    char error[256];
} TPStatus;

const char *tp_version(void);
// Returns NULL if libtorrent cannot start. Files are saved under savePath, and
// the data needed to carry on after a restart under resumePath.
TPSession *tp_create(const char *savePath, const char *resumePath);
void tp_destroy(TPSession *session);
// Returns 1 on success; otherwise writes the reason into error.
int tp_add(TPSession *session, const char *key, const char *magnet, int paused,
           char *error, int errorLength);
// Returns 0 if there is no torrent with this key.
int tp_status(TPSession *session, const char *key, TPStatus *status);
void tp_set_paused(TPSession *session, const char *key, int paused);
// The full path of the biggest file. Returns 0 until the file list is known.
int tp_largest_file(TPSession *session, const char *key, char *path, int pathLength);
void tp_remove(TPSession *session, const char *key, int deleteFiles);
// Asks for resume data from every torrent that has news to save.
void tp_save_resume(TPSession *session);
// Writes any resume data that has arrived. Call about once a second.
void tp_pump(TPSession *session);

#ifdef __cplusplus
}
#endif

#endif
