/* Task K's stand-in for RenderMetal/src/metal_render.m on iOS (docs/ipados/README.md, C4).
 *
 * metal_render.m does not build for iOS yet: CAMetalLayer.displaySyncEnabled is macOS only,
 * and the iOS Simulator SDK has no MetalFX. Task V adds the iOS branch to metal_render.m.
 * Until then, macos/CMakeLists.txt builds this file instead of metal_render.m on iOS. The
 * other renderer files (color.c, geometry.c, post.c, stats.c) build as they are.
 *
 * Task V deletes this file when metal_render.m builds for iOS: macos/CMakeLists.txt uses it
 * only while it exists.
 *
 * Every call does nothing. chiaki_mtl_renderer_create logs "not implemented" and returns
 * NULL, so the stream view stays black (the renderer's documented failure behaviour). */

#include <chiaki_metal_render.h>

#include <string.h>

ChiakiMtlRenderer *chiaki_mtl_renderer_create(void *ca_metal_layer, const ChiakiMtlRenderParams *p, ChiakiLog *log)
{
	(void)ca_metal_layer;
	(void)p;
	if(log)
		CHIAKI_LOGE(log, "Metal renderer (iOS): not implemented");
	return NULL;
}

void chiaki_mtl_renderer_destroy(ChiakiMtlRenderer *r)
{
	(void)r;
}

void chiaki_mtl_renderer_resize(ChiakiMtlRenderer *r, uint32_t width_px, uint32_t height_px)
{
	(void)r;
	(void)width_px;
	(void)height_px;
}

void chiaki_mtl_renderer_set_params(ChiakiMtlRenderer *r, const ChiakiMtlRenderParams *p)
{
	(void)r;
	(void)p;
}

void chiaki_mtl_renderer_set_mode(ChiakiMtlRenderer *r, ChiakiRenderMode mode)
{
	(void)r;
	(void)mode;
}

bool chiaki_mtl_renderer_present_frame(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame)
{
	(void)r;
	if(frame)
		chiaki_video_frame_release(frame);
	return false;
}

void chiaki_mtl_renderer_get_stats(ChiakiMtlRenderer *r, ChiakiRenderStats *out)
{
	(void)r;
	if(out)
		memset(out, 0, sizeof(*out));
}
