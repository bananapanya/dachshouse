#include "Measure.h"
#include <fts.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

// Count allocated disk blocks. Physical traversal keeps links inside a bundle opaque.
DSMeasure ds_measure(const char *path) {
    DSMeasure result = {0, 0};
    char *copy = strdup(path);
    if (!copy) return (DSMeasure){0, 1};
    char *paths[] = {copy, NULL};
    FTS *tree = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    if (!tree) { free(copy); return (DSMeasure){0, 1}; }
    FTSENT *node;
    while ((node = fts_read(tree))) {
        switch (node->fts_info) {
            case FTS_F: case FTS_SL: case FTS_SLNONE:
                result.bytes += (int64_t)node->fts_statp->st_blocks * 512;
                break;
            case FTS_ERR: case FTS_DNR: case FTS_NS:
                result.incomplete = 1;
                break;
        }
    }
    fts_close(tree);
    free(copy);
    return result;
}
