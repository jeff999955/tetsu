/*
 * The Metal renderer (contract C3 of docs/native-video/README.md, task M).
 *
 * This is the one Objective-C file of the renderer (VD10). It holds every Metal, Core Video
 * and Core Animation call. The parts without Metal are in the C files
 * (metal_render_internal.h).
 *
 * The opaque ChiakiMtlRenderer is a retained ChiakiMtlRendererObj (CFBridgingRetain).
 *
 * Frame path: CVPixelBuffer planes -> CVMetalTextureCache textures (no copy) -> YUV to R'G'B'
 * in chiaki_mtl_yuv_fragment -> scaler (MetalFX, MPS Lanczos or bilinear) -> drawable of
 * the CAMetalLayer.
 *
 * Post-processing (task P) is part of chiaki_mtl_yuv_fragment, so it works on the decoded
 * planes before the scaler: deband (post.c, the shader's chiaki_mtl_deband), then the colour
 * adjustment (folded into the YUV matrix by post.c, plus the shader's gamma). With both off
 * the shader skips them and the passes stay as above.
 *
 * Colour (VD6): the shader writes R'G'B' in the frame's own transfer. configure_layer sets
 * the layer's colour space to match (BT.1886 gamma 2.4 for SDR, BT.2100 PQ or HLG with EDR
 * and RGBA16Float for HDR) and the HDR10 metadata. macOS does the tone mapping.
 *
 * Platforms (docs/ipados/README.md, task V): the same file builds for macOS and iOS.
 * - TARGET_OS_OSX guards the macOS-only API (CAMetalLayer.displaySyncEnabled). On iOS the
 *   layer always syncs to the display, and vsync_enabled has no effect.
 * - CHIAKI_MTL_HAS_METALFX is 0 without <MetalFX/MetalFX.h> (the iOS Simulator SDK). The
 *   MetalFX upscaler then falls back to Lanczos and logs it once.
 * - On iOS, create reads the EDR headroom of the view's screen (UIScreen) and the output
 *   log line states it. The output kind does not depend on it: iOS, like macOS, tone maps
 *   the EDR content to the display (VD6).
 * - The iOS Simulator SDK has no presented handler on MTLDrawable: there, the stats take
 *   the end of the command buffer as the present time.
 *
 * Threads (C3, as C4 of docs/native-macos-ui/README.md):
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
#if TARGET_OS_IOS
#import <UIKit/UIKit.h>
#endif

#include "metal_render_internal.h"

#include <math.h>
#include <pthread.h>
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
	uint32_t width, height;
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
	/* scalers (VD7) */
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

/* Maps the planes of frame into out. Takes ownership of frame. */
static bool map_frame(ChiakiMtlRendererObj *o, ChiakiVideoFrame *frame, uint64_t arrival_us, ChiakiMtlMapped *out)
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
	out->width = (uint32_t)CVPixelBufferGetWidthOfPlane(buf, 0);
	out->height = (uint32_t)CVPixelBufferGetHeightOfPlane(buf, 0);
	out->arrival_us = arrival_us;
	const MTLPixelFormat luma_fmt = depth == 8 ? MTLPixelFormatR8Unorm : MTLPixelFormatR16Unorm;
	const MTLPixelFormat chroma_fmt = depth == 8 ? MTLPixelFormatRG8Unorm : MTLPixelFormatRG16Unorm;
	CVReturn rl = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, o->texture_cache, buf, NULL,
		luma_fmt, out->width, out->height, 0, &out->luma);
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
 * and the scaler (VD7). The rest of target is black.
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
	if(!chiaki_mtl_yuv_convert_init(&conv, &m->color, m->bit_depth, m->width))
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
		chiaki_mtl_quad_init(&quad, 0, 0, iw, ih, iw, ih, &vis.src, m->width, m->height);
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
		chiaki_mtl_quad_init(&quad, 0, 0, iw, ih, iw, ih, &vis.src, m->width, m->height);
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
				&vis.src, m->width, m->height);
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

/* Sets up the layer for the current frame (VD6): pixel format, colour space, EDR and the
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

/* Applies a new frame: maps it into current. A frame that cannot be mapped, and a current
 * frame that was never drawn, count as dropped. */
static void use_frame(ChiakiMtlRendererObj *o, ChiakiVideoFrame *frame, uint64_t arrival_us)
{
	ChiakiMtlMapped m;
	if(!map_frame(o, frame, arrival_us, &m))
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
				use_frame(o, &frame, arrival_us);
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
			use_frame(o, frame, arrival_us);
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
