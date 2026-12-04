/*
 * Offscreen test of the native renderer (CTest: chiaki-render-test).
 *
 * It makes a headless Vulkan device (no window), maps a 1920x1080 NV12 frame with colour bars
 * through the direct path, and draws it with chiaki_render_core_draw (the draw function of the
 * render loop) into an offscreen texture. It reads the pixels back and checks the bar centres.
 *
 * Cases:
 * 1. default params, normal mode, 1280x720;
 * 2. stretch mode, 1280x720;
 * 3. custom preset with debanding on, 1280x720;
 * 4. 1280x960 (another aspect ratio): normal mode has black bars at the top, stretch mode not.
 *
 * Argument 1: the shader folder (macos/Render/shaders).
 */

#include "render_internal.h"

#include <chiaki/log.h>

#include <libavutil/frame.h>

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SRC_W 1920
#define SRC_H 1080
#define BAR_COUNT 8
#define TOLERANCE 4
#define PATCH 4 /* the patch is (2*PATCH+1)^2 pixels */

/* 75% colour bars: white, yellow, cyan, green, magenta, red, blue, black */
static const double bars[BAR_COUNT][3] = {
	{ 0.75, 0.75, 0.75 },
	{ 0.75, 0.75, 0.00 },
	{ 0.00, 0.75, 0.75 },
	{ 0.00, 0.75, 0.00 },
	{ 0.75, 0.00, 0.75 },
	{ 0.75, 0.00, 0.00 },
	{ 0.00, 0.00, 0.75 },
	{ 0.00, 0.00, 0.00 },
};
static const char *bar_names[BAR_COUNT] = { "white", "yellow", "cyan", "green", "magenta", "red", "blue", "black" };

static int checks_run;
static int checks_failed;

static uint8_t clamp_u8(double v)
{
	v = floor(v + 0.5);
	return v < 0 ? 0 : (v > 255 ? 255 : (uint8_t)v);
}

/* BT.709, limited range */
static void rgb_to_yuv(const double rgb[3], uint8_t *y, uint8_t *cb, uint8_t *cr)
{
	double yy = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
	*y = clamp_u8(16.0 + 219.0 * yy);
	*cb = clamp_u8(128.0 + 224.0 * (rgb[2] - yy) / 1.8556);
	*cr = clamp_u8(128.0 + 224.0 * (rgb[0] - yy) / 1.5748);
}

static AVFrame *make_bars_frame(void)
{
	AVFrame *f = av_frame_alloc();
	if(!f)
		return NULL;
	f->format = AV_PIX_FMT_NV12;
	f->width = SRC_W;
	f->height = SRC_H;
	f->sample_aspect_ratio = (AVRational){ 1, 1 };
	f->colorspace = AVCOL_SPC_BT709;
	f->color_range = AVCOL_RANGE_MPEG;
	f->color_primaries = AVCOL_PRI_BT709;
	f->color_trc = AVCOL_TRC_BT709;
	if(av_frame_get_buffer(f, 32) < 0)
	{
		av_frame_free(&f);
		return NULL;
	}
	const int bar_w = SRC_W / BAR_COUNT;
	for(int b = 0; b < BAR_COUNT; b++)
	{
		uint8_t y, cb, cr;
		rgb_to_yuv(bars[b], &y, &cb, &cr);
		for(int row = 0; row < SRC_H; row++)
			memset(f->data[0] + row * f->linesize[0] + b * bar_w, y, bar_w);
		for(int row = 0; row < SRC_H / 2; row++)
		{
			uint8_t *uv = f->data[1] + row * f->linesize[1] + b * bar_w;
			for(int x = 0; x < bar_w / 2; x++)
			{
				uv[2 * x] = cb;
				uv[2 * x + 1] = cr;
			}
		}
	}
	return f;
}

typedef struct test_ctx_t
{
	ChiakiLog log;
	pl_log pl_log;
	ChiakiRenderVk vk;
	ChiakiRenderCore core;
	struct chiaki_renderer_t *r;
	pl_tex src_tex[CHIAKI_RENDER_DIRECT_TEX_COUNT];
	struct pl_frame src;
} TestCtx;

static bool render_to(TestCtx *t, int w, int h, uint8_t *pixels)
{
	pl_gpu gpu = t->vk.vulkan->gpu;
	pl_tex tex = pl_tex_create(gpu, pl_tex_params(
		.w = w,
		.h = h,
		.format = pl_find_named_fmt(gpu, "rgba8"),
		.renderable = true,
		.host_readable = true,
		.blit_dst = true,
	));
	if(!tex)
	{
		printf("FAIL could not create a %dx%d target texture\n", w, h);
		return false;
	}
	struct pl_frame target = {
		.num_planes = 1,
		.planes = { { .texture = tex, .components = 4, .component_mapping = { 0, 1, 2, 3 } } },
		.repr = pl_color_repr_rgb,
		/* same colour space as the source, so no transfer conversion moves the values */
		.color = { .primaries = PL_COLOR_PRIM_BT_709, .transfer = PL_COLOR_TRC_BT_1886 },
		.crop = { 0, 0, (float)w, (float)h },
	};
	const struct pl_frame *frames[] = { &t->src };
	const float timestamps[] = { 0.0f };
	struct pl_frame_mix mix = { .num_frames = 1, .frames = frames, .timestamps = timestamps, .vsync_duration = 1.0f };
	bool ok = chiaki_render_core_draw(&t->core, &mix, true, &target, false);
	if(ok)
		ok = pl_tex_download(gpu, pl_tex_transfer_params(.tex = tex, .ptr = pixels, .row_pitch = (size_t)w * 4));
	pl_tex_destroy(gpu, &tex);
	if(!ok)
		printf("FAIL render or read-back of %dx%d\n", w, h);
	return ok;
}

static void patch_mean(const uint8_t *pixels, int w, int h, int cx, int cy, double out[3])
{
	double sum[3] = { 0, 0, 0 };
	int n = 0;
	for(int y = cy - PATCH; y <= cy + PATCH; y++)
		for(int x = cx - PATCH; x <= cx + PATCH; x++)
		{
			if(x < 0 || y < 0 || x >= w || y >= h)
				continue;
			const uint8_t *p = pixels + ((size_t)y * w + x) * 4;
			for(int c = 0; c < 3; c++)
				sum[c] += p[c];
			n++;
		}
	for(int c = 0; c < 3; c++)
		out[c] = n ? sum[c] / n : 0;
}

static void check_rgb(const char *label, const uint8_t *pixels, int w, int h, int cx, int cy, const double expect01[3])
{
	double got[3];
	patch_mean(pixels, w, h, cx, cy, got);
	bool ok = true;
	double exp[3];
	for(int c = 0; c < 3; c++)
	{
		exp[c] = expect01[c] * 255.0;
		if(fabs(got[c] - exp[c]) > TOLERANCE)
			ok = false;
	}
	checks_run++;
	if(!ok)
		checks_failed++;
	printf("%s %-40s at (%4d,%4d): got %6.1f %6.1f %6.1f, expected %6.1f %6.1f %6.1f\n",
		ok ? "PASS" : "FAIL", label, cx, cy, got[0], got[1], got[2], exp[0], exp[1], exp[2]);
}

static void check_bars(const char *case_name, const uint8_t *pixels, int w, int h, int cy)
{
	/* white, green, red and blue: a swapped U/V order shows up in red and blue */
	static const int checked[] = { 0, 3, 5, 6 };
	for(size_t i = 0; i < sizeof(checked) / sizeof(checked[0]); i++)
	{
		int b = checked[i];
		int cx = (int)((b + 0.5) * w / BAR_COUNT);
		char label[96];
		snprintf(label, sizeof(label), "%s: %s bar", case_name, bar_names[b]);
		check_rgb(label, pixels, w, h, cx, cy, bars[b]);
	}
}

int main(int argc, char **argv)
{
	const char *shader_dir = argc > 1 ? argv[1] : NULL;
	TestCtx t;
	memset(&t, 0, sizeof(t));
	chiaki_log_init(&t.log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, chiaki_log_cb_print, NULL);

	t.pl_log = chiaki_render_pl_log_create(&t.log);
	if(!chiaki_render_vk_init(&t.vk, t.pl_log, &t.log, NULL))
	{
		printf("FAIL no headless Vulkan device (is MoltenVK installed?)\n");
		return 1;
	}
	ChiakiRenderParams params;
	chiaki_render_params_init_default(&params);
	if(!chiaki_render_core_init(&t.core, &t.log, t.pl_log, t.vk.vulkan->gpu, shader_dir, &params))
	{
		printf("FAIL could not create the libplacebo renderer\n");
		return 1;
	}
	printf("Hooks loaded: FSR %s, FSRCNNX8 %s, FSRCNNX16 %s\n", t.core.fsr_hook ? "yes" : "no",
		t.core.fsrcnnx8_hook ? "yes" : "no", t.core.fsrcnnx16_hook ? "yes" : "no");
	checks_run++;
	if(!t.core.fsr_hook || !t.core.fsrcnnx8_hook || !t.core.fsrcnnx16_hook)
	{
		checks_failed++;
		printf("FAIL shader hooks from %s\n", shader_dir ? shader_dir : "(none)");
	}
	else
		printf("PASS shader hooks from %s\n", shader_dir);

	t.r = calloc(1, sizeof(*t.r));
	t.r->log = &t.log;
	atomic_init(&t.r->zero_copy_disabled, false);

	AVFrame *frame = make_bars_frame();
	if(!frame || !chiaki_render_map_direct(t.r, t.vk.vulkan->gpu, t.src_tex, frame, &t.src))
	{
		printf("FAIL could not make or map the NV12 test frame\n");
		return 1;
	}
	av_frame_free(&frame);

	uint8_t *pixels = malloc(1280 * 960 * 4);

	/* 1. default params, normal */
	t.core.mode = CHIAKI_RENDER_MODE_NORMAL;
	if(render_to(&t, 1280, 720, pixels))
		check_bars("default/normal 1280x720", pixels, 1280, 720, 360);
	else
		checks_failed++;

	/* 2. stretch */
	t.core.mode = CHIAKI_RENDER_MODE_STRETCH;
	if(render_to(&t, 1280, 720, pixels))
		check_bars("default/stretch 1280x720", pixels, 1280, 720, 360);
	else
		checks_failed++;

	/* 3. custom preset with debanding on */
	ChiakiRenderParams custom = params;
	custom.video_preset = CHIAKI_RENDER_PRESET_CUSTOM;
	custom.placebo_deband_enabled = true;
	chiaki_render_core_set_params(&t.core, &custom);
	t.core.mode = CHIAKI_RENDER_MODE_NORMAL;
	if(render_to(&t, 1280, 720, pixels))
		check_bars("custom+deband/normal 1280x720", pixels, 1280, 720, 360);
	else
		checks_failed++;
	chiaki_render_core_set_params(&t.core, &params);

	/* 4. another aspect ratio: normal letterboxes, stretch fills */
	static const double black[3] = { 0, 0, 0 };
	t.core.mode = CHIAKI_RENDER_MODE_NORMAL;
	if(render_to(&t, 1280, 960, pixels))
	{
		check_bars("default/normal 1280x960", pixels, 1280, 960, 480);
		check_rgb("default/normal 1280x960: top black bar", pixels, 1280, 960, (int)(3.5 * 1280 / BAR_COUNT), 40, black);
	}
	else
		checks_failed++;
	t.core.mode = CHIAKI_RENDER_MODE_STRETCH;
	if(render_to(&t, 1280, 960, pixels))
		check_rgb("default/stretch 1280x960: green at the top", pixels, 1280, 960, (int)(3.5 * 1280 / BAR_COUNT), 40, bars[3]);
	else
		checks_failed++;

	free(pixels);
	pl_unmap_avframe(t.vk.vulkan->gpu, &t.src);
	for(int i = 0; i < CHIAKI_RENDER_DIRECT_TEX_COUNT; i++)
		pl_tex_destroy(t.vk.vulkan->gpu, &t.src_tex[i]);
	free(t.r);
	chiaki_render_core_fini(&t.core);
	chiaki_render_vk_fini(&t.vk);
	pl_log_destroy(&t.pl_log);

	printf("chiaki-render-test: %d of %d checks passed\n", checks_run - checks_failed, checks_run);
	return checks_failed ? 1 : 0;
}
