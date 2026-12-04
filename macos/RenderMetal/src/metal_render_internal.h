/*
 * Internal header of CChiakiMetalRender. It is not part of the contract
 * (include/chiaki_metal_render.h) and it is not in the Swift module map. The C files in src/,
 * the Objective-C file src/metal_render.m and the test (tests/) use it.
 *
 * The C files hold the parts without Metal: the YUV matrices (color.c). metal_render.m holds
 * every Metal, MetalFX, MPS and Core Animation call (VD10).
 */

#ifndef CHIAKI_METAL_RENDER_INTERNAL_H
#define CHIAKI_METAL_RENDER_INTERNAL_H

#include "chiaki_metal_render.h"

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------------------------------
 * Shader uniforms. The same layout is in shaders/chiaki_metal.metal (the .metal file stays
 * self-contained, so that the run-time compile without the Metal Toolchain works).
 * ------------------------------------------------------------------------------------------ */

/* The vertex uniforms of a quad: dst in normalized device coordinates (x0, y0, x1, y1; y0
 * is the top), src in texture coordinates (u0, v0, u1, v1; v0 is the top). */
typedef struct chiaki_mtl_quad_t
{
	float dst[4];
	float src[4];
} ChiakiMtlQuad;

/* YUV to R'G'B': out.c = dot(row_c, (y, cb, cr, 1)). The inputs are the normalized values
 * that the plane textures give. chroma[0..1] is added to the luma texture coordinate before
 * the chroma plane is sampled (chroma siting). */
typedef struct chiaki_mtl_yuv_convert_t
{
	float row[3][4];
	float chroma[4];
} ChiakiMtlYuvConvert;

/* ------------------------------------------------------------------------------------------
 * Colour (color.c)
 * ------------------------------------------------------------------------------------------ */

/* The matrix (H.273 MatrixCoefficients) that the renderer uses for c: 1 (BT.709), 5 or 6
 * (BT.601) or 9 (BT.2020 non-constant luminance). For an unspecified or unknown value it
 * guesses from the transfer and the primaries: BT.2020 for PQ, HLG or BT.2020 primaries,
 * else BT.709. */
uint8_t chiaki_mtl_effective_matrix(const ChiakiVideoColor *c);

/* Fills out for frames of c with bit_depth 8 (NV12, 8 bit planes) or 10 (P010, the 10 bit
 * code in the high bits of 16 bit planes). luma_width is the width of the luma plane in
 * pixels (for the chroma siting). Returns false for another bit depth. */
bool chiaki_mtl_yuv_convert_init(ChiakiMtlYuvConvert *out, const ChiakiVideoColor *c,
	unsigned bit_depth, uint32_t luma_width);

/* ------------------------------------------------------------------------------------------
 * Test hooks (metal_render.m). Only tests/ calls them.
 * ------------------------------------------------------------------------------------------ */

/* The shaders are in dir (chiaki_metal.metallib, else *.metal), not in
 * <main bundle resources>/metal. NULL restores the default. Call before create. */
void chiaki_mtl_set_resource_dir(const char *dir);

/* A renderer without a layer and without a render thread. Only
 * chiaki_mtl_renderer_render_offscreen() draws with it. */
ChiakiMtlRenderer *chiaki_mtl_renderer_create_offscreen(const ChiakiMtlRenderParams *p, ChiakiLog *log);

/* Draws frame (takes ownership; NULL draws the last frame again) into a new width x height
 * target with the same encode code as the layer path, waits for the GPU, and copies the
 * target to rgba (width * height * 4 floats, rows from the top). Returns false on failure. */
bool chiaki_mtl_renderer_render_offscreen(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame,
	uint32_t width, uint32_t height, float *rgba);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_METAL_RENDER_INTERNAL_H */
