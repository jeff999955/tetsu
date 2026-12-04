/*
 * Renderer API of the native macOS app (contract C4 of docs/native-macos-ui/README.md).
 *
 * Implemented in src/ with libplacebo on Vulkan through MoltenVK (task R).
 *
 * Threads:
 * - chiaki_renderer_present_frame() takes ownership of the frame. Any thread may call it.
 *   The renderer has its own render thread and its own lock.
 * - chiaki_renderer_resize(), _set_params() and _set_mode() are called from the main thread.
 *
 * shader_dir is the bundle folder Contents/Resources/shaders. It holds the .glsl files from
 * macos/Render/shaders/, which macos/CMakeLists.txt copies into the bundle.
 */

#ifndef CHIAKI_RENDER_H
#define CHIAKI_RENDER_H

#include <chiaki/log.h>
#include <chiaki/ffmpegdecoder.h>

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct chiaki_renderer_t ChiakiRenderer;

typedef enum chiaki_render_mode_t
{
	CHIAKI_RENDER_MODE_NORMAL = 0, /* keep the aspect ratio, fit inside the view */
	CHIAKI_RENDER_MODE_ZOOM = 1,   /* keep the aspect ratio, fill the view and crop */
	CHIAKI_RENDER_MODE_STRETCH = 2 /* fill the view, ignore the aspect ratio */
} ChiakiRenderMode;

/*
 * One field for each placebo* and display* property of gui/include/qmlsettings.h, in
 * snake_case, with the type and the default of gui/src/settings.cpp.
 *
 * An enum setting is an int32_t that holds the index of the C++ enum value in
 * gui/include/settings.h (the same int that QmlSettings gives QML). The comment lists the
 * values in index order; the default is marked with *.
 *
 * SettingsStore.renderParams() (macos/Sources/Core) fills this struct.
 */
typedef struct chiaki_render_params_t
{
	/* display* (settings.display_target_*): 0 means "auto" */
	int32_t display_target_contrast;  /* 0 */
	int32_t display_target_peak;      /* 0 */
	int32_t display_target_prim;      /* 0 */
	int32_t display_target_trc;       /* 0 */

	/* Scalers. PlaceboUpscaler: none, nearest, bilinear, oversample, bicubic, gaussian,
	 * catmull_rom, lanczos, ewa_lanczos, ewa_lanczossharp*, ewa_lanczos4sharpest, fsr,
	 * fsrcnnx_x2_8_0_4_1, fsrcnnx_x2_16_0_4_1 */
	int32_t placebo_upscaler;         /* 9 = ewa_lanczossharp */
	int32_t placebo_plane_upscaler;   /* 0 = none */
	/* PlaceboDownscaler: none, box, hermite*, bilinear, bicubic, gaussian, catmull_rom,
	 * mitchell, lanczos */
	int32_t placebo_downscaler;       /* 2 = hermite */
	int32_t placebo_plane_downscaler; /* 0 = none */
	/* PlaceboFrameMixer: none*, oversample, hermite, linear, cubic */
	int32_t placebo_frame_mixer;      /* 0 = none */

	/* Deinterlace */
	bool placebo_deinterlace_enabled;        /* false */
	int32_t placebo_deinterlace_preset;      /* 0 = default (PlaceboDeinterlacePreset: default*) */
	/* PlaceboDeinterlaceAlgorithm: weave, bob, yadif*, bwdif */
	int32_t placebo_deinterlace_algorithm;   /* 2 = yadif */
	bool placebo_deinterlace_skip_spatial;   /* false */

	float placebo_antiringing_strength;      /* 0.0 */

	/* Deband. PlaceboDebandPreset: none*, default */
	bool placebo_deband_enabled;             /* true */
	int32_t placebo_deband_preset;           /* 0 = none */
	int32_t placebo_deband_iterations;       /* 1 */
	float placebo_deband_threshold;          /* 3.0 */
	float placebo_deband_radius;             /* 16.0 */
	float placebo_deband_grain;              /* 4.0 */

	/* Sigmoid. PlaceboSigmoidPreset: none*, default */
	bool placebo_sigmoid_enabled;            /* true */
	int32_t placebo_sigmoid_preset;          /* 0 = none */
	float placebo_sigmoid_center;            /* 0.75 */
	float placebo_sigmoid_slope;             /* 6.5 */

	/* Color adjustment. PlaceboColorAdjustmentPreset: none*, neutral */
	bool placebo_color_adjustment_enabled;        /* true */
	int32_t placebo_color_adjustment_preset;      /* 0 = none */
	float placebo_color_adjustment_brightness;    /* 0.0 */
	float placebo_color_adjustment_contrast;      /* 1.0 */
	float placebo_color_adjustment_saturation;    /* 1.0 */
	float placebo_color_adjustment_hue;           /* 0.0 */
	float placebo_color_adjustment_gamma;         /* 1.0 */
	float placebo_color_adjustment_temperature;   /* 0.0 */

	/* Peak detection. PlaceboPeakDetectionPreset: none*, default, high_quality */
	bool placebo_peak_detection_enabled;                  /* true */
	int32_t placebo_peak_detection_preset;                /* 0 = none */
	float placebo_peak_detection_peak_smoothing_period;   /* 20.0 */
	float placebo_peak_detection_scene_threshold_low;     /* 1.0 */
	float placebo_peak_detection_scene_threshold_high;    /* 3.0 */
	float placebo_peak_detection_peak_percentile;         /* 100.0 */
	float placebo_peak_detection_black_cutoff;            /* 1.0 */
	bool placebo_peak_detection_allow_delayed_peak;       /* false */

	/* Color mapping. PlaceboColorMappingPreset: none*, default, high_quality */
	bool placebo_color_mapping_enabled;                   /* true */
	int32_t placebo_color_mapping_preset;                 /* 0 = none */

	/* Gamut mapping. PlaceboGamutMappingFunction: clip, perceptual*, softclip, relative,
	 * saturation, absolute, desaturate, darken, highlight, linear */
	int32_t placebo_gamut_mapping_function;               /* 1 = perceptual */
	float placebo_gamut_mapping_perceptual_deadzone;      /* 0.30 */
	float placebo_gamut_mapping_perceptual_strength;      /* 0.80 */
	float placebo_gamut_mapping_colorimetric_gamma;       /* 1.80 */
	float placebo_gamut_mapping_soft_clip_knee;           /* 0.70 */
	float placebo_gamut_mapping_soft_clip_desat;          /* 0.35 */
	int32_t placebo_gamut_mapping_lut3d_size_i;           /* 48 */
	int32_t placebo_gamut_mapping_lut3d_size_c;           /* 32 */
	int32_t placebo_gamut_mapping_lut3d_size_h;           /* 256 */
	bool placebo_gamut_mapping_lut3d_tricubic_enabled;    /* false */
	bool placebo_gamut_mapping_gamut_expansion_enabled;   /* false */

	/* Tone mapping. PlaceboToneMappingFunction: clip, spline*, st2094-40, st2094-10, bt2390,
	 * bt2446a, reinhard, mobius, hable, gamma, linear, linearlight */
	int32_t placebo_tone_mapping_function;                    /* 1 = spline */
	float placebo_tone_mapping_knee_adaptation;               /* 0.4 */
	float placebo_tone_mapping_knee_minimum;                  /* 0.1 */
	float placebo_tone_mapping_knee_maximum;                  /* 0.8 */
	float placebo_tone_mapping_knee_default;                  /* 0.4 */
	float placebo_tone_mapping_knee_offset;                   /* 1.0 */
	float placebo_tone_mapping_slope_tuning;                  /* 1.5 */
	float placebo_tone_mapping_slope_offset;                  /* 0.2 */
	float placebo_tone_mapping_spline_contrast;               /* 0.5 */
	float placebo_tone_mapping_reinhard_contrast;             /* 0.5 */
	float placebo_tone_mapping_linear_knee;                   /* 0.3 */
	float placebo_tone_mapping_exposure;                      /* 1.0 */
	bool placebo_tone_mapping_inverse_tone_mapping_enabled;   /* false */
	/* PlaceboToneMappingMetadata: any*, none, hdr10, hdr10plus, cie_y */
	int32_t placebo_tone_mapping_metadata;                    /* 0 = any */
	int32_t placebo_tone_mapping_tone_lut_size;               /* 256 */
	float placebo_tone_mapping_contrast_recovery;             /* 0.0 */
	float placebo_tone_mapping_contrast_smoothness;           /* 3.5 */

	/* Other renderer settings of qmlsettings.h that the Qt renderer reads
	 * (gui/src/qmlmainwindow.cpp). Not placebo* or display*, added by W0 so that R needs no
	 * contract change. */
	/* PlaceboPreset (videoPreset): fast, default, high_quality*, high_quality_spatial,
	 * high_quality_advanced_spatial, custom. With custom, the placebo_* fields apply. */
	int32_t video_preset;            /* 2 = high_quality */
	bool vsync_enabled;              /* false */
	bool direct_frame_mapping;       /* true */
	bool vulkan_deferred_swap;       /* false */
	float zoom_factor;               /* -1.0 (sZoomFactor; below 0 means "not set") */
} ChiakiRenderParams;

/*
 * Values of the last complete one-second window. frames_lost is the sum of the frames_lost
 * arguments of present_frame; frames_dropped counts the frames that the renderer dropped.
 * The old stream overlay showed their sum as "dropped frames". decode_to_present_ms starts
 * at the present_frame call.
 */
typedef struct chiaki_render_stats_t
{
	double render_fps, present_latency_ms, decode_to_present_ms;
	int32_t frames_lost, frames_dropped;
} ChiakiRenderStats;

/* Returns NULL on failure. ca_metal_layer is a CAMetalLayer *. */
ChiakiRenderer *chiaki_renderer_create(void *ca_metal_layer, const char *shader_dir,
	const ChiakiRenderParams *params, ChiakiLog *log);
void chiaki_renderer_destroy(ChiakiRenderer *r);
void chiaki_renderer_resize(ChiakiRenderer *r, uint32_t width_px, uint32_t height_px);
void chiaki_renderer_set_params(ChiakiRenderer *r, const ChiakiRenderParams *params);
void chiaki_renderer_set_mode(ChiakiRenderer *r, ChiakiRenderMode mode);
/* Takes ownership of frame (frees frame.frame). Returns true if the frame was queued. */
bool chiaki_renderer_present_frame(ChiakiRenderer *r, ChiakiFfmpegFrame frame, int32_t frames_lost);
void chiaki_renderer_get_stats(ChiakiRenderer *r, ChiakiRenderStats *out);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_RENDER_H */
