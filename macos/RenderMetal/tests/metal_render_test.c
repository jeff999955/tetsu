/*
 * chiaki-metal-render-test (task TSK-403). Usage: chiaki-metal-render-test <metal resources folder>
 *
 * Renders test frames offscreen with the real encode code (chiaki_mtl_renderer_render_offscreen,
 * src/metal_render_internal.h) and checks known pixel values. The test frames are 75 % colour
 * bars, made here with the forward YUV formulas (independent of the renderer's matrices):
 * - SDR: NV12, BT.709, limited range;
 * - HDR: P010, BT.2020, PQ, limited range. The renderer draws its PQ code values to an
 *   RGBA16Float target (no tone mapping, DEC-406), so the bars come back as they went in.
 * Task TSK-405 adds the post-processing checks: a banded gradient has fewer steps with deband on,
 * and each colour adjustment moves a known pixel in the right direction.
 * Exit code 0 means pass.
 */

#include "metal_render_internal.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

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

/* The codes of pixel (x, y) of a w x h test frame. */
typedef void (*CodesFn)(const FrameKind *k, int x, int y, int w, void *ctx, unsigned *Y, unsigned *cb, unsigned *cr);

static bool make_frame(const FrameKind *k, int w, int h, CodesFn fn, void *ctx, ChiakiVideoFrame *out);

static void bars_codes(const FrameKind *k, int x, int y, int w, void *ctx, unsigned *Y, unsigned *cb, unsigned *cr)
{
	(void)y;
	(void)ctx;
	rgb_to_codes(k, bars[x * BAR_COUNT / w], Y, cb, cr);
}

/* A w x h frame of vertical bars (bar i covers columns [i*w/8, (i+1)*w/8)). */
static bool make_bars_frame(const FrameKind *k, int w, int h, ChiakiVideoFrame *out)
{
	return make_frame(k, w, h, bars_codes, NULL, out);
}

static bool make_frame(const FrameKind *k, int w, int h, CodesFn fn, void *ctx, ChiakiVideoFrame *out)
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
			fn(k, x, row, w, ctx, &y, &cb, &cr);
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
		/* P3 D65 mastering display, 1000 cd/m^2 */
		ChiakiVideoHdrMetadata *m = &out->color.hdr_metadata;
		out->color.has_hdr_metadata = true;
		m->display_primaries_x[0] = 34000; m->display_primaries_y[0] = 16000;
		m->display_primaries_x[1] = 13250; m->display_primaries_y[1] = 34500;
		m->display_primaries_x[2] = 7500; m->display_primaries_y[2] = 3000;
		m->white_point_x = 15635;
		m->white_point_y = 16450;
		m->max_display_mastering_luminance = 10000000;
		m->min_display_mastering_luminance = 50;
		m->max_cll = 1000;
		m->max_fall = 400;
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

static void test_hdr_helpers(void)
{
	ChiakiVideoColor c;
	memset(&c, 0, sizeof(c));
	c.color_primaries = 1;
	c.transfer_characteristics = 1;
	CHECK(chiaki_mtl_output_kind(&c) == CHIAKI_MTL_OUTPUT_SDR_709);
	c.color_primaries = 9;
	CHECK(chiaki_mtl_output_kind(&c) == CHIAKI_MTL_OUTPUT_SDR_2020);
	c.transfer_characteristics = 16;
	CHECK(chiaki_mtl_output_kind(&c) == CHIAKI_MTL_OUTPUT_PQ);
	c.transfer_characteristics = 18;
	CHECK(chiaki_mtl_output_kind(&c) == CHIAKI_MTL_OUTPUT_HLG);

	/* SEI payloads: big-endian, primaries G, B, R */
	ChiakiVideoHdrMetadata m;
	memset(&m, 0, sizeof(m));
	m.display_primaries_x[0] = 0x0102; m.display_primaries_y[0] = 0x0304; /* R */
	m.display_primaries_x[1] = 0x1112; m.display_primaries_y[1] = 0x1314; /* G */
	m.display_primaries_x[2] = 0x2122; m.display_primaries_y[2] = 0x2324; /* B */
	m.white_point_x = 0x3132;
	m.white_point_y = 0x3334;
	m.max_display_mastering_luminance = 0x41424344;
	m.min_display_mastering_luminance = 0x51525354;
	m.max_cll = 0x6162;
	m.max_fall = 0x6364;
	uint8_t mdcv[24], clli[4];
	chiaki_mtl_hdr10_sei(&m, mdcv, clli);
	static const uint8_t want_mdcv[24] = {
		0x11, 0x12, 0x13, 0x14, 0x21, 0x22, 0x23, 0x24, 0x01, 0x02, 0x03, 0x04,
		0x31, 0x32, 0x33, 0x34, 0x41, 0x42, 0x43, 0x44, 0x51, 0x52, 0x53, 0x54 };
	static const uint8_t want_clli[4] = { 0x61, 0x62, 0x63, 0x64 };
	CHECK(memcmp(mdcv, want_mdcv, 24) == 0);
	CHECK(memcmp(clli, want_clli, 4) == 0);

	/* The Y row of RGB to XYZ is the luma weights of the matrix */
	double x[9];
	chiaki_mtl_rgb_to_xyz(false, x);
	CHECK(fabs(x[1] - 0.2126) < 1e-3 && fabs(x[4] - 0.7152) < 1e-3 && fabs(x[7] - 0.0722) < 1e-3);
	chiaki_mtl_rgb_to_xyz(true, x);
	CHECK(fabs(x[1] - 0.2627) < 1e-3 && fabs(x[4] - 0.6780) < 1e-3 && fabs(x[7] - 0.0593) < 1e-3);
}

/* How CoreGraphics reads the renderer's colour spaces */
static void test_colorspaces(void)
{
	static const double in[][3] = { { 1, 1, 1 }, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 0.5, 0.5, 0.5 } };
	for(int i = 0; i < 5; i++)
	{
		double out[3] = { -1, -1, -1 };
		bool ok = chiaki_mtl_test_convert_color(CHIAKI_MTL_OUTPUT_SDR_709, "kCGColorSpaceSRGB", in[i], out);
		double lin[3] = { -1, -1, -1 };
		chiaki_mtl_test_convert_color(CHIAKI_MTL_OUTPUT_SDR_709, "kCGColorSpaceLinearSRGB", in[i], lin);
		printf("     SDR 709 (%.2f, %.2f, %.2f) -> sRGB (%.4f, %.4f, %.4f), linear (%.4f, %.4f, %.4f)\n",
			in[i][0], in[i][1], in[i][2], out[0], out[1], out[2], lin[0], lin[1], lin[2]);
		CHECK(ok);
		if(i < 4)
		{
			/* white stays white, a primary stays pure (same primaries as sRGB) */
			ok = fabs(out[0] - in[i][0]) < 0.01 && fabs(out[1] - in[i][1]) < 0.01 && fabs(out[2] - in[i][2]) < 0.01;
			CHECK(ok);
		}
		else
		{
			/* sRGB curve, not gamma 2.4 (0.189): linear ((0.5 + 0.055) / 1.055)^2.4 = 0.214 */
			ok = fabs(lin[0] - 0.2140) < 0.005 && fabs(lin[1] - 0.2140) < 0.005 && fabs(lin[2] - 0.2140) < 0.005;
			CHECK(ok);
		}
	}
	/* SDR BT.2020: white stays white; 0.5 grey has the sRGB curve too */
	{
		const double w[3] = { 1, 1, 1 }, g[3] = { 0.5, 0.5, 0.5 };
		double ow[3] = { -1, -1, -1 }, og[3] = { -1, -1, -1 };
		bool ok2 = chiaki_mtl_test_convert_color(CHIAKI_MTL_OUTPUT_SDR_2020, "kCGColorSpaceSRGB", w, ow);
		printf("     SDR 2020 white -> sRGB (%.4f, %.4f, %.4f)\n", ow[0], ow[1], ow[2]);
		CHECK(ok2 && fabs(ow[0] - 1) < 0.01 && fabs(ow[1] - 1) < 0.01 && fabs(ow[2] - 1) < 0.01);
		ok2 = chiaki_mtl_test_convert_color(CHIAKI_MTL_OUTPUT_SDR_2020, "kCGColorSpaceLinearSRGB", g, og);
		printf("     SDR 2020 grey 0.5 -> linear (%.4f, %.4f, %.4f)\n", og[0], og[1], og[2]);
		CHECK(ok2 && fabs(og[1] - 0.2140) < 0.005);
	}
	/* PQ 0.508 is about 100 cd/m^2 */
	const double pq[3] = { 0.508, 0.508, 0.508 };
	double out[3] = { -1, -1, -1 };
	bool ok = chiaki_mtl_test_convert_color(CHIAKI_MTL_OUTPUT_PQ, "kCGColorSpaceExtendedLinearSRGB", pq, out);
	printf("     PQ 0.508 -> extended linear sRGB (%.4f, %.4f, %.4f)\n", out[0], out[1], out[2]);
	CHECK(ok);
	/* CoreGraphics: extended linear 1.0 = 203 cd/m^2. The renderer's opticalOutputScale (203)
	 * relies on this convention. */
	ok = fabs(out[0] - 100.0 / 203.0) < 0.01;
	CHECK(ok);
}

static bool rect_eq(const ChiakiMtlRect *r, double x, double y, double w, double h)
{
	return fabs(r->x - x) < 1e-6 && fabs(r->y - y) < 1e-6 && fabs(r->w - w) < 1e-6 && fabs(r->h - h) < 1e-6;
}

static void test_geometry(void)
{
	ChiakiMtlRect d;
	/* 16:9 frame in a 4:3 view */
	chiaki_mtl_dest_rect(CHIAKI_RENDER_MODE_NORMAL, -1.0f, 1920, 1080, 640, 480, &d);
	CHECK(rect_eq(&d, 0, 60, 640, 360));
	chiaki_mtl_dest_rect(CHIAKI_RENDER_MODE_STRETCH, -1.0f, 1920, 1080, 640, 480, &d);
	CHECK(rect_eq(&d, 0, 0, 640, 480));
	chiaki_mtl_dest_rect(CHIAKI_RENDER_MODE_ZOOM, -1.0f, 1920, 1080, 640, 480, &d);
	CHECK(rect_eq(&d, -320.0 * 4.0 / 3.0 + 320.0, 0, 480.0 * 16.0 / 9.0, 480));
	/* zoom_factor 0: one view pixel per frame pixel; 1: two */
	chiaki_mtl_dest_rect(CHIAKI_RENDER_MODE_ZOOM, 0.0f, 320, 180, 640, 480, &d);
	CHECK(rect_eq(&d, 160, 150, 320, 180));
	chiaki_mtl_dest_rect(CHIAKI_RENDER_MODE_ZOOM, 1.0f, 320, 180, 640, 480, &d);
	CHECK(rect_eq(&d, 0, 60, 640, 360));

	/* Visible part of the zoom-fill rectangle: the middle 3/4 of the frame columns */
	ChiakiMtlVisible v;
	chiaki_mtl_dest_rect(CHIAKI_RENDER_MODE_ZOOM, -1.0f, 1920, 1080, 640, 480, &d);
	CHECK(chiaki_mtl_visible_part(&d, 1920, 1080, 640, 480, &v));
	CHECK(v.dst_x == 0 && v.dst_y == 0 && v.dst_w == 640 && v.dst_h == 480);
	CHECK(fabs(v.src.x - 240.0) < 1.0 && fabs(v.src.w - 1440.0) < 2.0 && v.src.y == 0.0 && v.src.h == 1080.0);
	/* A letterbox edge inside the view keeps the whole source edge */
	d.x = 0.0; d.y = 65.75; d.w = 1512.0; d.h = 850.5;
	CHECK(chiaki_mtl_visible_part(&d, 1920, 1080, 1512, 982, &v));
	CHECK(v.dst_y == 66 && v.dst_h == 850);
	CHECK(v.src.y == 0.0 && v.src.h == 1080.0);
	/* Nothing visible */
	d.x = 700.0; d.y = 0.0; d.w = 100.0; d.h = 100.0;
	CHECK(!chiaki_mtl_visible_part(&d, 320, 180, 640, 480, &v));
}

static bool is_black(const float *px)
{
	return px[0] < 0.01f && px[1] < 0.01f && px[2] < 0.01f;
}

/* Renders the SDR bars into a 640x480 target in each render mode. */
static void test_modes(ChiakiLog *log)
{
	ChiakiMtlRenderParams params = default_params();
	params.upscaler = CHIAKI_MTL_UPSCALER_BILINEAR;
	params.downscaler = CHIAKI_MTL_DOWNSCALER_BILINEAR;
	ChiakiMtlRenderer *r = chiaki_mtl_renderer_create_offscreen(&params, log);
	CHECK(r != NULL);
	if(!r)
		return;
	const int w = 640, h = 480;
	float *rgba = calloc((size_t)w * h * 4, sizeof(float));
	ChiakiVideoFrame frame;
	CHECK(make_bars_frame(&kind_sdr, SRC_W, SRC_H, &frame));

	/* normal: letterbox, bars in rows 60..419 */
	chiaki_mtl_renderer_set_mode(r, CHIAKI_RENDER_MODE_NORMAL);
	CHECK(chiaki_mtl_renderer_render_offscreen(r, &frame, w, h, rgba));
	CHECK(check_bars("normal", rgba, w, h, 0, 60, 640, 360, 0.015f));
	CHECK(is_black(pixel(rgba, w, 100, 30)) && is_black(pixel(rgba, w, 100, 450)));

	/* stretch: bars over the whole target */
	chiaki_mtl_renderer_set_mode(r, CHIAKI_RENDER_MODE_STRETCH);
	CHECK(chiaki_mtl_renderer_render_offscreen(r, NULL, w, h, rgba));
	CHECK(check_bars("stretch", rgba, w, h, 0, 0, 640, 480, 0.015f));
	CHECK(!is_black(pixel(rgba, w, 100, 5)) && !is_black(pixel(rgba, w, 100, 475)));

	/* zoom fill: image 853.3 x 480, x from -106.7; the first and last bars are cropped */
	chiaki_mtl_renderer_set_mode(r, CHIAKI_RENDER_MODE_ZOOM);
	CHECK(chiaki_mtl_renderer_render_offscreen(r, NULL, w, h, rgba));
	CHECK(check_bars("zoom", rgba, w, h, -320.0 * 4.0 / 3.0 + 320.0, 0, 480.0 * 16.0 / 9.0, 480, 0.015f));
	CHECK(!is_black(pixel(rgba, w, 2, 240)) && !is_black(pixel(rgba, w, 320, 2)));

	/* zoom_factor 0: frame 1:1 in the centre (160..479, 150..329), black around it */
	params.zoom_factor = 0.0f;
	chiaki_mtl_renderer_set_params(r, &params);
	CHECK(chiaki_mtl_renderer_render_offscreen(r, NULL, w, h, rgba));
	CHECK(check_bars("zoom_factor 0", rgba, w, h, 160, 150, 320, 180, 0.015f));
	CHECK(is_black(pixel(rgba, w, 100, 240)) && is_black(pixel(rgba, w, 320, 100)));

	free(rgba);
	chiaki_mtl_renderer_destroy(r);
}

static const char *path_name(ChiakiMtlScalePath p)
{
	switch(p)
	{
		case CHIAKI_MTL_SCALE_METALFX: return "metalfx";
		case CHIAKI_MTL_SCALE_LANCZOS: return "lanczos";
		default: return "direct";
	}
}

static void test_scale_path_choice(void)
{
	ChiakiMtlRenderParams p = default_params();
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 1920, 1080) == CHIAKI_MTL_SCALE_DIRECT);
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 3840, 2160) == CHIAKI_MTL_SCALE_METALFX);
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 1280, 720) == CHIAKI_MTL_SCALE_LANCZOS);
	/* up in x, down in y: the downscaler */
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 2560, 720) == CHIAKI_MTL_SCALE_LANCZOS);
	p.upscaler = CHIAKI_MTL_UPSCALER_LANCZOS;
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 3840, 2160) == CHIAKI_MTL_SCALE_LANCZOS);
	p.upscaler = CHIAKI_MTL_UPSCALER_BILINEAR;
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 3840, 2160) == CHIAKI_MTL_SCALE_DIRECT);
	/* VideoToolbox super resolution: MetalFX does the rest of the upscale */
	p.upscaler = CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION;
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 3840, 2160) == CHIAKI_MTL_SCALE_METALFX);
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 1280, 720) == CHIAKI_MTL_SCALE_LANCZOS);
	p.downscaler = CHIAKI_MTL_DOWNSCALER_BILINEAR;
	CHECK(chiaki_mtl_scale_path(&p, 1920, 1080, 1280, 720) == CHIAKI_MTL_SCALE_DIRECT);
}

/* The super resolution factor rule (docs/super-resolution/): the smallest supported
 * whole-number factor that fills the view, else the largest; none if the view is not larger.
 * 1.5x never counts (softer than MetalFX, owner test). */
static void test_sr_pick_factor(void)
{
	const float f720[] = { 1.5f };
	const float f540[] = { 2.0f, 1.5f };
	const float f360[] = { 4.0f, 2.0f, 1.5f };
	/* 720p: only 1.5x, so none (MetalFX) */
	CHECK(chiaki_mtl_sr_pick_factor(f720, 1, 1280, 720, 1920, 1080) == 0.0f);
	CHECK(chiaki_mtl_sr_pick_factor(f720, 1, 1280, 720, 3840, 2160) == 0.0f);
	/* 540p: 2x even where 1.5x would fill the view */
	CHECK(chiaki_mtl_sr_pick_factor(f540, 2, 960, 540, 1440, 810) == 2.0f);
	CHECK(chiaki_mtl_sr_pick_factor(f540, 2, 960, 540, 1920, 1080) == 2.0f);
	CHECK(chiaki_mtl_sr_pick_factor(f540, 2, 960, 540, 1600, 900) == 2.0f);
	/* no factor is enough: the largest */
	CHECK(chiaki_mtl_sr_pick_factor(f540, 2, 640, 360, 1920, 1080) == 2.0f);
	/* the smallest that fills the view */
	CHECK(chiaki_mtl_sr_pick_factor(f360, 3, 320, 180, 640, 360) == 2.0f);
	CHECK(chiaki_mtl_sr_pick_factor(f360, 3, 320, 180, 1280, 720) == 4.0f);
	/* one pixel short by rounding is enough */
	CHECK(chiaki_mtl_sr_pick_factor(f540, 2, 960, 540, 1919, 1079) == 2.0f);
	/* the view is not larger: none */
	CHECK(chiaki_mtl_sr_pick_factor(f720, 1, 1280, 720, 1280, 720) == 0.0f);
	CHECK(chiaki_mtl_sr_pick_factor(f720, 1, 1280, 720, 960, 540) == 0.0f);
	/* no factor: none */
	CHECK(chiaki_mtl_sr_pick_factor(NULL, 0, 1920, 1080, 3840, 2160) == 0.0f);
}

/* Renders the bars of kind k with one scaler setting to w x h in mode and checks the bars
 * and the path that the renderer used. */
static void scale_case(ChiakiLog *log, const FrameKind *k, int upscaler, int downscaler, ChiakiRenderMode mode,
	int w, int h, ChiakiMtlScalePath want_path)
{
	ChiakiMtlRenderParams params = default_params();
	params.upscaler = upscaler;
	params.downscaler = downscaler;
	ChiakiMtlRenderer *r = chiaki_mtl_renderer_create_offscreen(&params, log);
	CHECK(r != NULL);
	if(!r)
		return;
	chiaki_mtl_renderer_set_mode(r, mode);
	ChiakiVideoFrame frame;
	float *rgba = calloc((size_t)w * h * 4, sizeof(float));
	bool drawn = make_bars_frame(k, SRC_W, SRC_H, &frame) && chiaki_mtl_renderer_render_offscreen(r, &frame, w, h, rgba);
	CHECK(drawn);
	const ChiakiMtlScalePath used = chiaki_mtl_renderer_last_scale_path(r);
	char what[128];
	snprintf(what, sizeof(what), "%s %dx%d -> %dx%d mode %d, upscaler %d, downscaler %d: %s",
		k->bits == 8 ? "SDR" : "HDR", SRC_W, SRC_H, w, h, (int)mode, upscaler, downscaler, path_name(used));
	printf("     %s\n", what);
	if(drawn)
	{
		ChiakiMtlRect d;
		chiaki_mtl_dest_rect(mode, -1.0f, SRC_W, SRC_H, w, h, &d);
		bool ok = check_bars(what, rgba, w, h, d.x, d.y, d.w, d.h, 0.02f);
		CHECK(ok);
		ok = used == want_path;
		CHECK(ok);
	}
	free(rgba);
	chiaki_mtl_renderer_destroy(r);
}

static void test_scalers(ChiakiLog *log)
{
	const ChiakiRenderMode N = CHIAKI_RENDER_MODE_NORMAL;
	const int FX = CHIAKI_MTL_UPSCALER_METALFX, UL = CHIAKI_MTL_UPSCALER_LANCZOS, UB = CHIAKI_MTL_UPSCALER_BILINEAR;
	const int DL = CHIAKI_MTL_DOWNSCALER_LANCZOS, DB = CHIAKI_MTL_DOWNSCALER_BILINEAR;
	for(int i = 0; i < 2; i++)
	{
		const FrameKind *k = i ? &kind_hdr : &kind_sdr;
		/* up 2x and 3x */
		scale_case(log, k, FX, DL, N, 640, 360, CHIAKI_MTL_SCALE_METALFX);
		scale_case(log, k, FX, DL, N, 960, 540, CHIAKI_MTL_SCALE_METALFX);
		scale_case(log, k, FX, DL, N, 1280, 720, CHIAKI_MTL_SCALE_METALFX); /* 4x: 720p on a 5K view */
		scale_case(log, k, UL, DL, N, 640, 360, CHIAKI_MTL_SCALE_LANCZOS);
		scale_case(log, k, UB, DL, N, 640, 360, CHIAKI_MTL_SCALE_DIRECT);
		/* down 1/2 */
		scale_case(log, k, FX, DL, N, 160, 90, CHIAKI_MTL_SCALE_LANCZOS);
		scale_case(log, k, FX, DB, N, 160, 90, CHIAKI_MTL_SCALE_DIRECT);
		/* each mode with the default scalers, view 4:3 */
		scale_case(log, k, FX, DL, CHIAKI_RENDER_MODE_NORMAL, 640, 480, CHIAKI_MTL_SCALE_METALFX);
		scale_case(log, k, FX, DL, CHIAKI_RENDER_MODE_STRETCH, 640, 480, CHIAKI_MTL_SCALE_METALFX);
		scale_case(log, k, FX, DL, CHIAKI_RENDER_MODE_ZOOM, 640, 480, CHIAKI_MTL_SCALE_METALFX);
		scale_case(log, k, UL, DL, CHIAKI_RENDER_MODE_ZOOM, 640, 480, CHIAKI_MTL_SCALE_LANCZOS);
	}
}

static void wait_ms(int ms)
{
	struct timespec ts = { ms / 1000, (long)(ms % 1000) * 1000000L };
	nanosleep(&ts, NULL);
}

static void test_stats_window(void)
{
	ChiakiMtlStats s;
	const uint64_t t0 = 1000000000ULL;
	chiaki_mtl_stats_init(&s, t0);
	for(int i = 0; i < 60; i++)
	{
		const uint64_t arrival = t0 + (uint64_t)i * 16000;
		chiaki_mtl_stats_add_present(&s, arrival + 1000, arrival + 5000, arrival);
	}
	chiaki_mtl_stats_add_lost(&s, t0 + 10, 3);
	chiaki_mtl_stats_add_dropped(&s, t0 + 20, 2);
	ChiakiRenderStats out;
	chiaki_mtl_stats_get(&s, t0 + 500000, &out);
	CHECK(out.render_fps == 0.0 && out.frames_lost == 0); /* window not complete yet */
	chiaki_mtl_stats_get(&s, t0 + 1000000, &out);
	CHECK(fabs(out.render_fps - 60.0) < 1e-6);
	CHECK(fabs(out.present_latency_ms - 4.0) < 1e-6);
	CHECK(fabs(out.decode_to_present_ms - 5.0) < 1e-6);
	CHECK(out.frames_lost == 3 && out.frames_dropped == 2);
	/* a whole window without events */
	chiaki_mtl_stats_get(&s, t0 + 3500000, &out);
	CHECK(out.render_fps == 0.0 && out.frames_lost == 0 && out.frames_dropped == 0);
	chiaki_mtl_stats_fini(&s);
}

/* Offscreen frames count as presented at the command buffer completion. */
static void test_stats_offscreen(ChiakiLog *log)
{
	ChiakiMtlRenderParams params = default_params();
	ChiakiMtlRenderer *r = chiaki_mtl_renderer_create_offscreen(&params, log);
	CHECK(r != NULL);
	if(!r)
		return;
	float *rgba = calloc((size_t)SRC_W * SRC_H * 4, sizeof(float));
	bool drawn = true;
	for(int i = 0; i < 5; i++)
	{
		ChiakiVideoFrame frame;
		drawn = drawn && make_bars_frame(&kind_sdr, SRC_W, SRC_H, &frame);
		frame.frames_lost = 2;
		drawn = drawn && chiaki_mtl_renderer_render_offscreen(r, &frame, SRC_W, SRC_H, rgba);
	}
	CHECK(drawn);
	free(rgba);
	ChiakiRenderStats st;
	chiaki_mtl_renderer_get_stats(r, &st);
	CHECK(st.render_fps == 0.0); /* the first window is not complete */
	wait_ms(1100);
	chiaki_mtl_renderer_get_stats(r, &st);
	printf("     offscreen stats: fps %.2f, present latency %.3f ms, decode to present %.3f ms, lost %d, dropped %d\n",
		st.render_fps, st.present_latency_ms, st.decode_to_present_ms, st.frames_lost, st.frames_dropped);
	CHECK(st.render_fps > 0.0 && st.render_fps <= 5.0);
	CHECK(st.decode_to_present_ms > 0.0);
	CHECK(st.frames_lost == 10 && st.frames_dropped == 0);
	chiaki_mtl_renderer_destroy(r);
}

/* The layer path: create on a CAMetalLayer, resize, present, change params and mode,
 * destroy. The layer is not in a window, so this checks the threads and the layer
 * properties, not the picture. */
static void test_layer_path(ChiakiLog *log)
{
	void *layer = chiaki_mtl_test_layer_create();
	CHECK(layer != NULL);
	ChiakiMtlRenderParams params = default_params();
	params.vsync_enabled = true;
	ChiakiMtlRenderer *r = chiaki_mtl_renderer_create(layer, &params, log);
	CHECK(r != NULL);
	if(!r)
	{
		chiaki_mtl_test_layer_destroy(layer);
		return;
	}

	/* create and destroy at once (the app's probe does that) */
	ChiakiMtlRenderer *probe = chiaki_mtl_renderer_create(layer, &params, log);
	CHECK(probe != NULL);
	chiaki_mtl_renderer_destroy(probe);

	chiaki_mtl_renderer_resize(r, 640, 360);
	chiaki_mtl_renderer_set_mode(r, CHIAKI_RENDER_MODE_ZOOM);
	bool all_queued = true;
	for(int i = 0; i < 30; i++)
	{
		ChiakiVideoFrame frame;
		if(!make_bars_frame(i % 2 ? &kind_hdr : &kind_sdr, SRC_W, SRC_H, &frame))
		{
			all_queued = false;
			break;
		}
		frame.pts = i / 60.0;
		frame.frames_lost = 1;
		all_queued = chiaki_mtl_renderer_present_frame(r, &frame) && all_queued;
		all_queued = all_queued && frame.pixel_buffer == NULL; /* ownership moved */
		wait_ms(5);
	}
	CHECK(all_queued);
	wait_ms(100);

	ChiakiMtlTestLayerInfo info;
	chiaki_mtl_test_layer_info(layer, &info);
	printf("     layer: %ux%u, pixel format %llu, display sync %d, EDR %d, colour space \"%s\"\n",
		info.drawable_w, info.drawable_h, (unsigned long long)info.pixel_format, info.display_sync,
		info.wants_edr, info.colorspace);
	CHECK(info.drawable_w == 640 && info.drawable_h == 360);
	CHECK(info.display_sync);
	/* The last frame was HDR (PQ): RGBA16Float, EDR, PQ colour space, HDR10 metadata */
	CHECK(info.pixel_format == 115 /* MTLPixelFormatRGBA16Float */);
	CHECK(info.wants_edr && info.has_edr_metadata);
	CHECK(strstr(info.colorspace, "2100_PQ") != NULL);

	/* An SDR frame switches back */
	ChiakiVideoFrame sdr;
	CHECK(make_bars_frame(&kind_sdr, SRC_W, SRC_H, &sdr));
	chiaki_mtl_renderer_present_frame(r, &sdr);
	wait_ms(100);
	chiaki_mtl_test_layer_info(layer, &info);
	printf("     layer after SDR: pixel format %llu, EDR %d, colour space \"%s\"\n",
		(unsigned long long)info.pixel_format, info.wants_edr, info.colorspace);
	CHECK(info.pixel_format == 80 /* MTLPixelFormatBGRA8Unorm */);
	CHECK(!info.wants_edr && !info.has_edr_metadata);
	CHECK(strcmp(info.colorspace, "kCGColorSpaceSRGB") == 0); /* sRGB curve, not an unnamed gamma 2.4 */

	/* 30 frames with frames_lost 1, given in the first second of the renderer. Frames that
	 * the system did not present (the layer is in no window) count as dropped. */
	wait_ms(1000);
	ChiakiRenderStats st;
	chiaki_mtl_renderer_get_stats(r, &st);
	printf("     layer stats: fps %.2f, present latency %.3f ms, decode to present %.3f ms, lost %d, dropped %d\n",
		st.render_fps, st.present_latency_ms, st.decode_to_present_ms, st.frames_lost, st.frames_dropped);
	CHECK(st.frames_lost == 30);
	CHECK(st.render_fps > 0.0 || st.frames_dropped > 0);

	params.vsync_enabled = false;
	chiaki_mtl_renderer_set_params(r, &params);
	wait_ms(50);
	chiaki_mtl_test_layer_info(layer, &info);
	CHECK(!info.display_sync);

	/* NULL renderer: the frame is released, not queued */
	ChiakiVideoFrame frame;
	CHECK(make_bars_frame(&kind_sdr, SRC_W, SRC_H, &frame));
	CHECK(!chiaki_mtl_renderer_present_frame(NULL, &frame));
	CHECK(frame.pixel_buffer == NULL);

	/* destroy with a frame still pending */
	CHECK(make_bars_frame(&kind_sdr, SRC_W, SRC_H, &frame));
	chiaki_mtl_renderer_present_frame(r, &frame);
	chiaki_mtl_renderer_destroy(r);
	chiaki_mtl_test_layer_destroy(layer);
}

/* ------------------------------------------------------------------------------------------
 * Deband (task TSK-405)
 * ------------------------------------------------------------------------------------------ */

static void test_deband_values(void)
{
	ChiakiMtlRenderParams p = default_params();
	ChiakiMtlDebandValues v;
	chiaki_mtl_deband_values(&p, &v);
	CHECK(v.iterations == 1 && v.threshold == 3.0f && v.radius == 16.0f && v.grain == 4.0f);
	CHECK(chiaki_mtl_deband_active(&p));
	/* the "default" preset ignores the four values */
	p.deband_preset = CHIAKI_MTL_DEBAND_PRESET_DEFAULT;
	p.deband_iterations = 0;
	p.deband_grain = 0.0f;
	chiaki_mtl_deband_values(&p, &v);
	CHECK(v.iterations == 1 && v.threshold == 3.0f && v.radius == 16.0f && v.grain == 4.0f);
	/* clamped values; nothing to do is off */
	p.deband_preset = CHIAKI_MTL_DEBAND_PRESET_NONE;
	p.deband_iterations = -3;
	p.deband_threshold = -1.0f;
	chiaki_mtl_deband_values(&p, &v);
	CHECK(v.iterations == 0 && v.threshold == 0.0f && v.grain == 0.0f);
	CHECK(!chiaki_mtl_deband_active(&p));
	p.deband_iterations = 1000;
	chiaki_mtl_deband_values(&p, &v);
	CHECK(v.iterations == 16);
	p = default_params();
	p.deband_enabled = false;
	CHECK(!chiaki_mtl_deband_active(&p));

	/* uniforms: off is all zero, so the shader skips the deband */
	ChiakiVideoColor c;
	memset(&c, 0, sizeof(c));
	c.matrix_coefficients = 1;
	ChiakiMtlYuvConvert conv;
	chiaki_mtl_yuv_convert_init(&conv, &c, 8, 1920);
	chiaki_mtl_post_init(&conv, &p, &c, 8, 7);
	CHECK(conv.deband[0] == 0.0f && conv.deband[3] == 0.0f);
	p.deband_enabled = true;
	chiaki_mtl_post_init(&conv, &p, &c, 8, 7);
	CHECK(conv.deband[0] == 1.0f && fabsf(conv.deband[1] - 0.003f) < 1e-7f && conv.deband[2] == 16.0f
		&& fabsf(conv.deband[3] - 0.004f) < 1e-7f);
	CHECK(fabsf(conv.neutral[0] - 16.0f / 255.0f) < 1e-6f && fabsf(conv.neutral[1] - 128.0f / 255.0f) < 1e-6f);
	/* HDR: the grain is scaled by 203 / peak (1000 cd/m^2 mastering display) */
	c.transfer_characteristics = 16;
	c.has_hdr_metadata = true;
	c.hdr_metadata.max_display_mastering_luminance = 10000000;
	chiaki_mtl_post_init(&conv, &p, &c, 10, 7);
	CHECK(fabsf(conv.deband[3] - 0.004f * 0.203f) < 1e-7f);
}

#define GRAD_W 768
#define GRAD_H 64
#define GRAD_BAND 24 /* pixels per code: narrower than 2 * radius */
#define GRAD_Y0 100

/* A banded grey ramp: Y = GRAD_Y0 + x / GRAD_BAND (one code per band), no chroma. */
static void gradient_codes(const FrameKind *k, int x, int y, int w, void *ctx, unsigned *Y, unsigned *cb, unsigned *cr)
{
	(void)k;
	(void)y;
	(void)w;
	(void)ctx;
	*Y = GRAD_Y0 + (unsigned)(x / GRAD_BAND);
	*cb = *cr = 128;
}

/* Steps of an image of a grey ramp: the column means of R (over all rows, in 8 bit codes)
 * that differ from their left neighbour by more than half a code. *mean gets the mean of
 * all pixels in codes. */
static int count_steps(const float *rgba, int w, int h, double *mean)
{
	int steps = 0;
	double prev = 0.0, sum = 0.0;
	for(int x = 0; x < w; x++)
	{
		double col = 0.0;
		for(int y = 0; y < h; y++)
			col += pixel(rgba, w, x, y)[0];
		col = col * 255.0 / h;
		sum += col;
		if(x > 0 && fabs(col - prev) > 0.5)
			steps++;
		prev = col;
	}
	*mean = sum / w;
	return steps;
}

/* Renders the gradient with p into w x h (mode stretch) and counts its steps. */
static int render_gradient_steps(ChiakiLog *log, const ChiakiMtlRenderParams *p, int w, int h, double *mean,
	ChiakiMtlScalePath *path)
{
	ChiakiMtlRenderer *r = chiaki_mtl_renderer_create_offscreen(p, log);
	if(!r)
		return -1;
	chiaki_mtl_renderer_set_mode(r, CHIAKI_RENDER_MODE_STRETCH);
	ChiakiVideoFrame frame;
	float *rgba = calloc((size_t)w * h * 4, sizeof(float));
	int steps = -1;
	if(rgba && make_frame(&kind_sdr, GRAD_W, GRAD_H, gradient_codes, NULL, &frame)
		&& chiaki_mtl_renderer_render_offscreen(r, &frame, (uint32_t)w, (uint32_t)h, rgba))
		steps = count_steps(rgba, w, h, mean);
	if(path)
		*path = chiaki_mtl_renderer_last_scale_path(r);
	free(rgba);
	chiaki_mtl_renderer_destroy(r);
	return steps;
}

static void test_deband_gradient(ChiakiLog *log)
{
	const int bands = GRAD_W / GRAD_BAND;
	/* the ideal mean of the ramp in R'G'B' codes: Y codes (limited range) to full range */
	const double ideal = ((GRAD_Y0 + (bands - 1) / 2.0) - 16.0) * 255.0 / 219.0;
	ChiakiMtlRenderParams p = default_params();
	p.upscaler = CHIAKI_MTL_UPSCALER_BILINEAR;
	p.downscaler = CHIAKI_MTL_DOWNSCALER_BILINEAR;

	/* 1:1, deband off: every band edge is a step (checks the metric) */
	double mean_off = 0.0, mean_on = 0.0;
	p.deband_enabled = false;
	const int off = render_gradient_steps(log, &p, GRAD_W, GRAD_H, &mean_off, NULL);
	p.deband_enabled = true;
	const int on = render_gradient_steps(log, &p, GRAD_W, GRAD_H, &mean_on, NULL);
	printf("     gradient 1:1, %d bands of %d px: steps deband off %d, on %d; mean off %.3f, on %.3f, ideal %.3f\n",
		bands, GRAD_BAND, off, on, mean_off, mean_on, ideal);
	CHECK(off == bands - 1);
	CHECK(on >= 0 && on <= off / 4);
	CHECK(fabs(mean_on - mean_off) < 0.5);

	/* without grain, deband alone removes the steps too */
	p.deband_grain = 0.0f;
	const int on_no_grain = render_gradient_steps(log, &p, GRAD_W, GRAD_H, &mean_on, NULL);
	printf("     gradient 1:1, deband without grain: steps %d\n", on_no_grain);
	CHECK(on_no_grain >= 0 && on_no_grain <= off / 4);
	p.deband_grain = 4.0f;

	/* bilinear 2x: the deband pass runs on source pixels before the scaling */
	ChiakiMtlScalePath path = CHIAKI_MTL_SCALE_METALFX;
	p.deband_enabled = false;
	const int off2 = render_gradient_steps(log, &p, GRAD_W * 2, GRAD_H * 2, &mean_off, NULL);
	p.deband_enabled = true;
	const int on2 = render_gradient_steps(log, &p, GRAD_W * 2, GRAD_H * 2, &mean_on, &path);
	printf("     gradient bilinear 2x: steps deband off %d, on %d (path %s)\n", off2, on2, path_name(path));
	/* bilinear can split an edge into two smaller steps */
	CHECK(off2 >= bands - 1);
	CHECK(on2 >= 0 && on2 <= off2 / 4);
	CHECK(path == CHIAKI_MTL_SCALE_DIRECT);

	/* MetalFX 2x */
	p.upscaler = CHIAKI_MTL_UPSCALER_METALFX;
	const int on_fx = render_gradient_steps(log, &p, GRAD_W * 2, GRAD_H * 2, &mean_on, &path);
	printf("     gradient %s 2x, deband on: steps %d\n", path_name(path), on_fx);
	CHECK(on_fx >= 0 && on_fx <= off2 / 4);
}

/* Deband keeps real edges: the 1:1 bars without grain change by less than the threshold. */
static void test_deband_edges(ChiakiLog *log)
{
	for(int i = 0; i < 2; i++)
	{
		const FrameKind *k = i ? &kind_hdr : &kind_sdr;
		ChiakiMtlRenderParams p = default_params();
		p.deband_grain = 0.0f;
		p.deband_iterations = 4;
		float *img[2] = { calloc((size_t)SRC_W * SRC_H * 4, sizeof(float)), calloc((size_t)SRC_W * SRC_H * 4, sizeof(float)) };
		bool drawn = true;
		for(int j = 0; j < 2; j++)
		{
			p.deband_enabled = j == 1;
			ChiakiMtlRenderer *r = chiaki_mtl_renderer_create_offscreen(&p, log);
			ChiakiVideoFrame frame;
			drawn = drawn && r && make_bars_frame(k, SRC_W, SRC_H, &frame)
				&& chiaki_mtl_renderer_render_offscreen(r, &frame, SRC_W, SRC_H, img[j]);
			chiaki_mtl_renderer_destroy(r);
		}
		CHECK(drawn);
		float max_diff = 0.0f;
		size_t at = 0;
		for(size_t n = 0; drawn && n < (size_t)SRC_W * SRC_H * 4; n++)
			if(fabsf(img[0][n] - img[1][n]) > max_diff)
			{
				max_diff = fabsf(img[0][n] - img[1][n]);
				at = n;
			}
		printf("     largest change at (%zu, %zu), channel %zu: %.4f to %.4f\n", (at / 4) % SRC_W, at / 4 / SRC_W, at % 4,
			img[0][at], img[1][at]);
		printf("     %s bars, deband 4 iterations without grain: max difference %.5f\n", k->bits == 8 ? "SDR" : "HDR", max_diff);
		/* A pixel can only move to an average that is within the threshold (0.003 per plane):
		 * after the YUV matrix (chroma gain up to 1.86 * 255 / 224) that is at most 2 codes.
		 * A bar edge is a jump of 0.75 and stays. */
		CHECK(max_diff <= 2.0f / 255.0f + 1e-4f);
		free(img[0]);
		free(img[1]);
	}
}

/* ------------------------------------------------------------------------------------------
 * Colour adjustment (task TSK-405)
 * ------------------------------------------------------------------------------------------ */

static const float adjust_rgb[3] = { 0.5f, 0.4f, 0.3f };

static void solid_codes(const FrameKind *k, int x, int y, int w, void *ctx, unsigned *Y, unsigned *cb, unsigned *cr)
{
	(void)x;
	(void)y;
	(void)w;
	rgb_to_codes(k, (const float *)ctx, Y, cb, cr);
}

/* Renders a solid adjust_rgb frame of kind k with p (deband off) 1:1 and returns the centre. */
static bool render_adjusted(ChiakiLog *log, const FrameKind *k, const ChiakiMtlRenderParams *p, float out[3])
{
	ChiakiMtlRenderParams q = *p;
	q.deband_enabled = false;
	ChiakiMtlRenderer *r = chiaki_mtl_renderer_create_offscreen(&q, log);
	if(!r)
		return false;
	const int w = 64, h = 64;
	float *rgba = calloc((size_t)w * h * 4, sizeof(float));
	ChiakiVideoFrame frame;
	bool ok = rgba && make_frame(k, w, h, solid_codes, (void *)adjust_rgb, &frame)
		&& chiaki_mtl_renderer_render_offscreen(r, &frame, w, h, rgba);
	if(ok)
		memcpy(out, pixel(rgba, w, w / 2, h / 2), 3 * sizeof(float));
	free(rgba);
	chiaki_mtl_renderer_destroy(r);
	return ok;
}

static bool near3(const float a[3], float r, float g, float b, float tol)
{
	return fabsf(a[0] - r) <= tol && fabsf(a[1] - g) <= tol && fabsf(a[2] - b) <= tol;
}

/* The R'G'B' matrices of pl_color_repr_decode (libplacebo 7.360, BT.709 limited range),
 * divided by its neutral matrix: the colour adjustment must give the same. */
static void test_color_adjust_parity(void)
{
	static const struct
	{
		const char *name;
		float hue, temperature;
		double want[9];
	} cases[] = {
		{ "hue 1.0", 1.0f, 0.0f, { 0.78986, 0.83953, -0.62938, -0.02621, 0.78884, 0.23737, 0.87845, -0.38035, 0.50191 } },
		{ "temperature -1", 0.0f, -1.0f, { 1.18858, 0.50189, 0.07142, -0.04788, 0.84777, 0.04716, -0.01687, -0.09038, 0.37809 } },
		{ "temperature +1", 0.0f, 1.0f, { 0.95926, -0.11389, -0.02078, 0.01014, 1.03280, -0.03164, 0.00997, 0.05298, 1.34221 } },
	};
	ChiakiVideoColor c;
	memset(&c, 0, sizeof(c));
	c.color_primaries = 1;
	c.transfer_characteristics = 1;
	c.matrix_coefficients = 1;
	for(size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++)
	{
		ChiakiMtlRenderParams p = default_params();
		p.hue = cases[i].hue;
		p.temperature = cases[i].temperature;
		double m[9], b[3];
		float inv_gamma;
		chiaki_mtl_color_adjust(&p, &c, m, b, &inv_gamma);
		double err = 0.0;
		for(int j = 0; j < 9; j++)
			err = fmax(err, fabs(m[j] - cases[i].want[j]));
		printf("     %s: largest difference to libplacebo %.6f\n", cases[i].name, err);
		CHECK(err < 1e-3);
	}
}

static void test_color_adjust(ChiakiLog *log)
{
	const float tol = 2.0f / 255.0f;
	const float R = adjust_rgb[0], G = adjust_rgb[1], B = adjust_rgb[2];
	const float Y = 0.2126f * R + 0.7152f * G + 0.0722f * B;
	ChiakiMtlRenderParams base = default_params();
	float ref[3], px[3];

	/* the defaults change nothing; off changes nothing */
	base.color_adjustment_enabled = false;
	CHECK(render_adjusted(log, &kind_sdr, &base, ref));
	printf("     colour adjustment reference (%.4f, %.4f, %.4f)\n", ref[0], ref[1], ref[2]);
	CHECK(near3(ref, R, G, B, tol));
	base.color_adjustment_enabled = true;
	CHECK(render_adjusted(log, &kind_sdr, &base, px));
	CHECK(near3(px, ref[0], ref[1], ref[2], 0.5f / 255.0f));
	ChiakiMtlRenderParams p = base;
	p.color_adjustment_enabled = false;
	p.brightness = 0.3f;
	p.contrast = 0.2f;
	p.saturation = 0.0f;
	p.hue = 1.0f;
	p.gamma = 3.0f;
	p.temperature = 1.0f;
	CHECK(render_adjusted(log, &kind_sdr, &p, px));
	CHECK(near3(px, ref[0], ref[1], ref[2], 0.5f / 255.0f));

	struct
	{
		const char *name;
		float brightness, contrast, saturation, hue, gamma, temperature;
		float want[3]; /* < 0: checked below */
	} cases[] = {
		{ "brightness +0.1", 0.1f, 1, 1, 0, 1, 0, { R + 0.1f, G + 0.1f, B + 0.1f } },
		{ "brightness -0.1", -0.1f, 1, 1, 0, 1, 0, { R - 0.1f, G - 0.1f, B - 0.1f } },
		{ "contrast 1.5", 0, 1.5f, 1, 0, 1, 0, { R * 1.5f, G * 1.5f, B * 1.5f } },
		{ "contrast 0.5", 0, 0.5f, 1, 0, 1, 0, { R * 0.5f, G * 0.5f, B * 0.5f } },
		{ "saturation 0", 0, 1, 0, 0, 1, 0, { Y, Y, Y } },
		{ "saturation 1.5", 0, 1, 1.5f, 0, 1, 0, { Y + 1.5f * (R - Y), Y + 1.5f * (G - Y), Y + 1.5f * (B - Y) } },
		{ "hue pi", 0, 1, 1, (float)M_PI, 1, 0, { 2 * Y - R, 2 * Y - G, 2 * Y - B } },
		{ "gamma 2", 0, 1, 1, 0, 2, 0, { sqrtf(R), sqrtf(G), sqrtf(B) } },
		{ "gamma 0.5", 0, 1, 1, 0, 0.5f, 0, { R * R, G * G, B * B } },
		{ "temperature +1", 0, 1, 1, 0, 1, 1, { -1 } },
		{ "temperature -1", 0, 1, 1, 0, 1, -1, { -1 } },
		{ "hue 1.0", 0, 1, 1, 1.0f, 1, 0, { -1 } },
	};
	for(size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++)
	{
		p = base;
		p.brightness = cases[i].brightness;
		p.contrast = cases[i].contrast;
		p.saturation = cases[i].saturation;
		p.hue = cases[i].hue;
		p.gamma = cases[i].gamma;
		p.temperature = cases[i].temperature;
		bool ok = render_adjusted(log, &kind_sdr, &p, px);
		printf("     %s: (%.4f, %.4f, %.4f)\n", cases[i].name, px[0], px[1], px[2]);
		CHECK(ok);
		if(cases[i].want[0] >= 0.0f)
		{
			ok = near3(px, cases[i].want[0], cases[i].want[1], cases[i].want[2], tol);
			if(!ok)
				fprintf(stderr, "  %s: want (%.4f, %.4f, %.4f)\n", cases[i].name,
					cases[i].want[0], cases[i].want[1], cases[i].want[2]);
			CHECK(ok);
		}
	}

	/* temperature: warmer (-1) has more red than blue, cooler (+1) more blue */
	float warm[3], cool[3];
	p = base;
	p.temperature = -1.0f;
	CHECK(render_adjusted(log, &kind_sdr, &p, warm));
	p.temperature = 1.0f;
	CHECK(render_adjusted(log, &kind_sdr, &p, cool));
	CHECK(warm[2] / warm[0] < ref[2] / ref[0] - 0.05f);
	CHECK(cool[2] / cool[0] > ref[2] / ref[0] + 0.05f);
	/* hue 1.0 rad: the colour changes, the luma stays */
	p = base;
	p.hue = 1.0f;
	CHECK(render_adjusted(log, &kind_sdr, &p, px));
	const float py = 0.2126f * px[0] + 0.7152f * px[1] + 0.0722f * px[2];
	CHECK(!near3(px, ref[0], ref[1], ref[2], 0.05f) && fabsf(py - Y) < tol);

	/* HDR (P010, PQ): the same adjustment works on the PQ signal */
	p = base;
	p.color_adjustment_enabled = false;
	float hdr_ref[3], hdr[3];
	CHECK(render_adjusted(log, &kind_hdr, &p, hdr_ref));
	p.color_adjustment_enabled = true;
	p.brightness = 0.1f;
	p.saturation = 0.0f;
	CHECK(render_adjusted(log, &kind_hdr, &p, hdr));
	const float hy = 0.2627f * R + 0.6780f * G + 0.0593f * B + 0.1f;
	printf("     HDR saturation 0, brightness +0.1: (%.4f, %.4f, %.4f) from (%.4f, %.4f, %.4f)\n",
		hdr[0], hdr[1], hdr[2], hdr_ref[0], hdr_ref[1], hdr_ref[2]);
	CHECK(near3(hdr, hy, hy, hy, tol));
}

/* ------------------------------------------------------------------------------------------
 * Render time per frame with and without post-processing (GPU time, no readback)
 * ------------------------------------------------------------------------------------------ */

static int cmp_double(const void *a, const void *b)
{
	const double x = *(const double *)a, y = *(const double *)b;
	return x < y ? -1 : x > y;
}

#define TIME_ROUNDS 60

/* Median GPU ms per frame of a sw x sh frame of kind k drawn to dw x dh, with post-processing
 * off (out[0]) and on (out[1]). The two renderers draw in turns, after a warm-up, so that a
 * change of the GPU clock hits both. */
static bool gpu_ms_off_on(ChiakiLog *log, const FrameKind *k, const ChiakiMtlRenderParams *params[2], int sw, int sh,
	int dw, int dh, double out[2], ChiakiMtlScalePath path[2])
{
	ChiakiMtlRenderer *r[2] = { NULL, NULL };
	static double samples[2][TIME_ROUNDS];
	bool ok = true;
	for(int j = 0; j < 2; j++)
	{
		r[j] = chiaki_mtl_renderer_create_offscreen(params[j], log);
		ChiakiVideoFrame frame;
		ok = ok && r[j] && make_bars_frame(k, sw, sh, &frame)
			&& chiaki_mtl_renderer_render_offscreen(r[j], &frame, dw, dh, NULL);
	}
	for(int i = 0; ok && i < 10; i++) /* warm up */
		for(int j = 0; j < 2; j++)
			ok = chiaki_mtl_renderer_render_offscreen(r[j], NULL, dw, dh, NULL) && ok;
	for(int i = 0; ok && i < TIME_ROUNDS; i++)
		for(int j = 0; j < 2; j++)
		{
			ok = chiaki_mtl_renderer_render_offscreen(r[j], NULL, dw, dh, NULL) && ok;
			samples[j][i] = chiaki_mtl_renderer_last_gpu_ms(r[j]);
		}
	for(int j = 0; j < 2; j++)
	{
		qsort(samples[j], TIME_ROUNDS, sizeof(double), cmp_double);
		out[j] = ok ? samples[j][TIME_ROUNDS / 2] : -1.0;
		path[j] = chiaki_mtl_renderer_last_scale_path(r[j]);
		chiaki_mtl_renderer_destroy(r[j]);
	}
	return ok;
}

static void test_render_time(ChiakiLog *log)
{
	ChiakiMtlRenderParams off = default_params();
	off.deband_enabled = false;
	off.color_adjustment_enabled = false;
	/* every pass on, with every colour adjustment away from neutral */
	ChiakiMtlRenderParams on = default_params();
	on.brightness = 0.02f;
	on.contrast = 1.05f;
	on.saturation = 1.1f;
	on.hue = 0.05f;
	on.gamma = 1.1f;
	on.temperature = 0.1f;
	struct
	{
		const char *name;
		const FrameKind *k;
		int sw, sh;
	} cases[] = {
		{ "4K SDR 3840x2160 1:1", &kind_sdr, 3840, 2160 },
		{ "4K HDR 3840x2160 1:1", &kind_hdr, 3840, 2160 },
		{ "1080p SDR to 4K", &kind_sdr, 1920, 1080 },
	};
	const ChiakiMtlRenderParams *params[2] = { &off, &on };
	for(size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++)
	{
		double t[2];
		ChiakiMtlScalePath path[2];
		const bool ok = gpu_ms_off_on(log, cases[i].k, params, cases[i].sw, cases[i].sh, 3840, 2160, t, path);
		printf("     RENDER TIME %s (%s): post-processing off %.3f ms, all on %.3f ms per frame (GPU, median of %d)\n",
			cases[i].name, path_name(path[1]), t[0], t[1], TIME_ROUNDS);
		CHECK(ok && t[0] > 0.0 && t[1] > 0.0);
		CHECK(path[0] == path[1]);
	}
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
	test_hdr_helpers();
	test_colorspaces();
	test_geometry();
	test_modes(&log);
	test_scale_path_choice();
	test_sr_pick_factor();
	test_scalers(&log);
	test_deband_values();
	test_deband_gradient(&log);
	test_deband_edges(&log);
	test_color_adjust_parity();
	test_color_adjust(&log);
	test_render_time(&log);
	test_stats_window();
	test_stats_offscreen(&log);
	test_layer_path(&log);

	chiaki_mtl_set_resource_dir(NULL);
	printf(failures ? "chiaki-metal-render-test: FAILED\n" : "chiaki-metal-render-test: passed\n");
	return failures ? 1 : 0;
}
