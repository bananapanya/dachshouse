#include "Measure.h"
#include <errno.h>
#include <fts.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

// Count allocated disk blocks. Physical traversal keeps links inside a bundle opaque.
DSMeasure ds_measure(const char *path) {
    DSMeasure result = {0, 0, 0};
    char *copy = strdup(path);
    if (!copy) return (DSMeasure){0, 1, 0};
    char *paths[] = {copy, NULL};
    FTS *tree = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    if (!tree) { free(copy); return (DSMeasure){0, 1, 0}; }
    for (;;) {
        errno = 0;
        FTSENT *node = fts_read(tree);
        if (!node) {
            if (errno) result.incomplete = 1;
            break;
        }
        // A folder's own date does not move when nested files change, so track the newest entry.
        if ((node->fts_info == FTS_F || node->fts_info == FTS_D) && node->fts_statp->st_mtimespec.tv_sec > result.newest)
            result.newest = node->fts_statp->st_mtimespec.tv_sec;
        switch (node->fts_info) {
            case FTS_F: case FTS_SL: case FTS_SLNONE: {
                // Every hard link reports the whole file, so each one counts its share. Cargo links most of its output twice.
                int64_t links = node->fts_statp->st_nlink > 1 ? node->fts_statp->st_nlink : 1;
                result.bytes += (int64_t)node->fts_statp->st_blocks * 512 / links;
                break;
            }
            case FTS_ERR: case FTS_DNR: case FTS_NS:
                result.incomplete = 1;
                break;
        }
    }
    fts_close(tree);
    free(copy);
    return result;
}
