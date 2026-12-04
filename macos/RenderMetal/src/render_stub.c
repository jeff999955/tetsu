/*
 * Stub of the Metal renderer (task V0). Task M replaces this file with the real renderer.
 * chiaki_mtl_renderer_create() returns NULL, so the app falls back to the placebo path.
 */

#include "chiaki_metal_render.h"

#include <string.h>

ChiakiMtlRenderer *chiaki_mtl_renderer_create(void *ca_metal_layer, const ChiakiMtlRenderParams *p, ChiakiLog *log)
{
	(void)ca_metal_layer;
	(void)p;
	if(log)
		CHIAKI_LOGW(log, "Metal renderer is not implemented yet");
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
	chiaki_video_frame_release(frame);
	return false;
}

void chiaki_mtl_renderer_get_stats(ChiakiMtlRenderer *r, ChiakiRenderStats *out)
{
	(void)r;
	if(out)
		memset(out, 0, sizeof(*out));
}
