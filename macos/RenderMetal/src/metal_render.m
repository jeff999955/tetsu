/*
 * The Metal renderer (contract CON-403 of docs/native-video/README.md, task TSK-403).
 *
 * This is the one Objective-C file of the renderer (DEC-410). It holds every Metal, Core Video
 * and Core Animation call. The parts without Metal are in the C files
 * (metal_render_internal.h).
 *
 * The opaque ChiakiMtlRenderer is a retained ChiakiMtlRendererObj (CFBridgingRetain).
 *
 * Frame path: CVPixelBuffer planes -> CVMetalTextureCache textures (no copy) -> YUV to R'G'B'
 * in chiaki_mtl_yuv_fragment -> scaler (MetalFX, MPS Lanczos or bilinear) -> drawable of
 * the CAMetalLayer.
 *
 * Post-processing (task TSK-405) is part of chiaki_mtl_yuv_fragment, so it works on the decoded
 * planes before the scaler: deband (post.c, the shader's chiaki_mtl_deband), then the colour
 * adjustment (folded into the YUV matrix by post.c, plus the shader's gamma). With both off
 * the shader skips them and the passes stay as above.
 *
 * Colour (DEC-406): the shader writes R'G'B' in the frame's own transfer. configure_layer sets
 * the layer's colour space to match (BT.1886 gamma 2.4 for SDR, BT.2100 PQ or HLG with EDR
 * and RGBA16Float for HDR) and the HDR10 metadata. macOS does the tone mapping.
 *
 * Platforms (docs/ipados/README.md, task TSK-603): the same file builds for macOS and iOS.
 * - TARGET_OS_OSX guards the macOS-only API (CAMetalLayer.displaySyncEnabled). On iOS the
 *   layer always syncs to the display, and vsync_enabled has no effect.
 * - CHIAKI_MTL_HAS_METALFX is 0 without <MetalFX/MetalFX.h> (the iOS Simulator SDK). The
 *   MetalFX upscaler then falls back to Lanczos and logs it once.
 * - On iOS, create reads the EDR headroom of the view's screen (UIScreen) and the output
 *   log line states it. The output kind does not depend on it: iOS, like macOS, tone maps
 *   the EDR content to the display (DEC-406).
 * - The iOS Simulator SDK has no presented handler on MTLDrawable: there, the stats take
 *   the end of the command buffer as the present time.
 *
 * Super resolution (docs/super-resolution/, upscaler CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION):
 * - use_frame runs VideoToolbox's VTLowLatencySuperResolutionScaler on the decoded pixel
 *   buffer, before map_frame. The larger pixel buffer then takes the path above as if the PS5
 *   had sent it; MetalFX scales the rest up, the downscaler scales it down.
 * - The factor is the smallest supported whole-number one whose output fills the frame's place
 *   in the view (chiaki_mtl_sr_pick_factor), else the largest. None if the view is not larger.
 *   1.5x is not used: softer than MetalFX Spatial (owner test). So 720p and 1080p use MetalFX;
 *   540p and 360p use 2x.
 * - The session starts on a serial dispatch queue (sr_queue): the ML model can take more than
 *   500 ms to load. Until it is ready the frames take the MetalFX path. A change of the source
 *   size or of the factor starts a new session; the old one ends on the same queue.
 * - The render thread processes one frame at a time, synchronously (processWithParameters:
 *   error:). Frames that come meanwhile wait in the pending slot, where the newest wins: at
 *   most one frame is in the processor. Frames never wait on the main thread.
 * - Fallback to MetalFX, logged once per reason: no API in this SDK (the iOS Simulator), not
 *   supported on this device, a source over the maximum size, a pixel format that the scaler
 *   does not take (10 bit, full range), a session that does not start. A frame that fails is drawn without super
 *   resolution, and super resolution stays off for the stream.
 * - The scaler fails on sources whose width or height is not a multiple of 16 (960x540,
 *   640x360; task TSK-502). Such a frame is copied (CPU, edge replication) into a padded buffer;
 *   the output keeps the padding, and the mapped frame's width and height (the picture) are
 *   smaller than its textures (tex_width, tex_height). The geometry uses the picture size,
 *   the texture coordinates the texture size: the padding is never drawn.
 * - Every 5 s with super resolution, the log gets "Metal renderer: stats sr <mean> ms".
 *
 * Threads (CON-403, as CON-204 of docs/native-macos-ui/README.md):
 * - present_frame (any thread) puts the frame into one pending slot and wakes the render
 *   thread. It never blocks: the caller holds the app's renderer slot lock. A frame that is
 *   still pending is replaced (dropped).
 * - resize, set_params and set_mode (main thread) store a request under the mutex.
 * - The render thread owns the Metal state and the layer properties. It takes the requests
 *   and the pending frame, then draws. Without a new frame, a request redraws the last one.
 */

#include <TargetConditionals.h>

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#if __has_include(<MetalFX/MetalFX.h>)
#import <MetalFX/MetalFX.h>
#define CHIAKI_MTL_HAS_METALFX 1
#else
/* The iOS Simulator SDK has no MetalFX (macos/CMakeLists.txt also drops it from the link) */
#define CHIAKI_MTL_HAS_METALFX 0
#endif
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <QuartzCore/QuartzCore.h>
#if !TARGET_OS_SIMULATOR && __has_include(<VideoToolbox/VTFrameProcessor_LowLatencySuperResolutionScaler.h>)
#import <VideoToolbox/VideoToolbox.h>
#define CHIAKI_MTL_HAS_VT_SR 1
#else
/* The iOS Simulator SDK has no VTFrameProcessor super resolution: the upscaler uses MetalFX */
#define CHIAKI_MTL_HAS_VT_SR 0
#endif
#include <stdatomic.h>
#if TARGET_OS_IOS
#import <UIKit/UIKit.h>
#endif

#include "metal_render_internal.h"

#include <math.h>
#include <pthread.h>
#include <stdarg.h>
#include <string.h>
#include <time.h>

static char *g_resource_dir_override = NULL;

void chiaki_mtl_set_resource_dir(const char *dir)
{
	free(g_resource_dir_override);
	g_resource_dir_override = dir ? strdup(dir) : NULL;
}

/* The statistics in an object, so that the presented handlers of frames still in flight keep
 * them alive after the renderer is gone. */
@interface ChiakiMtlStatsBox : NSObject
{
@public
	ChiakiMtlStats stats;
}
@end

@implementation ChiakiMtlStatsBox

- (instancetype)init
{
	if((self = [super init]))
		chiaki_mtl_stats_init(&stats, chiaki_mtl_now_us());
	return self;
}

- (void)dealloc
{
	chiaki_mtl_stats_fini(&stats);
}

@end

/* ------------------------------------------------------------------------------------------
 * Colour spaces (CoreGraphics is in the link line of CChiakiMetalRender)
 * ------------------------------------------------------------------------------------------ */

/* The layer colour space of an output kind (retained), or NULL. SDR: BT.1886 as a pure
 * gamma 2.4 (like libplacebo's default BT.1886 with a black display). */
static CGColorSpaceRef output_colorspace(ChiakiMtlOutputKind kind)
{
	switch(kind)
	{
		case CHIAKI_MTL_OUTPUT_PQ:
			return CGColorSpaceCreateWithName(kCGColorSpaceITUR_2100_PQ);
		case CHIAKI_MTL_OUTPUT_HLG:
			return CGColorSpaceCreateWithName(kCGColorSpaceITUR_2100_HLG);
		case CHIAKI_MTL_OUTPUT_SDR_2020:
		case CHIAKI_MTL_OUTPUT_SDR_709:
		default:
		{
			double m[9];
			chiaki_mtl_rgb_to_xyz(kind == CHIAKI_MTL_OUTPUT_SDR_2020, m);
			CGFloat matrix[9];
			for(int i = 0; i < 9; i++)
				matrix[i] = (CGFloat)m[i];
			const CGFloat white[3] = { (CGFloat)(0.3127 / 0.3290), 1.0, (CGFloat)((1.0 - 0.3127 - 0.3290) / 0.3290) };
			const CGFloat black[3] = { 0.0, 0.0, 0.0 };
			const CGFloat gamma[3] = { 2.4, 2.4, 2.4 };
			return CGColorSpaceCreateCalibratedRGB(white, black, gamma, matrix);
		}
	}
}

/* cd/m^2 of extended linear 1.0 for the PQ layer (CAEDRMetadata opticalOutputScale) */
#define CHIAKI_MTL_PQ_OPTICAL_OUTPUT_SCALE 203.0f

static MTLPixelFormat output_pixel_format(ChiakiMtlOutputKind kind)
{
	return chiaki_mtl_output_is_hdr(kind) ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm;
}

/* ------------------------------------------------------------------------------------------
 * A mapped frame: the pixel buffer and its two plane textures
 * ------------------------------------------------------------------------------------------ */

typedef struct chiaki_mtl_mapped_t
{
	CVPixelBufferRef buffer;
	CVMetalTextureRef luma;
	CVMetalTextureRef chroma;
	uint32_t width, height;         /* the picture: the frame, or the crop of a padded frame */
	uint32_t tex_width, tex_height; /* the luma plane (texture coordinates are relative to it) */
	unsigned bit_depth;
	ChiakiVideoColor color;
	uint64_t arrival_us; /* 0 once the frame was presented */
} ChiakiMtlMapped;

static void mapped_release(ChiakiMtlMapped *m)
{
	if(m->luma)
		CFRelease(m->luma);
	if(m->chroma)
		CFRelease(m->chroma);
	if(m->buffer)
		CVPixelBufferRelease(m->buffer);
	memset(m, 0, sizeof(*m));
}

/* ------------------------------------------------------------------------------------------
 * A super resolution session (docs/super-resolution/)
 * ------------------------------------------------------------------------------------------ */

typedef enum chiaki_mtl_sr_state_t
{
	CHIAKI_MTL_SR_STARTING = 0,
	CHIAKI_MTL_SR_READY = 1,
	CHIAKI_MTL_SR_FAILED = 2
} ChiakiMtlSrState;

/* One VTFrameProcessor session for one source size and factor. The render thread makes it and
 * reads state; sr_queue starts and ends the processor. error is set before state becomes
 * FAILED. */
@interface ChiakiMtlSrSession : NSObject
{
@public
	uint32_t in_w, in_h;
	float factor;
	bool padded;            /* in_w x in_h is the source padded to multiples of 16 */
	_Atomic int state;      /* ChiakiMtlSrState */
	_Atomic bool cancelled; /* the render thread no longer wants it: do not start */
	bool started;           /* render thread: the start is on sr_queue */
	NSString *error;
	double start_ms;
	CVPixelBufferPoolRef pool;     /* destination buffers */
	CVPixelBufferPoolRef src_pool; /* padded source buffers (only for a padded source) */
	uint32_t out_w, out_h;
#if CHIAKI_MTL_HAS_VT_SR
	VTLowLatencySuperResolutionScalerConfiguration *config;
	VTFrameProcessor *processor;
#endif
}
@end

@implementation ChiakiMtlSrSession

- (void)dealloc
{
	if(pool)
		CVPixelBufferPoolRelease(pool);
	if(src_pool)
		CVPixelBufferPoolRelease(src_pool);
}

@end

/* ------------------------------------------------------------------------------------------
 * The renderer object
 * ------------------------------------------------------------------------------------------ */

@interface ChiakiMtlRendererObj : NSObject
{
@public
	ChiakiLog *log;
	ChiakiMtlStatsBox *stats;
	id<MTLDevice> device;
	id<MTLCommandQueue> queue;
	id<MTLLibrary> library;
	CVMetalTextureCacheRef texture_cache;
	NSMutableDictionary<NSString *, id<MTLRenderPipelineState>> *pipelines;
	CAMetalLayer *layer; /* nil for the offscreen renderer */

	pthread_t thread;
	bool thread_started;
	pthread_mutex_t mutex;
	pthread_cond_t cond;

	/* mutex: requests to the render thread */
	bool stop;
	bool resize_pending;
	uint32_t width_next, height_next;
	bool params_pending;
	ChiakiMtlRenderParams params_next;
	bool mode_pending;
	ChiakiRenderMode mode_next;
	bool frame_pending;
	ChiakiVideoFrame pending;
	uint64_t pending_arrival_us;

	/* render thread only */
	ChiakiMtlRenderParams params;
	ChiakiRenderMode mode;
	uint32_t view_w, view_h;
	bool display_sync;
	ChiakiMtlMapped current;  /* the frame on screen, kept for redraws */
	bool unsupported_format_logged;
	bool map_failure_logged;
	/* scalers (DEC-407) */
#if CHIAKI_MTL_HAS_METALFX
	id<MTLFXSpatialScaler> metalfx;
#endif
	bool metalfx_unsupported;
	bool metalfx_failure_logged;
	MPSImageLanczosScale *lanczos;
	id<MTLTexture> converted_tex; /* pass A output */
	id<MTLTexture> scaled_tex;    /* scaler output */
	ChiakiMtlScalePath last_scale_path;
	uint32_t frame_seed;          /* the deband random seed, one per draw */
	double last_gpu_ms;           /* offscreen only */
	/* super resolution (docs/super-resolution/) */
	dispatch_queue_t sr_queue;     /* made with the first session */
	ChiakiMtlSrSession *sr;        /* the session for the current source, or nil */
	bool sr_disabled;              /* a frame failed: off for the rest of the stream */
	char sr_note[256];             /* the last super resolution line in the log */
	int64_t sr_pts;                /* presentation time stamps of the processor frames */
	bool sr_last_applied;          /* the last new frame went through it */
	double sr_last_ms;
	double sr_last_pad_ms;         /* the padding copy of the last frame, part of sr_last_ms */
	double sr_sum_ms, sr_max_ms;   /* stats since sr_window_us */
	uint32_t sr_count;
	uint64_t sr_window_us;
	/* what the layer is set up for (configure_layer) */
	bool output_valid;
	ChiakiMtlOutputKind output_kind;
	bool output_has_hdr_metadata;
	ChiakiVideoHdrMetadata output_hdr_metadata;
	/* EDR headroom of the display (display_headroom), 0 if unknown. Set before the render
	 * thread starts, then only read. */
	float edr_headroom_current;
	float edr_headroom_potential;
}
@end

@implementation ChiakiMtlRendererObj

- (void)dealloc
{
	if(frame_pending)
		chiaki_video_frame_release(&pending);
	mapped_release(&current);
	if(sr)
	{
		/* as sr_end: the processor ends on its queue */
		ChiakiMtlSrSession *s = sr;
		atomic_store(&s->cancelled, true);
		sr = nil;
		dispatch_async(sr_queue, ^{
#if CHIAKI_MTL_HAS_VT_SR
			[s->processor endSession];
#else
			(void)s;
#endif
		});
	}
	if(texture_cache)
	{
		CVMetalTextureCacheFlush(texture_cache, 0);
		CFRelease(texture_cache);
	}
	pthread_cond_destroy(&cond);
	pthread_mutex_destroy(&mutex);
}

@end

static ChiakiMtlRendererObj *obj_of(ChiakiMtlRenderer *r)
{
	return (__bridge ChiakiMtlRendererObj *)(void *)r;
}

/* ------------------------------------------------------------------------------------------
 * Shaders and pipelines
 * ------------------------------------------------------------------------------------------ */

static NSString *resource_dir(void)
{
	if(g_resource_dir_override)
		return [NSString stringWithUTF8String:g_resource_dir_override];
	NSString *res = [[NSBundle mainBundle] resourcePath];
	return res ? [res stringByAppendingPathComponent:@"metal"] : nil;
}

/* <dir>/chiaki_metal.metallib, else every .metal file in <dir> compiled at run time. */
static id<MTLLibrary> load_library(id<MTLDevice> device, ChiakiLog *log)
{
	NSString *dir = resource_dir();
	if(!dir)
	{
		CHIAKI_LOGE(log, "Metal renderer: no resource folder for the shaders");
		return nil;
	}
	NSError *err = nil;
	NSString *lib_path = [dir stringByAppendingPathComponent:@"chiaki_metal.metallib"];
	if([[NSFileManager defaultManager] fileExistsAtPath:lib_path])
	{
		id<MTLLibrary> lib = [device newLibraryWithURL:[NSURL fileURLWithPath:lib_path] error:&err];
		if(lib)
			return lib;
		CHIAKI_LOGE(log, "Metal renderer: cannot load %s: %s", lib_path.UTF8String,
			err.localizedDescription.UTF8String);
		return nil;
	}

	NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
	NSMutableString *source = [NSMutableString string];
	for(NSString *f in [files sortedArrayUsingSelector:@selector(compare:)])
	{
		if(![f.pathExtension isEqualToString:@"metal"])
			continue;
		NSString *s = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:f]
			encoding:NSUTF8StringEncoding error:nil];
		if(s)
			[source appendFormat:@"%@\n", s];
	}
	if(source.length == 0)
	{
		CHIAKI_LOGE(log, "Metal renderer: no chiaki_metal.metallib and no .metal file in %s", dir.UTF8String);
		return nil;
	}
	id<MTLLibrary> lib = [device newLibraryWithSource:source options:nil error:&err];
	if(!lib)
		CHIAKI_LOGE(log, "Metal renderer: cannot compile the shaders of %s: %s", dir.UTF8String,
			err.localizedDescription.UTF8String);
	return lib;
}

/* The pipeline of fragment function frag that draws to format. Made once, then cached. */
static id<MTLRenderPipelineState> pipeline(ChiakiMtlRendererObj *o, NSString *frag, MTLPixelFormat format)
{
	NSString *key = [NSString stringWithFormat:@"%@/%lu", frag, (unsigned long)format];
	id<MTLRenderPipelineState> ps = o->pipelines[key];
	if(ps)
		return ps;
	MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
	desc.vertexFunction = [o->library newFunctionWithName:@"chiaki_mtl_quad_vertex"];
	desc.fragmentFunction = [o->library newFunctionWithName:frag];
	desc.colorAttachments[0].pixelFormat = format;
	if(!desc.vertexFunction || !desc.fragmentFunction)
	{
		CHIAKI_LOGE(o->log, "Metal renderer: shader function %s missing", frag.UTF8String);
		return nil;
	}
	NSError *err = nil;
	ps = [o->device newRenderPipelineStateWithDescriptor:desc error:&err];
	if(!ps)
	{
		CHIAKI_LOGE(o->log, "Metal renderer: pipeline %s: %s", frag.UTF8String,
			err.localizedDescription.UTF8String);
		return nil;
	}
	o->pipelines[key] = ps;
	return ps;
}

/* ------------------------------------------------------------------------------------------
 * Frame mapping (CVMetalTextureCache, no copy)
 * ------------------------------------------------------------------------------------------ */

static unsigned bit_depth_of(OSType fmt)
{
	switch(fmt)
	{
		case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
		case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
			return 8;
		case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
		case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
			return 10;
		default:
			return 0;
	}
}

/* Maps the planes of frame into out. Takes ownership of frame. content_w x content_h is the
 * picture at the top left of the frame (a padded super resolution output); 0 means the whole
 * frame. */
static bool map_frame(ChiakiMtlRendererObj *o, ChiakiVideoFrame *frame, uint64_t arrival_us,
	uint32_t content_w, uint32_t content_h, ChiakiMtlMapped *out)
{
	memset(out, 0, sizeof(*out));
	CVPixelBufferRef buf = frame->pixel_buffer;
	if(!buf)
	{
		chiaki_video_frame_release(frame);
		return false;
	}
	OSType fmt = CVPixelBufferGetPixelFormatType(buf);
	unsigned depth = bit_depth_of(fmt);
	if(!depth || CVPixelBufferGetPlaneCount(buf) != 2)
	{
		if(!o->unsupported_format_logged)
		{
			o->unsupported_format_logged = true;
			CHIAKI_LOGE(o->log, "Metal renderer: unsupported pixel format 0x%08x", (unsigned)fmt);
		}
		chiaki_video_frame_release(frame);
		return false;
	}

	/* The renderer keeps the frame's reference. */
	out->buffer = buf;
	frame->pixel_buffer = NULL;
	out->color = frame->color;
	chiaki_video_frame_release(frame);

	out->bit_depth = depth;
	out->tex_width = (uint32_t)CVPixelBufferGetWidthOfPlane(buf, 0);
	out->tex_height = (uint32_t)CVPixelBufferGetHeightOfPlane(buf, 0);
	out->width = content_w && content_w <= out->tex_width ? content_w : out->tex_width;
	out->height = content_h && content_h <= out->tex_height ? content_h : out->tex_height;
	out->arrival_us = arrival_us;
	const MTLPixelFormat luma_fmt = depth == 8 ? MTLPixelFormatR8Unorm : MTLPixelFormatR16Unorm;
	const MTLPixelFormat chroma_fmt = depth == 8 ? MTLPixelFormatRG8Unorm : MTLPixelFormatRG16Unorm;
	CVReturn rl = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, o->texture_cache, buf, NULL,
		luma_fmt, out->tex_width, out->tex_height, 0, &out->luma);
	CVReturn rc = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, o->texture_cache, buf, NULL,
		chroma_fmt, CVPixelBufferGetWidthOfPlane(buf, 1), CVPixelBufferGetHeightOfPlane(buf, 1), 1, &out->chroma);
	if(rl != kCVReturnSuccess || rc != kCVReturnSuccess || !out->luma || !out->chroma)
	{
		if(o->map_failure_logged)
		{
			mapped_release(out);
			return false;
		}
		o->map_failure_logged = true;
		CHIAKI_LOGE(o->log, "Metal renderer: cannot map the frame planes (%d, %d); is the buffer IOSurface-backed?",
			(int)rl, (int)rc);
		mapped_release(out);
		return false;
	}
	return true;
}

/* ------------------------------------------------------------------------------------------
 * Super resolution (docs/super-resolution/)
 * ------------------------------------------------------------------------------------------ */

#define CHIAKI_MTL_SR_STATS_US 5000000ULL
#define CHIAKI_MTL_SR_ALIGN 16

/* Logs "Metal renderer: super resolution <text>" if it differs from the last such line:
 * each reason goes to the log once, and again only after another line. */
static void sr_note(ChiakiMtlRendererObj *o, bool warning, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
static void sr_note(ChiakiMtlRendererObj *o, bool warning, const char *fmt, ...)
{
	char text[sizeof(o->sr_note)];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(text, sizeof(text), fmt, ap);
	va_end(ap);
	if(strcmp(text, o->sr_note) == 0)
		return;
	strlcpy(o->sr_note, text, sizeof(o->sr_note));
	if(warning)
		CHIAKI_LOGW(o->log, "Metal renderer: super resolution %s", text);
	else
		CHIAKI_LOGI(o->log, "Metal renderer: super resolution %s", text);
}

/* Ends the current session: the processor ends on sr_queue, after a start that still runs. */
static void sr_end(ChiakiMtlRendererObj *o)
{
	ChiakiMtlSrSession *s = o->sr;
	if(!s)
		return;
	o->sr = nil;
	atomic_store(&s->cancelled, true);
	dispatch_async(o->sr_queue, ^{
#if CHIAKI_MTL_HAS_VT_SR
		[s->processor endSession];
#else
		(void)s;
#endif
	});
}

/* The four-character code of a pixel format and its meaning, for the log */
static const char *pixel_format_text(OSType fmt, char *buf, size_t size)
{
	const char *what;
	switch(fmt)
	{
		case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: what = "8 bit 4:2:0 video range"; break;
		case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: what = "8 bit 4:2:0 full range"; break;
		case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange: what = "10 bit 4:2:0 video range"; break;
		case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange: what = "10 bit 4:2:0 full range"; break;
		default: what = "other"; break;
	}
	char cc[5];
	for(int i = 0; i < 4; i++)
	{
		const char c = (char)((fmt >> (24 - 8 * i)) & 0xff);
		cc[i] = (c >= 0x20 && c < 0x7f) ? c : '?';
	}
	cc[4] = '\0';
	snprintf(buf, size, "%s (%s)", cc, what);
	return buf;
}

#if CHIAKI_MTL_HAS_VT_SR
/* w rounded up to a multiple of CHIAKI_MTL_SR_ALIGN */
static uint32_t sr_align(uint32_t w)
{
	return (w + CHIAKI_MTL_SR_ALIGN - 1) / CHIAKI_MTL_SR_ALIGN * CHIAKI_MTL_SR_ALIGN;
}

/* Copies the bi-planar 8 bit frame src to the top left of the larger dst and fills the rest
 * with the last row and column of src (edge replication). */
static bool sr_pad_copy(CVPixelBufferRef src, CVPixelBufferRef dst)
{
	if(CVPixelBufferGetPlaneCount(src) != 2 || CVPixelBufferGetPlaneCount(dst) != 2)
		return false;
	if(CVPixelBufferLockBaseAddress(src, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess)
		return false;
	if(CVPixelBufferLockBaseAddress(dst, 0) != kCVReturnSuccess)
	{
		CVPixelBufferUnlockBaseAddress(src, kCVPixelBufferLock_ReadOnly);
		return false;
	}
	bool ok = true;
	for(size_t plane = 0; plane < 2 && ok; plane++)
	{
		const size_t bpp = plane == 0 ? 1 : 2; /* Y, or interleaved CbCr */
		const size_t sw = CVPixelBufferGetWidthOfPlane(src, plane), sh = CVPixelBufferGetHeightOfPlane(src, plane);
		const size_t dw = CVPixelBufferGetWidthOfPlane(dst, plane), dh = CVPixelBufferGetHeightOfPlane(dst, plane);
		const uint8_t *sp = CVPixelBufferGetBaseAddressOfPlane(src, plane);
		uint8_t *dp = CVPixelBufferGetBaseAddressOfPlane(dst, plane);
		const size_t ss = CVPixelBufferGetBytesPerRowOfPlane(src, plane);
		const size_t ds = CVPixelBufferGetBytesPerRowOfPlane(dst, plane);
		if(!sp || !dp || !sw || !sh || dw < sw || dh < sh)
		{
			ok = false;
			break;
		}
		for(size_t y = 0; y < dh; y++)
		{
			const uint8_t *row = sp + (y < sh ? y : sh - 1) * ss;
			uint8_t *out = dp + y * ds;
			memcpy(out, row, sw * bpp);
			for(size_t x = sw; x < dw; x++)
				memcpy(out + x * bpp, row + (sw - 1) * bpp, bpp);
		}
	}
	CVPixelBufferUnlockBaseAddress(dst, 0);
	CVPixelBufferUnlockBaseAddress(src, kCVPixelBufferLock_ReadOnly);
	return ok;
}

static bool vt_sr_supported(void)
{
	static dispatch_once_t once;
	static bool supported;
	dispatch_once(&once, ^{
		supported = VTLowLatencySuperResolutionScalerConfiguration.isSupported;
	});
	return supported;
}

/* A new session for in_w x in_h and factor, with its configuration. sr_start starts it. */
static ChiakiMtlSrSession *sr_begin(ChiakiMtlRendererObj *o, uint32_t in_w, uint32_t in_h, float factor, bool padded)
{
	if(!o->sr_queue)
		o->sr_queue = dispatch_queue_create("chiaki-metal-super-resolution", DISPATCH_QUEUE_SERIAL);
	ChiakiMtlSrSession *s = [ChiakiMtlSrSession new];
	s->in_w = in_w;
	s->in_h = in_h;
	s->factor = factor;
	s->padded = padded;
	atomic_init(&s->state, CHIAKI_MTL_SR_STARTING);
	atomic_init(&s->cancelled, false);
	s->config = [[VTLowLatencySuperResolutionScalerConfiguration alloc] initWithFrameWidth:in_w
		frameHeight:in_h scaleFactor:factor];
	if(!s->config)
	{
		s->error = @"no configuration";
		atomic_store(&s->state, CHIAKI_MTL_SR_FAILED);
	}
	return s;
}

/* Starts the processor of s on sr_queue (once): the ML model can take more than a frame time. */
static void sr_start(ChiakiMtlRendererObj *o, ChiakiMtlSrSession *s)
{
	if(s->started)
		return;
	s->started = true;
	dispatch_async(o->sr_queue, ^{
		if(atomic_load(&s->cancelled))
			return;
		const uint64_t t0 = chiaki_mtl_now_us();
		/* The destination buffers: the scaler's attributes, IOSurface and Metal */
		NSMutableDictionary *attrs = [s->config.destinationPixelBufferAttributes mutableCopy];
		if(!attrs)
			attrs = [NSMutableDictionary dictionary];
		if(!attrs[(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey])
			attrs[(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey] = @{};
		attrs[(__bridge NSString *)kCVPixelBufferMetalCompatibilityKey] = @YES;
		const uint32_t ow = [attrs[(__bridge NSString *)kCVPixelBufferWidthKey] unsignedIntValue];
		const uint32_t oh = [attrs[(__bridge NSString *)kCVPixelBufferHeightKey] unsignedIntValue];
		s->out_w = ow ? ow : (uint32_t)lround(s->in_w * (double)s->factor);
		s->out_h = oh ? oh : (uint32_t)lround(s->in_h * (double)s->factor);
		attrs[(__bridge NSString *)kCVPixelBufferWidthKey] = @(s->out_w);
		attrs[(__bridge NSString *)kCVPixelBufferHeightKey] = @(s->out_h);
		CVPixelBufferPoolRef pool = NULL;
		const CVReturn pr = CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, (__bridge CFDictionaryRef)attrs, &pool);
		if(pr != kCVReturnSuccess || !pool)
		{
			s->error = [NSString stringWithFormat:@"no pixel buffer pool for %ux%u (%d)", s->out_w, s->out_h, (int)pr];
			atomic_store(&s->state, CHIAKI_MTL_SR_FAILED);
			return;
		}
		s->pool = pool;
		if(s->padded)
		{
			/* The padded source buffers: the scaler's source attributes, IOSurface and Metal */
			NSMutableDictionary *src_attrs = [s->config.sourcePixelBufferAttributes mutableCopy];
			if(!src_attrs)
				src_attrs = [NSMutableDictionary dictionary];
			if(!src_attrs[(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey])
				src_attrs[(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey] = @{};
			src_attrs[(__bridge NSString *)kCVPixelBufferMetalCompatibilityKey] = @YES;
			src_attrs[(__bridge NSString *)kCVPixelBufferWidthKey] = @(s->in_w);
			src_attrs[(__bridge NSString *)kCVPixelBufferHeightKey] = @(s->in_h);
			src_attrs[(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey] = @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
			CVPixelBufferPoolRef src_pool = NULL;
			const CVReturn sr = CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, (__bridge CFDictionaryRef)src_attrs,
				&src_pool);
			if(sr != kCVReturnSuccess || !src_pool)
			{
				s->error = [NSString stringWithFormat:@"no padded source pool for %ux%u (%d)", s->in_w, s->in_h, (int)sr];
				atomic_store(&s->state, CHIAKI_MTL_SR_FAILED);
				return;
			}
			s->src_pool = src_pool;
		}
		VTFrameProcessor *processor = [VTFrameProcessor new];
		NSError *err = nil;
		if(![processor startSessionWithConfiguration:s->config error:&err])
		{
			s->error = [NSString stringWithFormat:@"the session did not start: %@ (%ld)",
				err.localizedDescription ?: @"unknown error", (long)err.code];
			atomic_store(&s->state, CHIAKI_MTL_SR_FAILED);
			return;
		}
		s->processor = processor;
		s->start_ms = (double)(chiaki_mtl_now_us() - t0) / 1000.0;
		atomic_store(&s->state, CHIAKI_MTL_SR_READY);
	});
}
#endif

/* Adds the time of one processed frame; logs the mean every CHIAKI_MTL_SR_STATS_US. */
static void sr_stats_add(ChiakiMtlRendererObj *o, double ms)
{
	const uint64_t now = chiaki_mtl_now_us();
	if(!o->sr_window_us)
		o->sr_window_us = now;
	o->sr_sum_ms += ms;
	if(ms > o->sr_max_ms)
		o->sr_max_ms = ms;
	o->sr_count++;
	if(now - o->sr_window_us < CHIAKI_MTL_SR_STATS_US)
		return;
	CHIAKI_LOGI(o->log, "Metal renderer: stats sr %.1f ms (mean of %u frames, max %.1f ms)",
		o->sr_sum_ms / o->sr_count, o->sr_count, o->sr_max_ms);
	o->sr_window_us = now;
	o->sr_sum_ms = o->sr_max_ms = 0.0;
	o->sr_count = 0;
}

/* The super resolution stage: replaces the pixel buffer of frame with a larger one for a view
 * of view_w x view_h (render thread, or the offscreen test's thread). On any fallback the
 * frame stays as it is. A source whose width or height is not a multiple of 16 is copied into
 * a padded buffer first; *content_w x *content_h then gets the picture part of the output
 * (else 0: the whole output). */
static void super_resolve(ChiakiMtlRendererObj *o, ChiakiVideoFrame *frame, uint32_t view_w, uint32_t view_h,
	uint32_t *content_w, uint32_t *content_h)
{
	*content_w = *content_h = 0;
	o->sr_last_applied = false;
	o->sr_last_ms = 0.0;
	o->sr_last_pad_ms = 0.0;
	if(o->params.upscaler != CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION)
	{
		if(o->sr)
			sr_end(o);
		o->sr_note[0] = '\0';
		return;
	}
	CVPixelBufferRef in = frame->pixel_buffer;
	if(!in || !view_w || !view_h || o->sr_disabled)
		return;
#if !CHIAKI_MTL_HAS_VT_SR
	(void)view_w;
	(void)view_h;
	sr_note(o, true, "off: not in this SDK; using MetalFX");
#else
	if(!vt_sr_supported())
	{
		sr_note(o, true, "off: not supported on this device; using MetalFX");
		return;
	}
	const uint32_t in_w = (uint32_t)CVPixelBufferGetWidth(in);
	const uint32_t in_h = (uint32_t)CVPixelBufferGetHeight(in);
	const OSType fmt = CVPixelBufferGetPixelFormatType(in);
	char fmt_text[64];
	pixel_format_text(fmt, fmt_text, sizeof(fmt_text));

	/* Measured on macOS 27 (docs/super-resolution/README.md): every frame of a source whose
	 * width or height is not a multiple of 16 (960x540, 640x360) fails with -19730, although
	 * the size is in the supported range. Such a source goes through a padded copy. */
	const uint32_t pad_w = sr_align(in_w), pad_h = sr_align(in_h);
	const bool padded = pad_w != in_w || pad_h != in_h;
	NSArray<NSNumber *> *supported = [VTLowLatencySuperResolutionScalerConfiguration
		supportedScaleFactorsForFrameWidth:pad_w frameHeight:pad_h];
	if(!supported.count)
	{
		sr_end(o);
		/* The limits of the smallest factor: the largest source that any factor takes */
		float smallest = 0.0f;
		for(NSNumber *f in VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors)
			if(smallest == 0.0f || f.floatValue < smallest)
				smallest = f.floatValue;
		const CMVideoDimensions mn = VTLowLatencySuperResolutionScalerConfiguration.minimumDimensions;
		sr_note(o, true, "off: source %ux%u is outside the supported sizes (at least %dx%d; at most %ld pixels "
			"per side and %ld pixels at factor %.2g); using MetalFX", in_w, in_h, mn.width, mn.height,
			(long)[VTLowLatencySuperResolutionScalerConfiguration maximumDimensionForSpatialScaleFactor:smallest],
			(long)[VTLowLatencySuperResolutionScalerConfiguration maximumPixelCountForSpatialScaleFactor:smallest],
			(double)smallest);
		return;
	}
	float factors[16];
	size_t n = 0;
	for(NSNumber *f in supported)
		if(n < sizeof(factors) / sizeof(factors[0]))
			factors[n++] = f.floatValue;
	ChiakiMtlRect dest;
	chiaki_mtl_dest_rect(o->mode, o->params.zoom_factor, in_w, in_h, view_w, view_h, &dest);
	const float factor = chiaki_mtl_sr_pick_factor(factors, n, in_w, in_h, dest.w, dest.h);
	if(factor == 0.0f)
	{
		sr_end(o);
		if(dest.w > in_w + 1.0 || dest.h > in_h + 1.0)
			sr_note(o, false, "off: no whole-number factor for %ux%u (1.5x is softer than MetalFX); using MetalFX",
				in_w, in_h);
		else
			sr_note(o, false, "off: the view (%.0fx%.0f) is not larger than the source %ux%u",
				dest.w, dest.h, in_w, in_h);
		return;
	}
	if(!o->sr || o->sr->in_w != pad_w || o->sr->in_h != pad_h || o->sr->factor != factor || o->sr->padded != padded)
	{
		sr_end(o);
		o->sr = sr_begin(o, pad_w, pad_h, factor, padded);
	}
	ChiakiMtlSrSession *s = o->sr;

	bool format_ok = false;
	for(NSNumber *f in s->config.frameSupportedPixelFormats)
		if(f.unsignedIntValue == fmt)
			format_ok = true;
	if(!format_ok)
	{
		NSMutableString *list = [NSMutableString string];
		for(NSNumber *f in s->config.frameSupportedPixelFormats)
		{
			char t[64];
			[list appendFormat:@"%s%s", list.length ? ", " : "", pixel_format_text(f.unsignedIntValue, t, sizeof(t))];
		}
		sr_note(o, true, "off: pixel format %s is not supported (supported: %s); using MetalFX", fmt_text,
			list.UTF8String);
		return;
	}
	sr_start(o, s);

	switch((ChiakiMtlSrState)atomic_load(&s->state))
	{
		case CHIAKI_MTL_SR_STARTING:
			return; /* MetalFX until the session is ready */
		case CHIAKI_MTL_SR_FAILED:
			sr_note(o, true, "off: %s; using MetalFX", s->error.UTF8String);
			return;
		case CHIAKI_MTL_SR_READY:
			break;
	}

	const uint64_t t0 = chiaki_mtl_now_us();
	/* A padded source: copy the frame into a padded buffer with edge replication */
	CVPixelBufferRef src_buf = in;
	CVPixelBufferRef padded_buf = NULL;
	bool pad_ok = true;
	if(s->padded)
	{
		pad_ok = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, s->src_pool, &padded_buf) == kCVReturnSuccess
			&& padded_buf && sr_pad_copy(in, padded_buf);
		src_buf = padded_buf;
	}
	const uint64_t t_pad = chiaki_mtl_now_us();
	CVPixelBufferRef out = NULL;
	const CVReturn pr = pad_ok ? CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, s->pool, &out) : kCVReturnError;
	VTFrameProcessorFrame *src = nil, *dst = nil;
	if(pr == kCVReturnSuccess && out)
	{
		const CMTime pts = CMTimeMake(o->sr_pts++, 60);
		src = [[VTFrameProcessorFrame alloc] initWithBuffer:src_buf presentationTimeStamp:pts];
		dst = [[VTFrameProcessorFrame alloc] initWithBuffer:out presentationTimeStamp:pts];
	}
	NSError *err = nil;
	const bool ok = src && dst && [s->processor processWithParameters:
		[[VTLowLatencySuperResolutionScalerParameters alloc] initWithSourceFrame:src destinationFrame:dst] error:&err];
	const uint64_t t1 = chiaki_mtl_now_us();
	const double ms = (double)(t1 - t0) / 1000.0;
	src = nil; /* drops its reference to padded_buf */
	if(padded_buf)
		CVPixelBufferRelease(padded_buf);
	if(!ok)
	{
		if(out)
			CVPixelBufferRelease(out);
		o->sr_disabled = true;
		sr_end(o);
		if(!pad_ok)
			sr_note(o, true, "off for this stream: the padded copy of %ux%u failed; using MetalFX", in_w, in_h);
		else if(!dst)
			sr_note(o, true, "off for this stream: no destination buffer (%d); using MetalFX", (int)pr);
		else
			sr_note(o, true, "off for this stream: a frame failed: %s (%ld); using MetalFX",
				(err.localizedDescription ?: @"unknown error").UTF8String, (long)err.code);
		return;
	}
	CVBufferPropagateAttachments(in, out);
	CVPixelBufferRelease(in);
	frame->pixel_buffer = out;
	uint32_t cw = s->out_w, ch = s->out_h;
	if(s->padded)
	{
		/* The picture part of the output: the source size times the factor, even (4:2:0) */
		cw = (uint32_t)floor(in_w * (double)factor) & ~1u;
		ch = (uint32_t)floor(in_h * (double)factor) & ~1u;
		if(cw > s->out_w)
			cw = s->out_w;
		if(ch > s->out_h)
			ch = s->out_h;
		*content_w = cw;
		*content_h = ch;
	}
	o->sr_last_applied = true;
	o->sr_last_ms = ms;
	o->sr_last_pad_ms = (double)(t_pad - t0) / 1000.0;
	if(s->padded)
		sr_note(o, false, "%ux%u to %ux%u factor %.2g, %s, padded to %ux%u and cropped from %ux%u "
			"(session start %.0f ms)", in_w, in_h, cw, ch, (double)factor, fmt_text, s->in_w, s->in_h, s->out_w,
			s->out_h, s->start_ms);
	else
		sr_note(o, false, "%ux%u to %ux%u factor %.2g, %s (session start %.0f ms)", in_w, in_h, s->out_w, s->out_h,
			(double)factor, fmt_text, s->start_ms);
	sr_stats_add(o, ms);
#endif
}

/* ------------------------------------------------------------------------------------------
 * Encoding
 * ------------------------------------------------------------------------------------------ */

/* Retains the mapped frame's objects until cb completes. */
static void keep_until_completed(id<MTLCommandBuffer> cb, const ChiakiMtlMapped *m)
{
	CVPixelBufferRef buf = CVPixelBufferRetain(m->buffer);
	CFTypeRef luma = CFRetain(m->luma);
	CFTypeRef chroma = CFRetain(m->chroma);
	[cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
		(void)done;
		CFRelease(luma);
		CFRelease(chroma);
		CVPixelBufferRelease(buf);
	}];
}

/* A render pass that clears target to black. */
static id<MTLRenderCommandEncoder> begin_pass(id<MTLCommandBuffer> cb, id<MTLTexture> target)
{
	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = target;
	pass.colorAttachments[0].loadAction = MTLLoadActionClear;
	pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;
	return [cb renderCommandEncoderWithDescriptor:pass];
}

/* A private RGBA16Float texture of w x h with at least usage, kept in *slot while it fits. */
static id<MTLTexture> work_texture(ChiakiMtlRendererObj *o, id<MTLTexture> __strong *slot, uint32_t w, uint32_t h,
	MTLTextureUsage usage)
{
	id<MTLTexture> t = *slot;
	if(t && t.width == w && t.height == h && (t.usage & usage) == usage)
		return t;
	MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
		width:w height:h mipmapped:NO];
	td.usage = usage;
	td.storageMode = MTLStorageModePrivate;
	t = [o->device newTextureWithDescriptor:td];
	*slot = t;
	return t;
}

#if CHIAKI_MTL_HAS_METALFX
/* The MetalFX spatial scaler for iw x ih to ow x oh, made again when a size changes. nil if
 * MetalFX cannot do it (the caller then uses Lanczos). */
static id<MTLFXSpatialScaler> metalfx_scaler(ChiakiMtlRendererObj *o, uint32_t iw, uint32_t ih, uint32_t ow, uint32_t oh)
{
	if(o->metalfx_unsupported)
		return nil;
	id<MTLFXSpatialScaler> fx = o->metalfx;
	if(fx && fx.inputWidth == iw && fx.inputHeight == ih && fx.outputWidth == ow && fx.outputHeight == oh)
		return fx;
	o->metalfx = nil;
	if(![MTLFXSpatialScalerDescriptor supportsDevice:o->device])
	{
		o->metalfx_unsupported = true;
		CHIAKI_LOGW(o->log, "Metal renderer: MetalFX is not supported on this device; using Lanczos");
		return nil;
	}
	MTLFXSpatialScalerDescriptor *desc = [MTLFXSpatialScalerDescriptor new];
	desc.colorTextureFormat = MTLPixelFormatRGBA16Float;
	desc.outputTextureFormat = MTLPixelFormatRGBA16Float;
	desc.inputWidth = iw;
	desc.inputHeight = ih;
	desc.outputWidth = ow;
	desc.outputHeight = oh;
	/* SDR (gamma) and PQ code values are both perceptual values in [0, 1] */
	desc.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
	fx = [desc newSpatialScalerWithDevice:o->device];
	if(!fx)
	{
		if(!o->metalfx_failure_logged)
		{
			o->metalfx_failure_logged = true;
			CHIAKI_LOGW(o->log, "Metal renderer: no MetalFX scaler for %ux%u to %ux%u; using Lanczos",
				iw, ih, ow, oh);
		}
		return nil;
	}
	o->metalfx = fx;
	return fx;
}
#else
/* No MetalFX in this SDK (the iOS Simulator): the caller uses Lanczos. Logged once. */
static void metalfx_missing(ChiakiMtlRendererObj *o)
{
	if(o->metalfx_unsupported)
		return;
	o->metalfx_unsupported = true;
	CHIAKI_LOGW(o->log, "Metal renderer: MetalFX is not in this SDK; using Lanczos");
}
#endif

static void draw_quad(id<MTLRenderCommandEncoder> enc, id<MTLRenderPipelineState> ps, const ChiakiMtlQuad *quad)
{
	[enc setRenderPipelineState:ps];
	[enc setVertexBytes:quad length:sizeof(*quad) atIndex:0];
	[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
}

/* Draws the visible part of the current frame into target (the view), with the render mode
 * and the scaler (DEC-407). The rest of target is black.
 * - direct: one pass, YUV to R'G'B' with bilinear sampling straight into target;
 * - direct with deband, when the size changes: pass A converts and debands the visible source
 *   part 1:1 into a work texture, and the last pass draws it into target with bilinear
 *   sampling (deband works on source pixels, before the scaling);
 * - MetalFX or Lanczos: pass A converts the visible source part 1:1 into a work texture, the
 *   scaler writes a second work texture of the visible view size, and a last pass copies it
 *   into target. The drawable is framebufferOnly, so the scalers cannot write it. */
static bool encode_frame(ChiakiMtlRendererObj *o, id<MTLCommandBuffer> cb, id<MTLTexture> target)
{
	const ChiakiMtlMapped *m = &o->current;
	if(!m->buffer)
		return false;
	ChiakiMtlYuvConvert conv;
	if(!chiaki_mtl_yuv_convert_init(&conv, &m->color, m->bit_depth, m->tex_width))
		return false;
	chiaki_mtl_post_init(&conv, &o->params, &m->color, m->bit_depth, o->frame_seed++);

	const uint32_t tw = (uint32_t)target.width, th = (uint32_t)target.height;
	ChiakiMtlRect dest;
	chiaki_mtl_dest_rect(o->mode, o->params.zoom_factor, m->width, m->height, tw, th, &dest);
	ChiakiMtlVisible vis;
	const bool visible = chiaki_mtl_visible_part(&dest, m->width, m->height, tw, th, &vis);

	ChiakiMtlScalePath path = visible
		? chiaki_mtl_scale_path(&o->params, vis.src.w, vis.src.h, vis.dst_w, vis.dst_h)
		: CHIAKI_MTL_SCALE_DIRECT;

	/* Bilinear scaling of a debanded frame: deband in pass A, at source pixels */
	const bool deband_prepass = visible && path == CHIAKI_MTL_SCALE_DIRECT && chiaki_mtl_deband_active(&o->params)
		&& (fabs(vis.src.w - (double)vis.dst_w) >= 0.5 || fabs(vis.src.h - (double)vis.dst_h) >= 0.5);

	id<MTLTexture> scaled = nil;
	bool scaled_linear = false;
	if(deband_prepass)
	{
		const uint32_t iw = (uint32_t)fmax(1.0, round(vis.src.w));
		const uint32_t ih = (uint32_t)fmax(1.0, round(vis.src.h));
		scaled = work_texture(o, &o->converted_tex, iw, ih, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
		id<MTLRenderPipelineState> yuv_ps = pipeline(o, @"chiaki_mtl_yuv_fragment", MTLPixelFormatRGBA16Float);
		if(!scaled || !yuv_ps)
			return false;
		id<MTLRenderCommandEncoder> enc = begin_pass(cb, scaled);
		ChiakiMtlQuad quad;
		chiaki_mtl_quad_init(&quad, 0, 0, iw, ih, iw, ih, &vis.src, m->tex_width, m->tex_height);
		[enc setFragmentTexture:CVMetalTextureGetTexture(m->luma) atIndex:0];
		[enc setFragmentTexture:CVMetalTextureGetTexture(m->chroma) atIndex:1];
		[enc setFragmentBytes:&conv length:sizeof(conv) atIndex:0];
		draw_quad(enc, yuv_ps, &quad);
		[enc endEncoding];
		scaled_linear = true;
	}
	else if(path != CHIAKI_MTL_SCALE_DIRECT)
	{
		const uint32_t iw = (uint32_t)fmax(1.0, round(vis.src.w));
		const uint32_t ih = (uint32_t)fmax(1.0, round(vis.src.h));
		MTLTextureUsage in_usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		MTLTextureUsage out_usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
#if CHIAKI_MTL_HAS_METALFX
		id<MTLFXSpatialScaler> fx = nil;
		if(path == CHIAKI_MTL_SCALE_METALFX)
		{
			fx = metalfx_scaler(o, iw, ih, vis.dst_w, vis.dst_h);
			if(!fx)
				path = CHIAKI_MTL_SCALE_LANCZOS;
		}
		if(fx)
		{
			in_usage |= fx.colorTextureUsage;
			out_usage |= fx.outputTextureUsage;
		}
#else
		if(path == CHIAKI_MTL_SCALE_METALFX)
		{
			metalfx_missing(o);
			path = CHIAKI_MTL_SCALE_LANCZOS;
		}
#endif
		id<MTLTexture> converted = work_texture(o, &o->converted_tex, iw, ih, in_usage);
		scaled = work_texture(o, &o->scaled_tex, vis.dst_w, vis.dst_h, out_usage);
		id<MTLRenderPipelineState> yuv_ps = pipeline(o, @"chiaki_mtl_yuv_fragment", MTLPixelFormatRGBA16Float);
		if(!converted || !scaled || !yuv_ps)
			return false;

		/* Pass A: the visible source part, 1:1 */
		id<MTLRenderCommandEncoder> enc = begin_pass(cb, converted);
		ChiakiMtlQuad quad;
		chiaki_mtl_quad_init(&quad, 0, 0, iw, ih, iw, ih, &vis.src, m->tex_width, m->tex_height);
		[enc setFragmentTexture:CVMetalTextureGetTexture(m->luma) atIndex:0];
		[enc setFragmentTexture:CVMetalTextureGetTexture(m->chroma) atIndex:1];
		[enc setFragmentBytes:&conv length:sizeof(conv) atIndex:0];
		draw_quad(enc, yuv_ps, &quad);
		[enc endEncoding];

		/* Pass B: scale */
#if CHIAKI_MTL_HAS_METALFX
		if(fx)
		{
			fx.colorTexture = converted;
			fx.outputTexture = scaled;
			fx.inputContentWidth = iw;
			fx.inputContentHeight = ih;
			[fx encodeToCommandBuffer:cb];
		}
		else
#endif
		{
			if(!o->lanczos)
				o->lanczos = [[MPSImageLanczosScale alloc] initWithDevice:o->device];
			[o->lanczos encodeToCommandBuffer:cb sourceTexture:converted destinationTexture:scaled];
		}
	}
	o->last_scale_path = path;

	/* Last pass: into target */
	id<MTLRenderPipelineState> ps = pipeline(o,
		scaled_linear ? @"chiaki_mtl_copy_linear_fragment"
		: scaled ? @"chiaki_mtl_copy_fragment" : @"chiaki_mtl_yuv_fragment", target.pixelFormat);
	if(!ps)
		return false;
	id<MTLRenderCommandEncoder> enc = begin_pass(cb, target);
	if(visible)
	{
		ChiakiMtlQuad quad;
		if(scaled)
		{
			const uint32_t sw = (uint32_t)scaled.width, sh = (uint32_t)scaled.height;
			const ChiakiMtlRect all = { 0.0, 0.0, sw, sh };
			chiaki_mtl_quad_init(&quad, vis.dst_x, vis.dst_y, vis.dst_w, vis.dst_h, tw, th, &all, sw, sh);
			[enc setFragmentTexture:scaled atIndex:0];
		}
		else
		{
			chiaki_mtl_quad_init(&quad, vis.dst_x, vis.dst_y, vis.dst_w, vis.dst_h, tw, th,
				&vis.src, m->tex_width, m->tex_height);
			[enc setFragmentTexture:CVMetalTextureGetTexture(m->luma) atIndex:0];
			[enc setFragmentTexture:CVMetalTextureGetTexture(m->chroma) atIndex:1];
			[enc setFragmentBytes:&conv length:sizeof(conv) atIndex:0];
		}
		draw_quad(enc, ps, &quad);
	}
	[enc endEncoding];
	keep_until_completed(cb, m);
	return true;
}

/* ------------------------------------------------------------------------------------------
 * Render thread
 * ------------------------------------------------------------------------------------------ */

/* Moves the requests into the render state. Mutex held. Sets *frame (and returns true) if a
 * frame was pending. */
static bool take_requests_locked(ChiakiMtlRendererObj *o, ChiakiVideoFrame *frame, uint64_t *arrival_us,
	bool *resized, bool *changed)
{
	*resized = *changed = false;
	if(o->resize_pending)
	{
		o->resize_pending = false;
		*resized = o->view_w != o->width_next || o->view_h != o->height_next;
		o->view_w = o->width_next;
		o->view_h = o->height_next;
		*changed = true;
	}
	if(o->params_pending)
	{
		o->params_pending = false;
		o->params = o->params_next;
		*changed = true;
	}
	if(o->mode_pending)
	{
		o->mode_pending = false;
		o->mode = o->mode_next;
		*changed = true;
	}
	if(!o->frame_pending)
		return false;
	*frame = o->pending;
	*arrival_us = o->pending_arrival_us;
	memset(&o->pending, 0, sizeof(o->pending));
	o->frame_pending = false;
	return true;
}

/* Layer property changes from the render thread go into an explicit transaction. */
static void layer_begin(void)
{
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
}

static void layer_end(void)
{
	[CATransaction commit];
}

/* Sets up the layer for the current frame (DEC-406): pixel format, colour space, EDR and the
 * HDR10 metadata. Only when they change. */
static void configure_layer(ChiakiMtlRendererObj *o)
{
	const ChiakiVideoColor *c = &o->current.color;
	const ChiakiMtlOutputKind kind = chiaki_mtl_output_kind(c);
	const bool has_meta = kind == CHIAKI_MTL_OUTPUT_PQ && c->has_hdr_metadata;
	if(o->output_valid && o->output_kind == kind && o->output_has_hdr_metadata == has_meta
		&& (!has_meta || memcmp(&o->output_hdr_metadata, &c->hdr_metadata, sizeof(c->hdr_metadata)) == 0))
		return;
	o->output_valid = true;
	o->output_kind = kind;
	o->output_has_hdr_metadata = has_meta;
	if(has_meta)
		o->output_hdr_metadata = c->hdr_metadata;

	CAEDRMetadata *edr = nil;
	if(kind == CHIAKI_MTL_OUTPUT_PQ)
	{
		NSData *display = nil, *content = nil;
		if(has_meta)
		{
			uint8_t mdcv[24], clli[4];
			chiaki_mtl_hdr10_sei(&c->hdr_metadata, mdcv, clli);
			display = [NSData dataWithBytes:mdcv length:sizeof(mdcv)];
			if(c->hdr_metadata.max_cll || c->hdr_metadata.max_fall)
				content = [NSData dataWithBytes:clli length:sizeof(clli)];
		}
		/* CoreGraphics linearizes the PQ colour space with 1.0 = 203 cd/m^2 (BT.2408 reference
		 * white; chiaki-metal-render-test measures PQ 100 cd/m^2 as 0.4926 = 100/203). The
		 * scale states the same convention. */
		edr = [CAEDRMetadata HDR10MetadataWithDisplayInfo:display contentInfo:content
			opticalOutputScale:CHIAKI_MTL_PQ_OPTICAL_OUTPUT_SCALE];
	}
	else if(kind == CHIAKI_MTL_OUTPUT_HLG)
		edr = [CAEDRMetadata HLGMetadata];

	CGColorSpaceRef cs = output_colorspace(kind);
	if(!cs)
		CHIAKI_LOGW(o->log, "Metal renderer: no colour space for output kind %d", (int)kind);
	if(o->layer)
	{
		layer_begin();
		o->layer.pixelFormat = output_pixel_format(kind);
		o->layer.colorspace = cs;
		o->layer.wantsExtendedDynamicRangeContent = chiaki_mtl_output_is_hdr(kind);
		o->layer.EDRMetadata = edr;
		layer_end();
	}
	if(cs)
		CFRelease(cs);
	/* macOS: the headroom is unknown (0) and the line is as before. iOS: it adds the headroom. */
	char text[192];
	CHIAKI_LOGI(o->log, "Metal renderer: output %s", chiaki_mtl_output_describe(kind, has_meta,
		o->edr_headroom_current, o->edr_headroom_potential, text, sizeof(text)));
}

/* Applies a new frame for a view of view_w x view_h: the super resolution, then maps it into
 * current. A frame that cannot be mapped, and a current frame that was never drawn, count as
 * dropped. */
static void use_frame(ChiakiMtlRendererObj *o, ChiakiVideoFrame *frame, uint64_t arrival_us,
	uint32_t view_w, uint32_t view_h)
{
	uint32_t content_w, content_h;
	super_resolve(o, frame, view_w, view_h, &content_w, &content_h);
	ChiakiMtlMapped m;
	if(!map_frame(o, frame, arrival_us, content_w, content_h, &m))
	{
		chiaki_mtl_stats_add_dropped(&o->stats->stats, chiaki_mtl_now_us(), 1);
		return;
	}
	if(o->current.arrival_us)
		chiaki_mtl_stats_add_dropped(&o->stats->stats, chiaki_mtl_now_us(), 1);
	mapped_release(&o->current);
	o->current = m;
}

/* Draws the current frame into the next drawable and presents it. The presented handler
 * records the stats. Without a drawable the frame stays undrawn (dropped when replaced). */
static void draw_to_layer(ChiakiMtlRendererObj *o)
{
	id<CAMetalDrawable> drawable = [o->layer nextDrawable];
	if(!drawable)
		return;
	id<MTLCommandBuffer> cb = [o->queue commandBuffer];
	if(!encode_frame(o, cb, drawable.texture))
		return;
	ChiakiMtlStatsBox *box = o->stats;
	const uint64_t arrival_us = o->current.arrival_us;
	o->current.arrival_us = 0;
	const uint64_t submit_us = chiaki_mtl_now_us();
#if TARGET_OS_SIMULATOR
	/* The Simulator SDK has no presented handler: "on screen" is the command buffer's end */
	[cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
		(void)done;
		chiaki_mtl_stats_add_present(&box->stats, submit_us, chiaki_mtl_now_us(), arrival_us);
	}];
#else
	[drawable addPresentedHandler:^(id<MTLDrawable> d) {
		const CFTimeInterval t = d.presentedTime;
		if(t > 0.0)
			chiaki_mtl_stats_add_present(&box->stats, submit_us, (uint64_t)(t * 1000000.0), arrival_us);
		else if(arrival_us)
			chiaki_mtl_stats_add_dropped(&box->stats, chiaki_mtl_now_us(), 1);
	}];
#endif
	[cb presentDrawable:drawable];
	[cb commit];
}

static void *render_thread(void *arg)
{
	ChiakiMtlRendererObj *o = (__bridge ChiakiMtlRendererObj *)arg;
	pthread_setname_np("chiaki-metal-render");
	for(;;)
	{
		@autoreleasepool
		{
			ChiakiVideoFrame frame;
			uint64_t arrival_us = 0;
			bool resized, changed;
			pthread_mutex_lock(&o->mutex);
			while(!o->stop && !o->frame_pending && !o->resize_pending && !o->params_pending && !o->mode_pending)
				pthread_cond_wait(&o->cond, &o->mutex);
			if(o->stop)
			{
				pthread_mutex_unlock(&o->mutex);
				break;
			}
			const bool has_frame = take_requests_locked(o, &frame, &arrival_us, &resized, &changed);
			pthread_mutex_unlock(&o->mutex);

			if(resized || o->display_sync != o->params.vsync_enabled)
			{
				layer_begin();
				if(resized && o->view_w && o->view_h)
					o->layer.drawableSize = CGSizeMake(o->view_w, o->view_h);
				o->display_sync = o->params.vsync_enabled;
#if TARGET_OS_OSX
				o->layer.displaySyncEnabled = o->display_sync;
#endif
				layer_end();
			}
			if(has_frame)
				use_frame(o, &frame, arrival_us, o->view_w, o->view_h);
			if(o->current.buffer)
				configure_layer(o);
			if((has_frame || changed) && o->current.buffer && o->view_w && o->view_h)
				draw_to_layer(o);
			CVMetalTextureCacheFlush(o->texture_cache, 0);
		}
	}
	return NULL;
}

/* ------------------------------------------------------------------------------------------
 * Create and destroy
 * ------------------------------------------------------------------------------------------ */

/* The EDR headroom of the screen that shows layer: *current now, *potential at most. 0 if
 * unknown. Main thread only (UIKit).
 * - iOS: UIScreen currentEDRHeadroom and potentialEDRHeadroom of the window of the view that
 *   owns the layer (its delegate). A layer outside a window (the tests) gives 0.
 * - macOS: not queried (0). macOS shows EDR content without the renderer knowing the screen. */
static void display_headroom(CAMetalLayer *layer, float *current, float *potential)
{
	*current = 0.0f;
	*potential = 0.0f;
#if TARGET_OS_IOS
	if(![NSThread isMainThread])
		return;
	id<CALayerDelegate> delegate = layer.delegate;
	if(![(id)delegate isKindOfClass:[UIView class]])
		return;
	UIScreen *screen = ((UIView *)delegate).window.windowScene.screen;
	if(!screen)
		return;
	*current = (float)screen.currentEDRHeadroom;
	*potential = (float)screen.potentialEDRHeadroom;
#else
	(void)layer;
#endif
}

static ChiakiMtlRendererObj *obj_create(id<MTLDevice> device, const ChiakiMtlRenderParams *p, ChiakiLog *log)
{
	if(!device)
	{
		CHIAKI_LOGE(log, "Metal renderer: no Metal device");
		return nil;
	}
	ChiakiMtlRendererObj *o = [ChiakiMtlRendererObj new];
	pthread_mutex_init(&o->mutex, NULL);
	pthread_cond_init(&o->cond, NULL);
	o->log = log;
	o->stats = [ChiakiMtlStatsBox new];
	o->device = device;
	o->queue = [device newCommandQueue];
	o->library = load_library(device, log);
	o->pipelines = [NSMutableDictionary dictionary];
	if(p)
		o->params = *p;
	else
		o->params.zoom_factor = -1.0f;
	o->mode = CHIAKI_RENDER_MODE_NORMAL;
	if(!o->queue || !o->library)
		return nil;
	if(CVMetalTextureCacheCreate(kCFAllocatorDefault, NULL, device, NULL, &o->texture_cache) != kCVReturnSuccess)
	{
		CHIAKI_LOGE(log, "Metal renderer: CVMetalTextureCacheCreate failed");
		return nil;
	}
	return o;
}

ChiakiMtlRenderer *chiaki_mtl_renderer_create(void *ca_metal_layer, const ChiakiMtlRenderParams *p, ChiakiLog *log)
{
	if(!ca_metal_layer)
	{
		if(log)
			CHIAKI_LOGE(log, "Metal renderer: no CAMetalLayer");
		return NULL;
	}
	@autoreleasepool
	{
		CAMetalLayer *layer = (__bridge CAMetalLayer *)ca_metal_layer;
		if(![layer isKindOfClass:[CAMetalLayer class]])
		{
			CHIAKI_LOGE(log, "Metal renderer: the layer is not a CAMetalLayer");
			return NULL;
		}
		id<MTLDevice> device = layer.device ? layer.device : MTLCreateSystemDefaultDevice();
		ChiakiMtlRendererObj *o = obj_create(device, p, log);
		if(!o)
			return NULL;
		o->layer = layer;
		o->display_sync = o->params.vsync_enabled;
		display_headroom(layer, &o->edr_headroom_current, &o->edr_headroom_potential);

		layer_begin();
		layer.device = device;
		layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
#if TARGET_OS_OSX
		layer.displaySyncEnabled = o->display_sync;
#endif
		layer_end();

		if(pthread_create(&o->thread, NULL, render_thread, (__bridge void *)o) != 0)
		{
			CHIAKI_LOGE(log, "Metal renderer: cannot start the render thread");
			return NULL;
		}
		o->thread_started = true;
		CHIAKI_LOGI(log, "Metal renderer: started on %s", device.name.UTF8String);
		return (ChiakiMtlRenderer *)CFBridgingRetain(o);
	}
}

ChiakiMtlRenderer *chiaki_mtl_renderer_create_offscreen(const ChiakiMtlRenderParams *p, ChiakiLog *log)
{
	@autoreleasepool
	{
		ChiakiMtlRendererObj *o = obj_create(MTLCreateSystemDefaultDevice(), p, log);
		return o ? (ChiakiMtlRenderer *)CFBridgingRetain(o) : NULL;
	}
}

void chiaki_mtl_renderer_destroy(ChiakiMtlRenderer *r)
{
	if(!r)
		return;
	@autoreleasepool
	{
		ChiakiMtlRendererObj *o = obj_of(r);
		if(o->thread_started)
		{
			pthread_mutex_lock(&o->mutex);
			o->stop = true;
			pthread_cond_signal(&o->cond);
			pthread_mutex_unlock(&o->mutex);
			pthread_join(o->thread, NULL);
			o->thread_started = false;
		}
		CFBridgingRelease(r);
	}
}

/* ------------------------------------------------------------------------------------------
 * Requests (main thread) and frames (any thread)
 * ------------------------------------------------------------------------------------------ */

void chiaki_mtl_renderer_resize(ChiakiMtlRenderer *r, uint32_t width_px, uint32_t height_px)
{
	if(!r)
		return;
	ChiakiMtlRendererObj *o = obj_of(r);
	pthread_mutex_lock(&o->mutex);
	o->resize_pending = true;
	o->width_next = width_px;
	o->height_next = height_px;
	pthread_cond_signal(&o->cond);
	pthread_mutex_unlock(&o->mutex);
}

void chiaki_mtl_renderer_set_params(ChiakiMtlRenderer *r, const ChiakiMtlRenderParams *p)
{
	if(!r || !p)
		return;
	ChiakiMtlRendererObj *o = obj_of(r);
	pthread_mutex_lock(&o->mutex);
	o->params_pending = true;
	o->params_next = *p;
	pthread_cond_signal(&o->cond);
	pthread_mutex_unlock(&o->mutex);
}

void chiaki_mtl_renderer_set_mode(ChiakiMtlRenderer *r, ChiakiRenderMode mode)
{
	if(!r)
		return;
	ChiakiMtlRendererObj *o = obj_of(r);
	pthread_mutex_lock(&o->mutex);
	o->mode_pending = true;
	o->mode_next = mode;
	pthread_cond_signal(&o->cond);
	pthread_mutex_unlock(&o->mutex);
}

bool chiaki_mtl_renderer_present_frame(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame)
{
	if(!frame)
		return false;
	if(!r || !frame->pixel_buffer)
	{
		chiaki_video_frame_release(frame);
		return false;
	}
	ChiakiMtlRendererObj *o = obj_of(r);
	const uint64_t arrival_us = chiaki_mtl_now_us();
	chiaki_mtl_stats_add_lost(&o->stats->stats, arrival_us, frame->frames_lost);
	pthread_mutex_lock(&o->mutex);
	if(o->frame_pending)
	{
		chiaki_video_frame_release(&o->pending);
		chiaki_mtl_stats_add_dropped(&o->stats->stats, arrival_us, 1);
	}
	o->pending = *frame;
	o->pending_arrival_us = arrival_us;
	o->frame_pending = true;
	memset(frame, 0, sizeof(*frame));
	pthread_cond_signal(&o->cond);
	pthread_mutex_unlock(&o->mutex);
	return true;
}

void chiaki_mtl_renderer_get_stats(ChiakiMtlRenderer *r, ChiakiRenderStats *out)
{
	if(!out)
		return;
	if(!r)
	{
		memset(out, 0, sizeof(*out));
		return;
	}
	chiaki_mtl_stats_get(&obj_of(r)->stats->stats, chiaki_mtl_now_us(), out);
}

/* ------------------------------------------------------------------------------------------
 * Test hooks
 * ------------------------------------------------------------------------------------------ */

bool chiaki_mtl_renderer_render_offscreen(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame,
	uint32_t width, uint32_t height, float *rgba)
{
	if(!r)
	{
		if(frame)
			chiaki_video_frame_release(frame);
		return false;
	}
	@autoreleasepool
	{
		ChiakiMtlRendererObj *o = obj_of(r);
		ChiakiVideoFrame unused;
		uint64_t unused_arrival;
		bool resized, changed;
		pthread_mutex_lock(&o->mutex);
		if(take_requests_locked(o, &unused, &unused_arrival, &resized, &changed))
			chiaki_video_frame_release(&unused);
		pthread_mutex_unlock(&o->mutex);
		if(frame)
		{
			const uint64_t arrival_us = chiaki_mtl_now_us();
			chiaki_mtl_stats_add_lost(&o->stats->stats, arrival_us, frame->frames_lost);
			use_frame(o, frame, arrival_us, width, height);
		}
		if(!o->current.buffer)
			return false;
		configure_layer(o);

		const MTLPixelFormat format = output_pixel_format(o->output_kind);
		MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
			width:width height:height mipmapped:NO];
		td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		td.storageMode = MTLStorageModeShared;
		id<MTLTexture> target = [o->device newTextureWithDescriptor:td];
		id<MTLCommandBuffer> cb = [o->queue commandBuffer];
		if(!target || !cb || !encode_frame(o, cb, target))
			return false;
		/* No drawable: "on screen" is the completion of the command buffer */
		ChiakiMtlStatsBox *box = o->stats;
		const uint64_t arrival_us = o->current.arrival_us;
		o->current.arrival_us = 0;
		const uint64_t submit_us = chiaki_mtl_now_us();
		[cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
			(void)done;
			chiaki_mtl_stats_add_present(&box->stats, submit_us, chiaki_mtl_now_us(), arrival_us);
		}];
		[cb commit];
		[cb waitUntilCompleted];
		CVMetalTextureCacheFlush(o->texture_cache, 0);
		if(cb.status != MTLCommandBufferStatusCompleted)
		{
			CHIAKI_LOGE(o->log, "Metal renderer: offscreen command buffer failed: %s",
				cb.error.localizedDescription.UTF8String);
			return false;
		}
		o->last_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
		if(!rgba)
			return true;

		const size_t n = (size_t)width * height;
		if(format == MTLPixelFormatRGBA16Float)
		{
			__fp16 *px = malloc(n * 4 * sizeof(__fp16));
			if(!px)
				return false;
			[target getBytes:px bytesPerRow:(NSUInteger)width * 4 * sizeof(__fp16)
				fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
			for(size_t i = 0; i < n * 4; i++)
				rgba[i] = (float)px[i];
			free(px);
			return true;
		}
		uint8_t *px = malloc(n * 4);
		if(!px)
			return false;
		[target getBytes:px bytesPerRow:(NSUInteger)width * 4
			fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
		for(size_t i = 0; i < n; i++)
		{
			rgba[i * 4 + 0] = px[i * 4 + 2] / 255.0f;
			rgba[i * 4 + 1] = px[i * 4 + 1] / 255.0f;
			rgba[i * 4 + 2] = px[i * 4 + 0] / 255.0f;
			rgba[i * 4 + 3] = px[i * 4 + 3] / 255.0f;
		}
		free(px);
		return true;
	}
}

double chiaki_mtl_renderer_last_gpu_ms(ChiakiMtlRenderer *r)
{
	return r ? obj_of(r)->last_gpu_ms : 0.0;
}

ChiakiMtlScalePath chiaki_mtl_renderer_last_scale_path(ChiakiMtlRenderer *r)
{
	return r ? obj_of(r)->last_scale_path : CHIAKI_MTL_SCALE_DIRECT;
}

bool chiaki_mtl_super_resolution_supported(void)
{
#if CHIAKI_MTL_HAS_VT_SR
	return vt_sr_supported();
#else
	return false;
#endif
}

bool chiaki_mtl_renderer_last_super_resolution(ChiakiMtlRenderer *r, uint32_t *out_w, uint32_t *out_h, double *ms,
	double *pad_ms)
{
	if(pad_ms)
		*pad_ms = r ? obj_of(r)->sr_last_pad_ms : 0.0;
	ChiakiMtlRendererObj *o = r ? obj_of(r) : nil;
	if(out_w)
		*out_w = o ? o->current.width : 0;
	if(out_h)
		*out_h = o ? o->current.height : 0;
	if(ms)
		*ms = o ? o->sr_last_ms : 0.0;
	return o && o->sr_last_applied;
}

void *chiaki_mtl_test_layer_create(void)
{
	@autoreleasepool
	{
		CAMetalLayer *layer = [CAMetalLayer layer];
		layer.frame = CGRectMake(0, 0, 320, 180);
		return (void *)CFBridgingRetain(layer);
	}
}

void chiaki_mtl_test_layer_destroy(void *layer)
{
	if(!layer)
		return;
	@autoreleasepool
	{
		CFBridgingRelease(layer);
	}
}

/* The CoreGraphics colour space constant of its name (the names that
 * chiaki-metal-render-test passes), or NULL. */
static CFStringRef test_colorspace_constant(const char *name)
{
	static const struct { const char *name; const CFStringRef *value; } table[] = {
		{ "kCGColorSpaceSRGB", &kCGColorSpaceSRGB },
		{ "kCGColorSpaceLinearSRGB", &kCGColorSpaceLinearSRGB },
		{ "kCGColorSpaceExtendedLinearSRGB", &kCGColorSpaceExtendedLinearSRGB },
		{ "kCGColorSpaceExtendedSRGB", &kCGColorSpaceExtendedSRGB },
		{ "kCGColorSpaceDisplayP3", &kCGColorSpaceDisplayP3 },
		{ "kCGColorSpaceITUR_709", &kCGColorSpaceITUR_709 },
		{ "kCGColorSpaceITUR_2020", &kCGColorSpaceITUR_2020 },
		{ "kCGColorSpaceITUR_2100_PQ", &kCGColorSpaceITUR_2100_PQ },
		{ "kCGColorSpaceITUR_2100_HLG", &kCGColorSpaceITUR_2100_HLG },
	};
	for(size_t i = 0; name && i < sizeof(table) / sizeof(table[0]); i++)
		if(strcmp(table[i].name, name) == 0)
			return *table[i].value;
	return NULL;
}

bool chiaki_mtl_test_convert_color(ChiakiMtlOutputKind src_kind, const char *dst_name, const double rgb[3],
	double out[3])
{
	CFStringRef name = test_colorspace_constant(dst_name);
	if(!name)
		return false;
	CGColorSpaceRef src = output_colorspace(src_kind);
	CGColorSpaceRef dst = CGColorSpaceCreateWithName(name);
	bool ok = false;
	if(src && dst)
	{
		const CGFloat in[4] = { (CGFloat)rgb[0], (CGFloat)rgb[1], (CGFloat)rgb[2], 1.0 };
		CGColorRef c = CGColorCreate(src, in);
		CGColorRef m = c ? CGColorCreateCopyByMatchingToColorSpace(dst, kCGRenderingIntentDefault, c, NULL) : NULL;
		if(m)
		{
			const CGFloat *v = CGColorGetComponents(m);
			for(int i = 0; i < 3; i++)
				out[i] = (double)v[i];
			ok = true;
			CFRelease(m);
		}
		if(c)
			CFRelease(c);
	}
	if(src)
		CFRelease(src);
	if(dst)
		CFRelease(dst);
	return ok;
}

void chiaki_mtl_test_layer_info(void *layer_ptr, ChiakiMtlTestLayerInfo *out)
{
	memset(out, 0, sizeof(*out));
	@autoreleasepool
	{
		CAMetalLayer *layer = (__bridge CAMetalLayer *)layer_ptr;
		out->drawable_w = (uint32_t)layer.drawableSize.width;
		out->drawable_h = (uint32_t)layer.drawableSize.height;
		out->pixel_format = (uint64_t)layer.pixelFormat;
#if TARGET_OS_OSX
		out->display_sync = layer.displaySyncEnabled;
#else
		out->display_sync = true; /* iOS: the layer always syncs to the display */
#endif
		out->wants_edr = layer.wantsExtendedDynamicRangeContent;
		out->has_edr_metadata = layer.EDRMetadata != nil;
		CGColorSpaceRef cs = layer.colorspace;
		CFStringRef name = cs ? CGColorSpaceGetName(cs) : NULL;
		if(name)
			CFStringGetCString(name, out->colorspace, sizeof(out->colorspace), kCFStringEncodingUTF8);
		else if(cs)
			strlcpy(out->colorspace, "(unnamed)", sizeof(out->colorspace));
	}
}
