/*
 * Metal renderer of the native macOS app (contract CON-403 of docs/native-video/README.md).
 *
 * Task TSK-403 implements it in src/ (C plus one Objective-C file, DEC-410). Task TSK-405 adds deband and
 * colour adjustment. HDR goes to macOS EDR (DEC-406): no tone mapping in the renderer.
 *
 * Threads (as CON-204 of docs/native-macos-ui/README.md):
 * - chiaki_mtl_renderer_present_frame() takes ownership of the frame. Any thread may call it.
 * - chiaki_mtl_renderer_resize(), _set_params() and _set_mode() are called from the main
 *   thread.
 */

#ifndef CHIAKI_METAL_RENDER_H
#define CHIAKI_METAL_RENDER_H

#include <chiaki/log.h>
#include <chiaki/videoframe.h>

#include "chiaki_render_common.h"

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct chiaki_mtl_renderer_t ChiakiMtlRenderer;

typedef enum chiaki_mtl_upscaler_t
{
	CHIAKI_MTL_UPSCALER_METALFX = 0,  /* MetalFX spatial scaler (default, DEC-407) */
	CHIAKI_MTL_UPSCALER_LANCZOS = 1,  /* MPSImageLanczosScale */
	CHIAKI_MTL_UPSCALER_BILINEAR = 2,
	/* VideoToolbox ML super resolution on the decoded frame (VTLowLatencySuperResolutionScaler,
	 * docs/super-resolution/), then MetalFX for the rest. MetalFX when it cannot run. */
	CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION = 3
} ChiakiMtlUpscaler;

typedef enum chiaki_mtl_downscaler_t
{
	CHIAKI_MTL_DOWNSCALER_LANCZOS = 0, /* MPSImageLanczosScale (default) */
	CHIAKI_MTL_DOWNSCALER_BILINEAR = 1
} ChiakiMtlDownscaler;

typedef enum chiaki_mtl_deband_preset_t
{
	CHIAKI_MTL_DEBAND_PRESET_NONE = 0,   /* use the four values below (default) */
	CHIAKI_MTL_DEBAND_PRESET_DEFAULT = 1 /* libplacebo's default deband values */
} ChiakiMtlDebandPreset;

/*
 * The settings that the Metal path keeps (DEC-408). SettingsStore.metalRenderParams()
 * (macos/Sources/Core/SettingsStore+Metal.swift) fills this struct. The defaults are in
 * the comments.
 */
typedef struct chiaki_mtl_render_params_t
{
	int32_t upscaler;               /* ChiakiMtlUpscaler, 0 = metalfx */
	int32_t downscaler;             /* ChiakiMtlDownscaler, 0 = lanczos */

	/* Deband (task TSK-405) */
	bool deband_enabled;            /* true */
	int32_t deband_preset;          /* ChiakiMtlDebandPreset, 0 = none */
	int32_t deband_iterations;      /* 1 */
	float deband_threshold;         /* 3.0 */
	float deband_radius;            /* 16.0 */
	float deband_grain;             /* 4.0 */

	/* Colour adjustment (task TSK-405). The defaults change nothing. */
	bool color_adjustment_enabled;  /* true */
	float brightness;               /* 0.0 */
	float contrast;                 /* 1.0 */
	float saturation;               /* 1.0 */
	float hue;                      /* 0.0 */
	float gamma;                    /* 1.0 */
	float temperature;              /* 0.0 */

	bool vsync_enabled;             /* false: CAMetalLayer.displaySyncEnabled */
	float zoom_factor;              /* -1.0: below 0 means "not set" */
} ChiakiMtlRenderParams;

/* Returns NULL on failure. ca_metal_layer is a CAMetalLayer *. */
ChiakiMtlRenderer *chiaki_mtl_renderer_create(void *ca_metal_layer, const ChiakiMtlRenderParams *p, ChiakiLog *log);
void chiaki_mtl_renderer_destroy(ChiakiMtlRenderer *r);
void chiaki_mtl_renderer_resize(ChiakiMtlRenderer *r, uint32_t width_px, uint32_t height_px);
void chiaki_mtl_renderer_set_params(ChiakiMtlRenderer *r, const ChiakiMtlRenderParams *p);
void chiaki_mtl_renderer_set_mode(ChiakiMtlRenderer *r, ChiakiRenderMode mode);
/* Takes ownership of frame (releases it with chiaki_video_frame_release). Returns true if
 * the frame was queued. */
bool chiaki_mtl_renderer_present_frame(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame);
void chiaki_mtl_renderer_get_stats(ChiakiMtlRenderer *r, ChiakiRenderStats *out);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_METAL_RENDER_H */
