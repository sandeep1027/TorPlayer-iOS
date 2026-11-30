// A small C interface to libtorrent, which Swift can call directly.
// This test engine handles one torrent at a time.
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
// Returns NULL if libtorrent cannot start. Files are saved under savePath.
TPSession *tp_create(const char *savePath);
void tp_destroy(TPSession *session);
// Returns 1 on success; otherwise writes the reason into error.
int tp_add_magnet(TPSession *session, const char *magnet, char *error, int errorLength);
// Returns 0 while there is no torrent.
int tp_status(TPSession *session, TPStatus *status);
// The full path of the biggest file. Returns 0 until the file list is known.
int tp_largest_file(TPSession *session, char *path, int pathLength);
void tp_remove(TPSession *session, int deleteFiles);

#ifdef __cplusplus
}
#endif

#endif
