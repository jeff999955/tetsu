/*
 * Render settings of the native renderer: the video presets, the custom pl_options built from
 * ChiakiRenderParams, the frame mixer, the FSR/FSRCNNX hooks and the HDR colour handling.
 *
 * The custom preset uses the same pl_options keys and value strings as the plist
 * com.chiaki.pl_render_params (group placebo_settings), applied in the same (sorted key) order.
 */

#include "render_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ------------------------------------------------------------------------------------------
 * Hooks
 * ------------------------------------------------------------------------------------------ */

static const struct pl_hook *load_mpv_hook(ChiakiLog *log, pl_gpu gpu, const char *shader_dir, const char *name)
{
	if(!shader_dir)
		return NULL;
	char path[4096];
	snprintf(path, sizeof(path), "%s/%s", shader_dir, name);
	FILE *f = fopen(path, "rb");
	if(!f)
	{
		CHIAKI_LOGW(log, "Renderer: failed to open shader %s", path);
		return NULL;
	}
	fseek(f, 0, SEEK_END);
	long size = ftell(f);
	fseek(f, 0, SEEK_SET);
	char *text = size > 0 ? malloc((size_t)size) : NULL;
	if(!text || fread(text, 1, (size_t)size, f) != (size_t)size)
	{
		CHIAKI_LOGW(log, "Renderer: failed to read shader %s", path);
		free(text);
		fclose(f);
		return NULL;
	}
	fclose(f);
	const struct pl_hook *hook = pl_mpv_user_shader_parse(gpu, text, (size_t)size);
	free(text);
	if(!hook)
		CHIAKI_LOGW(log, "Renderer: failed to parse shader %s", path);
	return hook;
}

/* ------------------------------------------------------------------------------------------
 * Core state
 * ------------------------------------------------------------------------------------------ */

static void pl_log_cb(void *user, enum pl_log_level level, const char *msg)
{
	ChiakiLog *log = user;
	switch(level)
	{
		case PL_LOG_FATAL:
		case PL_LOG_ERR:
			CHIAKI_LOGE(log, "[libplacebo] %s", msg);
			break;
		case PL_LOG_WARN:
			CHIAKI_LOGW(log, "[libplacebo] %s", msg);
			break;
		case PL_LOG_INFO:
			CHIAKI_LOGI(log, "[libplacebo] %s", msg);
			break;
		default:
			CHIAKI_LOGV(log, "[libplacebo] %s", msg);
			break;
	}
}

pl_log chiaki_render_pl_log_create(ChiakiLog *log)
{
	struct pl_log_params params = {
		.log_cb = pl_log_cb,
		.log_priv = log,
		.log_level = PL_LOG_INFO,
	};
	return pl_log_create(PL_API_VER, &params);
}

void chiaki_render_params_init_default(ChiakiRenderParams *p)
{
	memset(p, 0, sizeof(*p));
	p->placebo_upscaler = 9;
	p->placebo_downscaler = 2;
	p->placebo_deinterlace_algorithm = 2;
	p->placebo_deband_enabled = true;
	p->placebo_deband_iterations = 1;
	p->placebo_deband_threshold = 3.0f;
	p->placebo_deband_radius = 16.0f;
	p->placebo_deband_grain = 4.0f;
	p->placebo_sigmoid_enabled = true;
	p->placebo_sigmoid_center = 0.75f;
	p->placebo_sigmoid_slope = 6.5f;
	p->placebo_color_adjustment_enabled = true;
	p->placebo_color_adjustment_contrast = 1.0f;
	p->placebo_color_adjustment_saturation = 1.0f;
	p->placebo_color_adjustment_gamma = 1.0f;
	p->placebo_peak_detection_enabled = true;
	p->placebo_peak_detection_peak_smoothing_period = 20.0f;
	p->placebo_peak_detection_scene_threshold_low = 1.0f;
	p->placebo_peak_detection_scene_threshold_high = 3.0f;
	p->placebo_peak_detection_peak_percentile = 100.0f;
	p->placebo_peak_detection_black_cutoff = 1.0f;
	p->placebo_color_mapping_enabled = true;
	p->placebo_gamut_mapping_function = 1;
	p->placebo_gamut_mapping_perceptual_deadzone = 0.30f;
	p->placebo_gamut_mapping_perceptual_strength = 0.80f;
	p->placebo_gamut_mapping_colorimetric_gamma = 1.80f;
	p->placebo_gamut_mapping_soft_clip_knee = 0.70f;
	p->placebo_gamut_mapping_soft_clip_desat = 0.35f;
	p->placebo_gamut_mapping_lut3d_size_i = 48;
	p->placebo_gamut_mapping_lut3d_size_c = 32;
	p->placebo_gamut_mapping_lut3d_size_h = 256;
	p->placebo_tone_mapping_function = 1;
	p->placebo_tone_mapping_knee_adaptation = 0.4f;
	p->placebo_tone_mapping_knee_minimum = 0.1f;
	p->placebo_tone_mapping_knee_maximum = 0.8f;
	p->placebo_tone_mapping_knee_default = 0.4f;
	p->placebo_tone_mapping_knee_offset = 1.0f;
	p->placebo_tone_mapping_slope_tuning = 1.5f;
	p->placebo_tone_mapping_slope_offset = 0.2f;
	p->placebo_tone_mapping_spline_contrast = 0.5f;
	p->placebo_tone_mapping_reinhard_contrast = 0.5f;
	p->placebo_tone_mapping_linear_knee = 0.3f;
	p->placebo_tone_mapping_exposure = 1.0f;
	p->placebo_tone_mapping_tone_lut_size = 256;
	p->placebo_tone_mapping_contrast_smoothness = 3.5f;
	p->video_preset = CHIAKI_RENDER_PRESET_HIGH_QUALITY;
	p->direct_frame_mapping = true;
	p->zoom_factor = -1.0f;
}

bool chiaki_render_core_init(ChiakiRenderCore *core, ChiakiLog *log, pl_log pl_log, pl_gpu gpu,
	const char *shader_dir, const ChiakiRenderParams *params)
{
	memset(core, 0, sizeof(*core));
	core->log = log;
	core->pl_log = pl_log;
	core->gpu = gpu;
	core->params = *params;
	core->mode = CHIAKI_RENDER_MODE_NORMAL;
	core->stream_active = true;

	struct pl_cache_params cache_params = {
		.log = pl_log,
		.max_total_size = 10 << 20,
	};
	core->cache = pl_cache_create(&cache_params);
	if(core->cache)
		pl_gpu_set_cache(gpu, core->cache);

	core->renderer = pl_renderer_create(pl_log, gpu);
	core->opts = pl_options_alloc(pl_log);
	if(!core->renderer || !core->opts)
	{
		CHIAKI_LOGE(log, "Renderer: failed to create the libplacebo renderer");
		chiaki_render_core_fini(core);
		return false;
	}
	pl_options_reset(core->opts, &pl_render_high_quality_params);
	core->opts_dirty = true;

	core->fsr_hook = load_mpv_hook(log, gpu, shader_dir, "FSR.glsl");
	core->fsrcnnx8_hook = load_mpv_hook(log, gpu, shader_dir, "FSRCNNX_x2_8-0-4-1.glsl");
	core->fsrcnnx16_hook = load_mpv_hook(log, gpu, shader_dir, "FSRCNNX_x2_16-0-4-1.glsl");
	return true;
}

void chiaki_render_core_fini(ChiakiRenderCore *core)
{
	if(core->fsr_hook)
		pl_mpv_user_shader_destroy(&core->fsr_hook);
	if(core->fsrcnnx8_hook)
		pl_mpv_user_shader_destroy(&core->fsrcnnx8_hook);
	if(core->fsrcnnx16_hook)
		pl_mpv_user_shader_destroy(&core->fsrcnnx16_hook);
	if(core->opts)
		pl_options_free(&core->opts);
	if(core->renderer)
		pl_renderer_destroy(&core->renderer);
	if(core->cache)
	{
		if(core->gpu)
			pl_gpu_set_cache(core->gpu, NULL);
		pl_cache_destroy(&core->cache);
	}
}

void chiaki_render_core_set_params(ChiakiRenderCore *core, const ChiakiRenderParams *params)
{
	core->params = *params;
	core->opts_dirty = true;
}

/* ------------------------------------------------------------------------------------------
 * Custom options
 * ------------------------------------------------------------------------------------------ */

#define ENUM_NAME(table, idx) (((idx) >= 0 && (size_t)(idx) < sizeof(table) / sizeof(table[0])) ? table[(idx)] : NULL)

static const char *upscaler_names[] = { "none", "nearest", "bilinear", "oversample", "bicubic", "gaussian",
	"catmull_rom", "lanczos", "ewa_lanczos", "ewa_lanczossharp", "ewa_lanczos4sharpest", "fsr",
	"fsrcnnx_x2_8_0_4_1", "fsrcnnx_x2_16_0_4_1" };
static const char *downscaler_names[] = { "none", "box", "hermite", "bilinear", "bicubic", "gaussian",
	"catmull_rom", "mitchell", "lanczos" };
static const char *deinterlace_preset_names[] = { "default" };
static const char *deinterlace_algo_names[] = { "weave", "bob", "yadif", "bwdif" };
/* An empty preset name means "no preset": the plist has no key then */
static const char *deband_preset_names[] = { "", "default" };
static const char *sigmoid_preset_names[] = { "", "default" };
static const char *color_adjustment_preset_names[] = { "", "neutral" };
static const char *peak_detect_preset_names[] = { "", "default", "high_quality" };
static const char *color_map_preset_names[] = { "", "default", "high_quality" };
static const char *gamut_mapping_names[] = { "clip", "perceptual", "softclip", "relative", "saturation",
	"absolute", "desaturate", "darken", "highlight", "linear" };
static const char *tone_mapping_names[] = { "clip", "spline", "st2094-40", "st2094-10", "bt2390", "bt2446a",
	"reinhard", "mobius", "hable", "gamma", "linear", "linearlight" };
static const char *tone_map_metadata_names[] = { "any", "none", "hdr10", "hdr10plus", "cie_y" };

#define MAX_OPTIONS 96

typedef struct option_kv_t
{
	const char *key;
	char value[48];
} OptionKV;

typedef struct option_list_t
{
	OptionKV items[MAX_OPTIONS];
	size_t count;
} OptionList;

static void add_str(OptionList *l, const char *key, const char *value)
{
	if(!value || !*value || l->count >= MAX_OPTIONS)
		return;
	l->items[l->count].key = key;
	snprintf(l->items[l->count].value, sizeof(l->items[l->count].value), "%s", value);
	l->count++;
}

static void add_bool(OptionList *l, const char *key, bool value)
{
	add_str(l, key, value ? "yes" : "no");
}

static void add_int(OptionList *l, const char *key, int32_t value)
{
	char buf[32];
	snprintf(buf, sizeof(buf), "%d", (int)value);
	add_str(l, key, buf);
}

static void add_float(OptionList *l, const char *key, float value, int decimals)
{
	char buf[48];
	snprintf(buf, sizeof(buf), "%.*f", decimals, (double)value);
	add_str(l, key, buf);
}

static bool is_custom_hook_upscaler(int32_t upscaler)
{
	return upscaler == CHIAKI_RENDER_UPSCALER_FSR || upscaler == CHIAKI_RENDER_UPSCALER_FSRCNNX8
		|| upscaler == CHIAKI_RENDER_UPSCALER_FSRCNNX16;
}

/* Insertion sort by key (the list is short) */
static void sort_options(OptionList *l)
{
	for(size_t i = 1; i < l->count; i++)
	{
		OptionKV item = l->items[i];
		size_t j = i;
		while(j > 0 && strcmp(l->items[j - 1].key, item.key) > 0)
		{
			l->items[j] = l->items[j - 1];
			j--;
		}
		l->items[j] = item;
	}
}

/* The key/value list of the custom preset, sorted by key (the order of the plist group). The
 * sub-keys and the preset of a disabled feature are left out, so they cannot enable it again. */
static void build_option_list(const ChiakiRenderParams *p, OptionList *l)
{
	memset(l, 0, sizeof(*l));

	/* The upscalers are skipped when the main upscaler is FSR or FSRCNNX: the hook does it */
	if(!is_custom_hook_upscaler(p->placebo_upscaler))
	{
		add_str(l, "upscaler", ENUM_NAME(upscaler_names, p->placebo_upscaler));
		if(!is_custom_hook_upscaler(p->placebo_plane_upscaler))
			add_str(l, "plane_upscaler", ENUM_NAME(upscaler_names, p->placebo_plane_upscaler));
	}
	add_str(l, "downscaler", ENUM_NAME(downscaler_names, p->placebo_downscaler));
	add_str(l, "plane_downscaler", ENUM_NAME(downscaler_names, p->placebo_plane_downscaler));

	add_bool(l, "deinterlace", p->placebo_deinterlace_enabled);
	if(p->placebo_deinterlace_enabled)
	{
		add_str(l, "deinterlace_preset", ENUM_NAME(deinterlace_preset_names, p->placebo_deinterlace_preset));
		add_str(l, "deinterlace_algo", ENUM_NAME(deinterlace_algo_names, p->placebo_deinterlace_algorithm));
		add_bool(l, "deinterlace_skip_spatial", p->placebo_deinterlace_skip_spatial);
	}

	add_float(l, "antiringing_strength", p->placebo_antiringing_strength, 2);

	add_bool(l, "deband", p->placebo_deband_enabled);
	if(p->placebo_deband_enabled)
	{
		add_str(l, "deband_preset", ENUM_NAME(deband_preset_names, p->placebo_deband_preset));
		add_int(l, "deband_iterations", p->placebo_deband_iterations);
		add_float(l, "deband_threshold", p->placebo_deband_threshold, 1);
		add_float(l, "deband_radius", p->placebo_deband_radius, 1);
		add_float(l, "deband_grain", p->placebo_deband_grain, 1);
	}

	add_bool(l, "sigmoid", p->placebo_sigmoid_enabled);
	if(p->placebo_sigmoid_enabled)
	{
		add_str(l, "sigmoid_preset", ENUM_NAME(sigmoid_preset_names, p->placebo_sigmoid_preset));
		add_float(l, "sigmoid_center", p->placebo_sigmoid_center, 2);
		add_float(l, "sigmoid_slope", p->placebo_sigmoid_slope, 1);
	}

	add_bool(l, "color_adjustment", p->placebo_color_adjustment_enabled);
	if(p->placebo_color_adjustment_enabled)
	{
		add_str(l, "color_adjustment_preset", ENUM_NAME(color_adjustment_preset_names, p->placebo_color_adjustment_preset));
		add_float(l, "brightness", p->placebo_color_adjustment_brightness, 2);
		add_float(l, "contrast", p->placebo_color_adjustment_contrast, 1);
		add_float(l, "saturation", p->placebo_color_adjustment_saturation, 2);
		add_float(l, "hue", p->placebo_color_adjustment_hue, 2);
		add_float(l, "gamma", p->placebo_color_adjustment_gamma, 1);
		add_float(l, "temperature", p->placebo_color_adjustment_temperature, 3);
	}

	add_bool(l, "peak_detect", p->placebo_peak_detection_enabled);
	if(p->placebo_peak_detection_enabled)
	{
		add_str(l, "peak_detect_preset", ENUM_NAME(peak_detect_preset_names, p->placebo_peak_detection_preset));
		add_float(l, "peak_smoothing_period", p->placebo_peak_detection_peak_smoothing_period, 1);
		add_float(l, "scene_threshold_low", p->placebo_peak_detection_scene_threshold_low, 1);
		add_float(l, "scene_threshold_high", p->placebo_peak_detection_scene_threshold_high, 1);
		add_float(l, "peak_percentile", p->placebo_peak_detection_peak_percentile, 3);
		add_float(l, "black_cutoff", p->placebo_peak_detection_black_cutoff, 1);
		add_bool(l, "allow_delayed_peak", p->placebo_peak_detection_allow_delayed_peak);
	}

	add_bool(l, "color_map", p->placebo_color_mapping_enabled);
	if(p->placebo_color_mapping_enabled)
	{
		add_str(l, "color_map_preset", ENUM_NAME(color_map_preset_names, p->placebo_color_mapping_preset));
		add_str(l, "gamut_mapping", ENUM_NAME(gamut_mapping_names, p->placebo_gamut_mapping_function));
		add_float(l, "perceptual_deadzone", p->placebo_gamut_mapping_perceptual_deadzone, 2);
		add_float(l, "perceptual_strength", p->placebo_gamut_mapping_perceptual_strength, 2);
		add_float(l, "colorimetric_gamma", p->placebo_gamut_mapping_colorimetric_gamma, 2);
		add_float(l, "softclip_knee", p->placebo_gamut_mapping_soft_clip_knee, 2);
		add_float(l, "softclip_desat", p->placebo_gamut_mapping_soft_clip_desat, 2);
		add_int(l, "lut3d_size_I", p->placebo_gamut_mapping_lut3d_size_i);
		add_int(l, "lut3d_size_C", p->placebo_gamut_mapping_lut3d_size_c);
		add_int(l, "lut3d_size_h", p->placebo_gamut_mapping_lut3d_size_h);
		add_bool(l, "lut3d_tricubic", p->placebo_gamut_mapping_lut3d_tricubic_enabled);
		add_bool(l, "gamut_expansion", p->placebo_gamut_mapping_gamut_expansion_enabled);
		add_str(l, "tone_mapping", ENUM_NAME(tone_mapping_names, p->placebo_tone_mapping_function));
		add_float(l, "knee_adaptation", p->placebo_tone_mapping_knee_adaptation, 2);
		add_float(l, "knee_minimum", p->placebo_tone_mapping_knee_minimum, 2);
		add_float(l, "knee_maximum", p->placebo_tone_mapping_knee_maximum, 2);
		add_float(l, "knee_default", p->placebo_tone_mapping_knee_default, 2);
		add_float(l, "knee_offset", p->placebo_tone_mapping_knee_offset, 2);
		add_float(l, "slope_tuning", p->placebo_tone_mapping_slope_tuning, 1);
		add_float(l, "slope_offset", p->placebo_tone_mapping_slope_offset, 2);
		add_float(l, "spline_contrast", p->placebo_tone_mapping_spline_contrast, 2);
		add_float(l, "reinhard_contrast", p->placebo_tone_mapping_reinhard_contrast, 2);
		add_float(l, "linear_knee", p->placebo_tone_mapping_linear_knee, 2);
		add_float(l, "exposure", p->placebo_tone_mapping_exposure, 1);
		add_bool(l, "inverse_tone_mapping", p->placebo_tone_mapping_inverse_tone_mapping_enabled);
		add_str(l, "tone_map_metadata", ENUM_NAME(tone_map_metadata_names, p->placebo_tone_mapping_metadata));
		add_int(l, "tone_lut_size", p->placebo_tone_mapping_tone_lut_size);
		add_float(l, "contrast_recovery", p->placebo_tone_mapping_contrast_recovery, 2);
		add_float(l, "contrast_smoothness", p->placebo_tone_mapping_contrast_smoothness, 1);
	}

	sort_options(l);
}

static void rebuild_custom_options(ChiakiRenderCore *core)
{
	OptionList list;
	build_option_list(&core->params, &list);
	core->opts->params = pl_render_default_params;
	bool invalid = false;
	for(size_t i = 0; i < list.count; i++)
	{
		if(!pl_options_set_str(core->opts, list.items[i].key, list.items[i].value))
		{
			invalid = true;
			CHIAKI_LOGE(core->log, "Renderer: failed to load custom render param %s with value %s",
				list.items[i].key, list.items[i].value);
		}
	}
	CHIAKI_LOGI(core->log, invalid
		? "Renderer: updated custom render parameters with one or more invalid parameters"
		: "Renderer: updated custom render parameters successfully");
}

/* ------------------------------------------------------------------------------------------
 * Params
 * ------------------------------------------------------------------------------------------ */

const struct pl_filter_config *chiaki_render_frame_mixer_config(const ChiakiRenderParams *params)
{
	if(!params)
		return pl_find_filter_config("oversample", PL_FILTER_FRAME_MIXING);
	switch(params->placebo_frame_mixer)
	{
		case 0: return NULL;
		case 1: return pl_find_filter_config("oversample", PL_FILTER_FRAME_MIXING);
		case 2: return pl_find_filter_config("hermite", PL_FILTER_FRAME_MIXING);
		case 3: return pl_find_filter_config("linear", PL_FILTER_FRAME_MIXING);
		case 4: return pl_find_filter_config("cubic", PL_FILTER_FRAME_MIXING);
		default: return pl_find_filter_config("oversample", PL_FILTER_FRAME_MIXING);
	}
}

void chiaki_render_core_build_params(ChiakiRenderCore *core, bool direct, struct pl_render_params *out)
{
	switch(core->params.video_preset)
	{
		case CHIAKI_RENDER_PRESET_FAST:
			*out = pl_render_fast_params;
			break;
		case CHIAKI_RENDER_PRESET_DEFAULT:
			*out = pl_render_default_params;
			break;
		case CHIAKI_RENDER_PRESET_CUSTOM:
			if(core->opts_dirty)
			{
				rebuild_custom_options(core);
				core->opts_dirty = false;
			}
			*out = core->opts->params;
			break;
		case CHIAKI_RENDER_PRESET_HIGH_QUALITY:
		case CHIAKI_RENDER_PRESET_HIGH_QUALITY_SPATIAL:
		case CHIAKI_RENDER_PRESET_HIGH_QUALITY_ADVANCED_SPATIAL:
		default:
			*out = pl_render_high_quality_params;
			break;
	}
	/* The direct path shows one frame: no frame mixer */
	out->frame_mixer = direct ? NULL : chiaki_render_frame_mixer_config(&core->params);
}

const struct pl_hook *chiaki_render_select_spatial_hook(const ChiakiRenderCore *core, float upscale_factor)
{
	if(upscale_factor <= 1.0f)
		return NULL;
	const bool large = upscale_factor >= CHIAKI_RENDER_SPATIAL_UPSCALE_THRESHOLD;
	switch(core->params.video_preset)
	{
		case CHIAKI_RENDER_PRESET_HIGH_QUALITY_SPATIAL:
			return large ? core->fsrcnnx8_hook : core->fsr_hook;
		case CHIAKI_RENDER_PRESET_HIGH_QUALITY_ADVANCED_SPATIAL:
			return large ? core->fsrcnnx16_hook : core->fsr_hook;
		case CHIAKI_RENDER_PRESET_CUSTOM:
			switch(core->params.placebo_upscaler)
			{
				case CHIAKI_RENDER_UPSCALER_FSR:
					return core->fsr_hook;
				case CHIAKI_RENDER_UPSCALER_FSRCNNX8:
					return large ? core->fsrcnnx8_hook : core->fsr_hook;
				case CHIAKI_RENDER_UPSCALER_FSRCNNX16:
					return large ? core->fsrcnnx16_hook : core->fsr_hook;
				default:
					return NULL;
			}
		default:
			return NULL;
	}
}

/* ------------------------------------------------------------------------------------------
 * HDR colour handling
 * ------------------------------------------------------------------------------------------ */

static void apply_contrast(int32_t contrast, struct pl_color_space *csp, float swapchain_min_luma)
{
	switch(contrast)
	{
		case -1:
			csp->hdr.min_luma = 1e-7f;
			break;
		case 0:
			csp->hdr.min_luma = swapchain_min_luma;
			break;
		default:
		{
			/* infer max_luma for this colour space */
			struct pl_nominal_luma_params lp = {
				.color = csp,
				.metadata = PL_HDR_METADATA_HDR10,
				.scaling = PL_HDR_NITS,
				.out_max = &csp->hdr.max_luma,
			};
			pl_color_space_nominal_luma_ex(&lp);
			csp->hdr.min_luma = csp->hdr.max_luma / (float)contrast;
			break;
		}
	}
}

static struct pl_color_space swapchain_csp_clean(const struct pl_color_space *swapchain_csp)
{
	struct pl_color_space csp = swapchain_csp ? *swapchain_csp : (struct pl_color_space){ 0 };
	if(csp.hdr.max_luma <= 0.0f)
	{
		csp.hdr.max_luma = 0.0f;
		csp.hdr.min_luma = 0.0f;
	}
	return csp;
}

void chiaki_render_color_hint(const ChiakiRenderCore *core, const struct pl_frame *hint_frame,
	const struct pl_color_space *swapchain_csp, struct pl_color_space *out)
{
	const ChiakiRenderParams *p = &core->params;
	const bool apply = core->stream_active;
	const int32_t trc = apply ? p->display_target_trc : 0;
	const int32_t prim = apply ? p->display_target_prim : 0;
	const int32_t peak = apply ? p->display_target_peak : 0;
	const int32_t contrast = apply ? p->display_target_contrast : 0;

	struct pl_color_space hint = hint_frame ? hint_frame->color : (struct pl_color_space){ 0 };
	/* libplacebo API 361+ reads unknown primaries and transfer as a request for
	 * VK_COLOR_SPACE_PASS_THROUGH_EXT, which hangs MoltenVK: fill in the inferred defaults */
	if(hint.primaries == PL_COLOR_PRIM_UNKNOWN && hint.transfer == PL_COLOR_TRC_UNKNOWN)
		pl_color_space_infer(&hint);
	struct pl_color_space target_csp = swapchain_csp_clean(swapchain_csp);

	if(trc)
		hint.transfer = (enum pl_color_transfer)trc;
	if(prim)
	{
		hint.primaries = (enum pl_color_primaries)prim;
		hint.hdr.prim = *pl_raw_primaries_get(hint.primaries);
	}
	if(peak)
		hint.hdr.max_luma = (float)peak;
	apply_contrast(contrast, &hint, target_csp.hdr.min_luma);
	*out = hint;
}

void chiaki_render_apply_display_target(const ChiakiRenderCore *core,
	const struct pl_color_space *swapchain_csp, struct pl_frame *target)
{
	const ChiakiRenderParams *p = &core->params;
	const bool apply = core->stream_active;
	const int32_t trc = apply ? p->display_target_trc : 0;
	const int32_t prim = apply ? p->display_target_prim : 0;
	const int32_t peak = apply ? p->display_target_peak : 0;
	const int32_t contrast = apply ? p->display_target_contrast : 0;
	struct pl_color_space target_csp = swapchain_csp_clean(swapchain_csp);

	if(prim)
	{
		target->color.primaries = (enum pl_color_primaries)prim;
		target->color.hdr.prim = *pl_raw_primaries_get(target->color.primaries);
	}
	if(trc)
		target->color.transfer = (enum pl_color_transfer)trc;
	if(peak && !target->color.hdr.max_luma)
		target->color.hdr.max_luma = (float)peak;
	if(!target->color.hdr.min_luma)
		apply_contrast(contrast, &target->color, target_csp.hdr.min_luma);
}
