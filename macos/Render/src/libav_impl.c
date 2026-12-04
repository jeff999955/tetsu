/*
 * The implementation of libplacebo's libav helpers (pl_map_avframe_ex and the others).
 * It must be compiled in exactly one file; the other files include the header with
 * PL_LIBAV_IMPLEMENTATION 0 (see render_internal.h).
 */

#define PL_LIBAV_IMPLEMENTATION 1
#include <libplacebo/utils/libav.h>
