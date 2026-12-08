#include <stdint.h>
typedef struct { int64_t bytes; int incomplete; int64_t newest; } DSMeasure;
DSMeasure ds_measure(const char *path);
