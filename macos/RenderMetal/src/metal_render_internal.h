/*
 * Internal header of CChiakiMetalRender. It is not part of the contract
 * (include/chiaki_metal_render.h) and it is not in the Swift module map. The C files in src/,
 * the Objective-C file src/metal_render.m and the test (tests/) use it.
 *
 * The C files hold the parts without Metal: the YUV matrices (color.c), the geometry
 * (geometry.c) and the statistics (stats.c). metal_render.m holds
 * every Metal, MetalFX, MPS and Core Animation call (DEC-410).
 */

#ifndef CHIAKI_METAL_RENDER_INTERNAL_H
#define CHIAKI_METAL_RENDER_INTERNAL_H

#include "chiaki_metal_render.h"

#include <pthread.h>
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
 * the chroma plane is sampled (chroma siting).
 *
 * Post-processing (task TSK-405), in the same uniform:
 * - chroma[2]: 1 / gamma of the colour adjustment; exactly 1 skips the pow.
 * - chroma[3]: the random seed of the deband shader (a whole number, changes every frame).
 * - deband: iterations, threshold, radius, grain. The shader skips deband if iterations and
 *   grain are both 0. threshold and grain are in normalized texture units (libplacebo's value
 *   / 1000), radius in plane texels.
 * - neutral: the Y, Cb, Cr texture values that get no grain (black). */
typedef struct chiaki_mtl_yuv_convert_t
{
	float row[3][4];
	float chroma[4];
	float deband[4];
	float neutral[4];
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
 * Post-processing (post.c, task TSK-405)
 * ------------------------------------------------------------------------------------------ */

/* The deband values of p after the preset (CHIAKI_MTL_DEBAND_PRESET_DEFAULT gives
 * libplacebo's defaults 1, 3, 16, 4), clamped to valid ranges. All zero if deband is off. */
typedef struct chiaki_mtl_deband_values_t
{
	int32_t iterations;
	float threshold, radius, grain;
} ChiakiMtlDebandValues;

void chiaki_mtl_deband_values(const ChiakiMtlRenderParams *p, ChiakiMtlDebandValues *out);

/* True if the deband shader does any work for p (enabled, and iterations or grain above 0). */
bool chiaki_mtl_deband_active(const ChiakiMtlRenderParams *p);

/* The colour adjustment of p as an affine map on the frame's R'G'B' (rgb' = m * rgb + b; m
 * is row-major) and the exponent of the shader's gamma (1 / gamma). The identity (and 1) if
 * the adjustment is off. As libplacebo's pl_color_repr_decode: contrast is a gain on the
 * signal, brightness an offset; hue rotates and saturation scales the chroma of the frame's
 * Y'CbCr matrix; temperature (-1 = 3000 K, 0 = 6500 K, 1 = 10000 K) is libplacebo's CAT16
 * white adaptation in BT.709 RGB, applied to R'G'B'; gamma 0 gives black. */
void chiaki_mtl_color_adjust(const ChiakiMtlRenderParams *p, const ChiakiVideoColor *c,
	double m[9], double b[3], float *inv_gamma);

/* Fills the post-processing fields of conv (chroma[2..3], deband, neutral) and folds the
 * colour adjustment into conv->row. Call after chiaki_mtl_yuv_convert_init with the same c
 * and bit_depth. seed is the frame number (it varies the grain from frame to frame). */
void chiaki_mtl_post_init(ChiakiMtlYuvConvert *conv, const ChiakiMtlRenderParams *p,
	const ChiakiVideoColor *c, unsigned bit_depth, uint32_t seed);

/* What the layer shows (DEC-406). The shader output is R'G'B' in the frame's transfer; the layer
 * colour space tells macOS how to show it. No tone mapping in the renderer. */
typedef enum chiaki_mtl_output_kind_t
{
	CHIAKI_MTL_OUTPUT_SDR_709 = 0,  /* BT.709 primaries, BT.1886 (gamma 2.4), BGRA8 */
	CHIAKI_MTL_OUTPUT_SDR_2020 = 1, /* BT.2020 primaries, BT.1886 (gamma 2.4), BGRA8 */
	CHIAKI_MTL_OUTPUT_PQ = 2,       /* ITU-R BT.2100 PQ, RGBA16Float, EDR, HDR10 metadata */
	CHIAKI_MTL_OUTPUT_HLG = 3       /* ITU-R BT.2100 HLG, RGBA16Float, EDR */
} ChiakiMtlOutputKind;

ChiakiMtlOutputKind chiaki_mtl_output_kind(const ChiakiVideoColor *c);

static inline bool chiaki_mtl_output_is_hdr(ChiakiMtlOutputKind k)
{
	return k == CHIAKI_MTL_OUTPUT_PQ || k == CHIAKI_MTL_OUTPUT_HLG;
}

/* The text of the output log line (DEC-406; docs/ipados/ task TSK-603): the output kind, the HDR10
 * metadata, and the EDR headroom of the display when it is known (iOS). headroom_potential
 * 0 means unknown (macOS): the text is then the output kind only. The output kind never
 * depends on the headroom: the system tone maps EDR content to the display. On a display
 * without EDR headroom (potential <= 1) the text says so. Writes at most size bytes with
 * the NUL; returns buf. */
const char *chiaki_mtl_output_describe(ChiakiMtlOutputKind kind, bool has_hdr_metadata,
	float headroom_current, float headroom_potential, char *buf, size_t size);

/* The HDR10 static metadata as the SEI payloads that CAEDRMetadata takes (big-endian):
 * mdcv: mastering display colour volume (H.265 D.2.28; primaries in the order G, B, R),
 * clli: content light level information (D.2.35). */
void chiaki_mtl_hdr10_sei(const ChiakiVideoHdrMetadata *m, uint8_t mdcv[24], uint8_t clli[4]);

/* RGB to XYZ (D65 white, Y of white = 1) of BT.709 or BT.2020 primaries, in the order that
 * CGColorSpaceCreateCalibratedRGB takes: Xr, Yr, Zr, Xg, Yg, Zg, Xb, Yb, Zb. */
void chiaki_mtl_rgb_to_xyz(bool bt2020, double m[9]);

/* ------------------------------------------------------------------------------------------
 * Geometry (geometry.c)
 * ------------------------------------------------------------------------------------------ */

typedef struct chiaki_mtl_rect_t
{
	double x, y, w, h;
} ChiakiMtlRect;

/* The rectangle of the whole frame in the view, in view pixels. It can be larger than the
 * view (zoom). */
void chiaki_mtl_dest_rect(ChiakiRenderMode mode, float zoom_factor, uint32_t src_w, uint32_t src_h,
	uint32_t view_w, uint32_t view_h, ChiakiMtlRect *out);

/* The part of dest that the view shows: whole view pixels (dst_*) and the matching source
 * rectangle (src, in frame pixels). */
typedef struct chiaki_mtl_visible_t
{
	uint32_t dst_x, dst_y, dst_w, dst_h;
	ChiakiMtlRect src;
} ChiakiMtlVisible;

/* Returns false if nothing of dest is visible. */
bool chiaki_mtl_visible_part(const ChiakiMtlRect *dest, uint32_t src_w, uint32_t src_h,
	uint32_t view_w, uint32_t view_h, ChiakiMtlVisible *out);

/* A quad that draws the src part of a src_w x src_h texture to the dst pixels of a
 * target_w x target_h target. */
void chiaki_mtl_quad_init(ChiakiMtlQuad *q, uint32_t dst_x, uint32_t dst_y, uint32_t dst_w, uint32_t dst_h,
	uint32_t target_w, uint32_t target_h, const ChiakiMtlRect *src, uint32_t src_w, uint32_t src_h);

/* How the visible part of the frame reaches its view size (DEC-407). */
typedef enum chiaki_mtl_scale_path_t
{
	CHIAKI_MTL_SCALE_DIRECT = 0,  /* one pass, bilinear (also for equal sizes) */
	CHIAKI_MTL_SCALE_METALFX = 1, /* MetalFX spatial scaler (upscaling only) */
	CHIAKI_MTL_SCALE_LANCZOS = 2  /* MPSImageLanczosScale */
} ChiakiMtlScalePath;

/* The path that the params choose for src_w x src_h frame pixels on dst_w x dst_h view
 * pixels: the upscaler if both axes grow (or stay), else the downscaler. Equal sizes (within
 * 0.1 %) take the direct path. */
ChiakiMtlScalePath chiaki_mtl_scale_path(const ChiakiMtlRenderParams *p, double src_w, double src_h,
	uint32_t dst_w, uint32_t dst_h);

/* The scale factor of the VideoToolbox super resolution (docs/super-resolution/) for a
 * src_w x src_h frame that fills dest_w x dest_h view pixels, out of the count factors that
 * VTLowLatencySuperResolutionScalerConfiguration supports for that source size. Only
 * whole-number factors count (1.5x is softer than MetalFX, owner test): the smallest
 * factor whose output is at least dest (within one pixel), else the largest. 0 (no super
 * resolution) if dest is not larger than the source or no whole-number factor is above 1. */
float chiaki_mtl_sr_pick_factor(const float *factors, size_t count, uint32_t src_w, uint32_t src_h,
	double dest_w, double dest_h);

/* ------------------------------------------------------------------------------------------
 * Statistics (stats.c)
 * ------------------------------------------------------------------------------------------ */

typedef struct chiaki_mtl_stats_t
{
	pthread_mutex_t mutex;
	uint64_t window_start_us;
	/* current one-second window */
	uint32_t presents;
	double present_latency_sum_ms;
	double decode_to_present_sum_ms;
	uint32_t decode_to_present_samples;
	int32_t frames_lost;
	int32_t frames_dropped;
	/* last complete window */
	ChiakiRenderStats last;
} ChiakiMtlStats;

/* Microseconds of CLOCK_UPTIME_RAW, the clock of CACurrentMediaTime() */
uint64_t chiaki_mtl_now_us(void);
void chiaki_mtl_stats_init(ChiakiMtlStats *s, uint64_t now_us);
void chiaki_mtl_stats_fini(ChiakiMtlStats *s);
void chiaki_mtl_stats_add_lost(ChiakiMtlStats *s, uint64_t now_us, int32_t frames_lost);
void chiaki_mtl_stats_add_dropped(ChiakiMtlStats *s, uint64_t now_us, int32_t frames_dropped);
/* One frame on screen. arrival_us is 0 for a redraw. */
void chiaki_mtl_stats_add_present(ChiakiMtlStats *s, uint64_t submit_us, uint64_t presented_us, uint64_t arrival_us);
void chiaki_mtl_stats_get(ChiakiMtlStats *s, uint64_t now_us, ChiakiRenderStats *out);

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
 * target to rgba (width * height * 4 floats, rows from the top; NULL skips the copy). Returns
 * false on failure. */
bool chiaki_mtl_renderer_render_offscreen(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame,
	uint32_t width, uint32_t height, float *rgba);

/* The GPU time of the last offscreen draw in ms (GPUEndTime - GPUStartTime). */
double chiaki_mtl_renderer_last_gpu_ms(ChiakiMtlRenderer *r);

/* The scale path of the last draw (after fallbacks, for example MetalFX to Lanczos). */
ChiakiMtlScalePath chiaki_mtl_renderer_last_scale_path(ChiakiMtlRenderer *r);

/* True if VideoToolbox can run the low-latency super resolution here: the SDK has it (not the
 * iOS Simulator) and VTLowLatencySuperResolutionScalerConfiguration.isSupported. */
bool chiaki_mtl_super_resolution_supported(void);

/* The super resolution of the last new frame that the renderer applied (use_frame): true if
 * the frame went through it. *out_w and *out_h get the picture size of the current frame (the
 * output of the super resolution without its padding, or the source size without it), *ms the
 * processing time with the padding copy (0 without it), *pad_ms the padding copy alone (0 for
 * a source that needs none). Any pointer may be NULL. Call it on the thread that draws (the
 * offscreen tests). */
bool chiaki_mtl_renderer_last_super_resolution(ChiakiMtlRenderer *r, uint32_t *out_w, uint32_t *out_h, double *ms,
	double *pad_ms);

/* A new CAMetalLayer (retained, not in a window) for the layer path test. */
void *chiaki_mtl_test_layer_create(void);
void chiaki_mtl_test_layer_destroy(void *layer);

/* What the renderer set on a layer. */
typedef struct chiaki_mtl_test_layer_info_t
{
	uint32_t drawable_w, drawable_h;
	uint64_t pixel_format;     /* MTLPixelFormat */
	bool display_sync;
	bool wants_edr;
	bool has_edr_metadata;
	char colorspace[96];       /* CGColorSpace name, "" if none, "(unnamed)" */
} ChiakiMtlTestLayerInfo;

void chiaki_mtl_test_layer_info(void *layer, ChiakiMtlTestLayerInfo *out);

/* Converts rgb from the layer colour space of output kind src_kind to the CoreGraphics colour
 * space named dst_name (for example "kCGColorSpaceExtendedLinearSRGB"), with CoreGraphics
 * colour matching. Checks how macOS reads the renderer's colour spaces. */
bool chiaki_mtl_test_convert_color(ChiakiMtlOutputKind src_kind, const char *dst_name, const double rgb[3],
	double out[3]);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_METAL_RENDER_INTERNAL_H */
