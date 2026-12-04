/*
 * The renderer API (contract C4, include/chiaki_render.h).
 */

#include "render_internal.h"

#include <chiaki/time.h>

#include <stdlib.h>
#include <string.h>

static void renderer_free(ChiakiRenderer *r)
{
	if(r->fifo)
		pl_queue_destroy(&r->fifo);
	if(r->vk.vulkan)
	{
		for(size_t i = 0; i < CHIAKI_RENDER_DIRECT_TEX_COUNT; i++)
			pl_tex_destroy(r->vk.vulkan->gpu, &r->direct_tex[i]);
	}
	chiaki_render_core_fini(&r->core);
	chiaki_render_vk_fini(&r->vk);
	if(r->pl_log)
		pl_log_destroy(&r->pl_log);
	pthread_mutex_destroy(&r->swap_mutex);
	pthread_cond_destroy(&r->swap_cond);
	pthread_mutex_destroy(&r->mutex);
	pthread_cond_destroy(&r->cond);
	chiaki_render_stats_fini(&r->stats);
	free(r->shader_dir);
	free(r);
}

ChiakiRenderer *chiaki_renderer_create(void *ca_metal_layer, const char *shader_dir,
	const ChiakiRenderParams *params, ChiakiLog *log)
{
	if(!ca_metal_layer)
	{
		CHIAKI_LOGE(log, "Renderer: no CAMetalLayer");
		return NULL;
	}
	ChiakiRenderer *r = calloc(1, sizeof(ChiakiRenderer));
	if(!r)
		return NULL;
	r->log = log;
	r->metal_layer = ca_metal_layer;
	r->shader_dir = shader_dir ? strdup(shader_dir) : NULL;
	pthread_mutex_init(&r->mutex, NULL);
	pthread_cond_init(&r->cond, NULL);
	pthread_mutex_init(&r->swap_mutex, NULL);
	pthread_cond_init(&r->swap_cond, NULL);
	chiaki_render_stats_init(&r->stats);
	atomic_init(&r->zero_copy_disabled, false);
	atomic_init(&r->deinterlace, false);
	atomic_init(&r->refresh_interval_us, 0);

	ChiakiRenderParams p;
	if(params)
		p = *params;
	else
		chiaki_render_params_init_default(&p);
	r->direct = p.direct_frame_mapping;
	r->params_next = p;
	r->mode_next = CHIAKI_RENDER_MODE_NORMAL;
	r->fifo_pts_origin = -1.0;
	r->source_frame_interval_s = 1.0 / 60.0;

	r->pl_log = chiaki_render_pl_log_create(log);
	if(!r->pl_log
		|| !chiaki_render_vk_init(&r->vk, r->pl_log, log, ca_metal_layer)
		|| !chiaki_render_core_init(&r->core, log, r->pl_log, r->vk.vulkan->gpu, r->shader_dir, &p))
	{
		renderer_free(r);
		return NULL;
	}
	r->fifo = pl_queue_create(r->vk.vulkan->gpu);
	if(!r->fifo || !chiaki_render_thread_start(r))
	{
		CHIAKI_LOGE(log, "Renderer: failed to start the render thread");
		renderer_free(r);
		return NULL;
	}
	CHIAKI_LOGI(log, "Renderer created: preset %d, %s path", (int)p.video_preset, r->direct ? "direct" : "FIFO");
	return r;
}

void chiaki_renderer_destroy(ChiakiRenderer *r)
{
	if(!r)
		return;
	chiaki_render_thread_stop(r);
	pthread_mutex_lock(&r->mutex);
	chiaki_render_frames_clear_locked(r);
	pthread_mutex_unlock(&r->mutex);
	if(r->direct_frame_valid)
		pl_unmap_avframe(r->vk.vulkan->gpu, &r->direct_frame);
	r->direct_frame_valid = false;
	renderer_free(r);
}

void chiaki_renderer_resize(ChiakiRenderer *r, uint32_t width_px, uint32_t height_px)
{
	if(!r)
		return;
	pthread_mutex_lock(&r->mutex);
	r->width_px = width_px;
	r->height_px = height_px;
	r->resize_pending = true;
	pthread_cond_signal(&r->cond);
	pthread_mutex_unlock(&r->mutex);
}

void chiaki_renderer_set_params(ChiakiRenderer *r, const ChiakiRenderParams *params)
{
	if(!r || !params)
		return;
	pthread_mutex_lock(&r->mutex);
	r->params_next = *params;
	r->params_pending = true;
	pthread_cond_signal(&r->cond);
	pthread_mutex_unlock(&r->mutex);
}

void chiaki_renderer_set_mode(ChiakiRenderer *r, ChiakiRenderMode mode)
{
	if(!r)
		return;
	pthread_mutex_lock(&r->mutex);
	r->mode_next = mode;
	r->mode_pending = true;
	pthread_cond_signal(&r->cond);
	pthread_mutex_unlock(&r->mutex);
}

bool chiaki_renderer_present_frame(ChiakiRenderer *r, ChiakiFfmpegFrame frame, int32_t frames_lost)
{
	if(!r)
	{
		av_frame_free(&frame.frame);
		return false;
	}
	uint64_t arrival_us = chiaki_time_now_monotonic_us();
	chiaki_render_stats_add_lost(&r->stats, frames_lost);
	return chiaki_render_intake(r, frame, arrival_us);
}

void chiaki_renderer_get_stats(ChiakiRenderer *r, ChiakiRenderStats *out)
{
	if(!out)
		return;
	if(!r)
	{
		memset(out, 0, sizeof(*out));
		return;
	}
	chiaki_render_stats_get(&r->stats, out);
}
