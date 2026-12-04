#include <stdint.h>
typedef struct { int64_t bytes; int incomplete; } DSMeasure;
DSMeasure ds_measure(const char *path);
