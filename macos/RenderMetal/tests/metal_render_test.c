/*
 * chiaki-metal-render-test (task M). Usage: chiaki-metal-render-test <metal resources folder>
 *
 * Renders test frames offscreen with the real encode code (chiaki_mtl_renderer_render_offscreen,
 * src/metal_render_internal.h) and checks known pixel values. The test frames are 75 % colour
 * bars, made here with the forward YUV formulas (independent of the renderer's matrices):
 * - SDR: NV12, BT.709, limited range;
 * - HDR: P010, BT.2020, PQ, limited range.
 * Exit code 0 means pass.
 */

#include "metal_render_internal.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;

#define CHECK(cond) do { \
	if(!(cond)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); failures++; } \
	else printf("ok   %s\n", #cond); \
} while(0)

/* ------------------------------------------------------------------------------------------
 * Test frames
 * ------------------------------------------------------------------------------------------ */

#define BAR_COUNT 8
static const float bars[BAR_COUNT][3] = {
	{ 0.75f, 0.75f, 0.75f }, /* white */
	{ 0.75f, 0.75f, 0.0f },  /* yellow */
	{ 0.0f, 0.75f, 0.75f },  /* cyan */
	{ 0.0f, 0.75f, 0.0f },   /* green */
	{ 0.75f, 0.0f, 0.75f },  /* magenta */
	{ 0.75f, 0.0f, 0.0f },   /* red */
	{ 0.0f, 0.0f, 0.75f },   /* blue */
	{ 0.0f, 0.0f, 0.0f }     /* black */
};

#define SRC_W 320
#define SRC_H 180

typedef struct { int bits; double kr, kb; } FrameKind;
static const FrameKind kind_sdr = { 8, 0.2126, 0.0722 };
static const FrameKind kind_hdr = { 10, 0.2627, 0.0593 };

/* Limited range codes of an R'G'B' colour. */
static void rgb_to_codes(const FrameKind *k, const float rgb[3], unsigned *y, unsigned *cb, unsigned *cr)
{
	const double kg = 1.0 - k->kr - k->kb;
	const double Y = k->kr * rgb[0] + kg * rgb[1] + k->kb * rgb[2];
	const double pb = (rgb[2] - Y) / (2.0 * (1.0 - k->kb));
	const double pr = (rgb[0] - Y) / (2.0 * (1.0 - k->kr));
	const double d = (double)(1 << (k->bits - 8));
	*y = (unsigned)lround(16.0 * d + 219.0 * d * Y);
	*cb = (unsigned)lround(128.0 * d + 224.0 * d * pb);
	*cr = (unsigned)lround(128.0 * d + 224.0 * d * pr);
}

/* A w x h frame of vertical bars (bar i covers columns [i*w/8, (i+1)*w/8)). */
static bool make_bars_frame(const FrameKind *k, int w, int h, ChiakiVideoFrame *out)
{
	memset(out, 0, sizeof(*out));
	const OSType fmt = k->bits == 8 ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
		: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
	CFDictionaryRef empty = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
		&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *keys[] = { kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferMetalCompatibilityKey };
	const void *values[] = { empty, kCFBooleanTrue };
	CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
		&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CVPixelBufferRef buf = NULL;
	CVReturn ret = CVPixelBufferCreate(kCFAllocatorDefault, (size_t)w, (size_t)h, fmt, attrs, &buf);
	CFRelease(attrs);
	CFRelease(empty);
	if(ret != kCVReturnSuccess || !buf)
		return false;

	CVPixelBufferLockBaseAddress(buf, 0);
	uint8_t *yp = CVPixelBufferGetBaseAddressOfPlane(buf, 0);
	uint8_t *cp = CVPixelBufferGetBaseAddressOfPlane(buf, 1);
	const size_t ys = CVPixelBufferGetBytesPerRowOfPlane(buf, 0);
	const size_t cs = CVPixelBufferGetBytesPerRowOfPlane(buf, 1);
	for(int row = 0; row < h; row++)
	{
		for(int x = 0; x < w; x++)
		{
			unsigned y, cb, cr;
			rgb_to_codes(k, bars[x * BAR_COUNT / w], &y, &cb, &cr);
			if(k->bits == 8)
				yp[row * ys + x] = (uint8_t)y;
			else
				((uint16_t *)(yp + row * ys))[x] = (uint16_t)(y << 6);
			if((row & 1) || (x & 1))
				continue;
			if(k->bits == 8)
			{
				cp[(row / 2) * cs + x] = (uint8_t)cb;
				cp[(row / 2) * cs + x + 1] = (uint8_t)cr;
			}
			else
			{
				uint16_t *c16 = (uint16_t *)(cp + (row / 2) * cs);
				c16[x] = (uint16_t)(cb << 6);
				c16[x + 1] = (uint16_t)(cr << 6);
			}
		}
	}
	CVPixelBufferUnlockBaseAddress(buf, 0);

	out->pixel_buffer = buf;
	out->pts = 1.0;
	out->duration = 1.0 / 60.0;
	if(k->bits == 8)
	{
		out->color.color_primaries = 1;
		out->color.transfer_characteristics = 1;
		out->color.matrix_coefficients = 1;
	}
	else
	{
		out->color.color_primaries = 9;
		out->color.transfer_characteristics = 16;
		out->color.matrix_coefficients = 9;
	}
	out->color.full_range = false;
	return true;
}

/* ------------------------------------------------------------------------------------------
 * Pixel checks
 * ------------------------------------------------------------------------------------------ */

static const float *pixel(const float *rgba, int w, int x, int y)
{
	return rgba + ((size_t)y * w + x) * 4;
}

static bool near_rgb(const float *px, const float rgb[3], float tol)
{
	return fabsf(px[0] - rgb[0]) <= tol && fabsf(px[1] - rgb[1]) <= tol && fabsf(px[2] - rgb[2]) <= tol;
}

/* Checks the centre of each bar of an image that covers [x0, x0+iw) x [y0, y0+ih) of the
 * target (iw, ih: image size in target pixels). Bars outside the target are skipped. */
static bool check_bars(const char *what, const float *rgba, int w, int h, double x0, double y0,
	double iw, double ih, float tol)
{
	bool ok = true;
	int checked = 0;
	const int y = (int)(y0 + ih / 2.0);
	for(int i = 0; i < BAR_COUNT; i++)
	{
		const int x = (int)(x0 + (i + 0.5) * iw / BAR_COUNT);
		if(x < 0 || x >= w || y < 0 || y >= h)
			continue;
		checked++;
		const float *px = pixel(rgba, w, x, y);
		if(!near_rgb(px, bars[i], tol))
		{
			fprintf(stderr, "  %s: bar %d at (%d, %d) is (%.4f, %.4f, %.4f), want (%.4f, %.4f, %.4f) +- %.3f\n",
				what, i, x, y, px[0], px[1], px[2], bars[i][0], bars[i][1], bars[i][2], tol);
			ok = false;
		}
	}
	if(checked < 2)
	{
		fprintf(stderr, "  %s: only %d bars inside the target\n", what, checked);
		ok = false;
	}
	return ok;
}

/* ------------------------------------------------------------------------------------------
 * Tests
 * ------------------------------------------------------------------------------------------ */

static ChiakiMtlRenderParams default_params(void)
{
	ChiakiMtlRenderParams p;
	memset(&p, 0, sizeof(p));
	p.upscaler = CHIAKI_MTL_UPSCALER_METALFX;
	p.downscaler = CHIAKI_MTL_DOWNSCALER_LANCZOS;
	p.deband_enabled = true;
	p.deband_iterations = 1;
	p.deband_threshold = 3.0f;
	p.deband_radius = 16.0f;
	p.deband_grain = 4.0f;
	p.color_adjustment_enabled = true;
	p.contrast = 1.0f;
	p.saturation = 1.0f;
	p.gamma = 1.0f;
	p.zoom_factor = -1.0f;
	return p;
}

static void test_contract_basics(ChiakiLog *log)
{
	ChiakiMtlRenderParams params = default_params();
	CHECK(chiaki_mtl_renderer_create(NULL, &params, log) == NULL);

	ChiakiVideoFrame frame;
	memset(&frame, 0, sizeof(frame));
	frame.pts = 1.0;
	chiaki_video_frame_release(&frame);
	CHECK(frame.pts == 0.0 && frame.pixel_buffer == NULL);
}

static void test_yuv_matrix(void)
{
	/* Limited range 8 bit BT.709: Y 235 and neutral chroma is white, Y 16 is black. */
	ChiakiVideoColor c;
	memset(&c, 0, sizeof(c));
	c.matrix_coefficients = 1;
	ChiakiMtlYuvConvert conv;
	CHECK(chiaki_mtl_yuv_convert_init(&conv, &c, 8, 1920));
	const float white[4] = { 235.0f / 255.0f, 128.0f / 255.0f, 128.0f / 255.0f, 1.0f };
	const float black[4] = { 16.0f / 255.0f, 128.0f / 255.0f, 128.0f / 255.0f, 1.0f };
	bool ok = true;
	for(int i = 0; i < 3; i++)
	{
		float w = 0.0f, b = 0.0f;
		for(int j = 0; j < 4; j++)
		{
			w += conv.row[i][j] * white[j];
			b += conv.row[i][j] * black[j];
		}
		ok = ok && fabsf(w - 1.0f) < 1e-4f && fabsf(b) < 1e-4f;
	}
	CHECK(ok);
	CHECK(!chiaki_mtl_yuv_convert_init(&conv, &c, 12, 1920));

	/* Unspecified matrix: BT.2020 for PQ, else BT.709 */
	c.matrix_coefficients = 2;
	c.transfer_characteristics = 16;
	CHECK(chiaki_mtl_effective_matrix(&c) == 9);
	c.transfer_characteristics = 1;
	CHECK(chiaki_mtl_effective_matrix(&c) == 1);
}

/* Renders the bars of kind k 1:1 and checks them. */
static void test_convert_1to1(ChiakiLog *log, const FrameKind *k, const char *name)
{
	ChiakiMtlRenderParams params = default_params();
	ChiakiMtlRenderer *r = chiaki_mtl_renderer_create_offscreen(&params, log);
	CHECK(r != NULL);
	if(!r)
		return;
	ChiakiVideoFrame frame;
	bool made = make_bars_frame(k, SRC_W, SRC_H, &frame);
	CHECK(made);
	float *rgba = calloc((size_t)SRC_W * SRC_H * 4, sizeof(float));
	bool drawn = made && chiaki_mtl_renderer_render_offscreen(r, &frame, SRC_W, SRC_H, rgba);
	CHECK(drawn);
	if(drawn)
	{
		bool ok = check_bars(name, rgba, SRC_W, SRC_H, 0, 0, SRC_W, SRC_H, 0.01f);
		printf("     %s 1:1\n", name);
		CHECK(ok);
	}
	free(rgba);
	chiaki_mtl_renderer_destroy(r);
}

int main(int argc, char *argv[])
{
	ChiakiLog log;
	chiaki_log_init(&log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, chiaki_log_cb_print, NULL);
	if(argc < 2)
	{
		fprintf(stderr, "usage: %s <metal resources folder>\n", argv[0]);
		return 2;
	}
	chiaki_mtl_set_resource_dir(argv[1]);

	test_contract_basics(&log);
	test_yuv_matrix();
	test_convert_1to1(&log, &kind_sdr, "SDR NV12");
	test_convert_1to1(&log, &kind_hdr, "HDR P010");

	chiaki_mtl_set_resource_dir(NULL);
	printf(failures ? "chiaki-metal-render-test: FAILED\n" : "chiaki-metal-render-test: passed\n");
	return failures ? 1 : 0;
}
