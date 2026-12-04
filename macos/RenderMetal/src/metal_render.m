/*
 * The Metal renderer (contract C3 of docs/native-video/README.md, task M).
 *
 * This is the one Objective-C file of the renderer (VD10). It holds every Metal and Core Video
 * call. The parts without Metal are in the C files (metal_render_internal.h).
 *
 * The opaque ChiakiMtlRenderer is a retained ChiakiMtlRendererObj (CFBridgingRetain).
 *
 * Frame path: CVPixelBuffer planes -> CVMetalTextureCache textures (no copy) -> YUV to R'G'B'
 * in chiaki_mtl_yuv_fragment.
 */

#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>

#include "metal_render_internal.h"

#include <string.h>

static char *g_resource_dir_override = NULL;

void chiaki_mtl_set_resource_dir(const char *dir)
{
	free(g_resource_dir_override);
	g_resource_dir_override = dir ? strdup(dir) : NULL;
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
	id<MTLDevice> device;
	id<MTLCommandQueue> queue;
	id<MTLLibrary> library;
	CVMetalTextureCacheRef texture_cache;
	NSMutableDictionary<NSString *, id<MTLRenderPipelineState>> *pipelines;

	ChiakiMtlRenderParams params;
	ChiakiRenderMode mode;
	ChiakiMtlMapped current;  /* the frame on screen, kept for redraws */
	bool unsupported_format_logged;
}
@end

@implementation ChiakiMtlRendererObj

- (void)dealloc
{
	mapped_release(&current);
	if(texture_cache)
	{
		CVMetalTextureCacheFlush(texture_cache, 0);
		CFRelease(texture_cache);
	}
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

	/* The renderer keeps its own reference; the frame gives up its one. */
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

/* Draws the current frame into target. */
static bool encode_frame(ChiakiMtlRendererObj *o, id<MTLCommandBuffer> cb, id<MTLTexture> target)
{
	const ChiakiMtlMapped *m = &o->current;
	if(!m->buffer)
		return false;
	ChiakiMtlYuvConvert conv;
	if(!chiaki_mtl_yuv_convert_init(&conv, &m->color, m->bit_depth, m->width))
		return false;
	id<MTLRenderPipelineState> ps = pipeline(o, @"chiaki_mtl_yuv_fragment", target.pixelFormat);
	if(!ps)
		return false;

	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = target;
	pass.colorAttachments[0].loadAction = MTLLoadActionClear;
	pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;
	id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
	ChiakiMtlQuad quad = { { -1.0f, 1.0f, 1.0f, -1.0f }, { 0.0f, 0.0f, 1.0f, 1.0f } };
	[enc setRenderPipelineState:ps];
	[enc setVertexBytes:&quad length:sizeof(quad) atIndex:0];
	[enc setFragmentTexture:CVMetalTextureGetTexture(m->luma) atIndex:0];
	[enc setFragmentTexture:CVMetalTextureGetTexture(m->chroma) atIndex:1];
	[enc setFragmentBytes:&conv length:sizeof(conv) atIndex:0];
	[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[enc endEncoding];
	keep_until_completed(cb, m);
	return true;
}

/* ------------------------------------------------------------------------------------------
 * Create and destroy
 * ------------------------------------------------------------------------------------------ */

static ChiakiMtlRendererObj *obj_create(id<MTLDevice> device, const ChiakiMtlRenderParams *p, ChiakiLog *log)
{
	if(!device)
	{
		CHIAKI_LOGE(log, "Metal renderer: no Metal device");
		return nil;
	}
	ChiakiMtlRendererObj *o = [ChiakiMtlRendererObj new];
	o->log = log;
	o->device = device;
	o->queue = [device newCommandQueue];
	o->library = load_library(device, log);
	o->pipelines = [NSMutableDictionary dictionary];
	if(p)
		o->params = *p;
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
	(void)p;
	if(log)
		CHIAKI_LOGW(log, "Metal renderer: the layer path is not implemented yet");
	return NULL;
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
		CFBridgingRelease(r);
	}
}

void chiaki_mtl_renderer_resize(ChiakiMtlRenderer *r, uint32_t width_px, uint32_t height_px)
{
	(void)r;
	(void)width_px;
	(void)height_px;
}

void chiaki_mtl_renderer_set_params(ChiakiMtlRenderer *r, const ChiakiMtlRenderParams *p)
{
	if(!r || !p)
		return;
	obj_of(r)->params = *p;
}

void chiaki_mtl_renderer_set_mode(ChiakiMtlRenderer *r, ChiakiRenderMode mode)
{
	if(!r)
		return;
	obj_of(r)->mode = mode;
}

bool chiaki_mtl_renderer_present_frame(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame)
{
	(void)r;
	chiaki_video_frame_release(frame);
	return false;
}

void chiaki_mtl_renderer_get_stats(ChiakiMtlRenderer *r, ChiakiRenderStats *out)
{
	(void)r;
	if(out)
		memset(out, 0, sizeof(*out));
}

/* ------------------------------------------------------------------------------------------
 * Offscreen (test hook)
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
		if(frame)
		{
			ChiakiMtlMapped m;
			if(!map_frame(o, frame, 0, &m))
				return false;
			mapped_release(&o->current);
			o->current = m;
		}

		const MTLPixelFormat format = MTLPixelFormatBGRA8Unorm;
		MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
			width:width height:height mipmapped:NO];
		td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		td.storageMode = MTLStorageModeShared;
		id<MTLTexture> target = [o->device newTextureWithDescriptor:td];
		id<MTLCommandBuffer> cb = [o->queue commandBuffer];
		if(!target || !cb || !encode_frame(o, cb, target))
			return false;
		[cb commit];
		[cb waitUntilCompleted];
		CVMetalTextureCacheFlush(o->texture_cache, 0);
		if(cb.status != MTLCommandBufferStatusCompleted)
		{
			CHIAKI_LOGE(o->log, "Metal renderer: offscreen command buffer failed: %s",
				cb.error.localizedDescription.UTF8String);
			return false;
		}

		uint8_t *px = malloc((size_t)width * height * 4);
		if(!px)
			return false;
		[target getBytes:px bytesPerRow:(NSUInteger)width * 4
			fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
		for(size_t i = 0; i < (size_t)width * height; i++)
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
