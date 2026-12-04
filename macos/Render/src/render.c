/*
 * Render loop of the native renderer: one render thread, woken by a condition variable when a
 * frame or a request arrives. Optional deferred swap thread (vulkan_deferred_swap).
 *
 * Pacing:
 * - direct path: one render for each frame that arrives.
 * - FIFO path without a frame mixer: one render for each frame, and paced renders at the
 *   source frame interval while frames wait in the FIFO.
 * - FIFO path with a frame mixer (refresh-paced buffering): a render for every refresh
 *   interval while the stream has frames. With vsync, the swapchain paces the loop.
 * - Before each submit, the present is throttled to an even cadence (the frame interval, or
 *   the refresh interval with a frame mixer), with a lead for the measured submit cost.
 * Nothing is presented when there is nothing to draw: the layer keeps the last picture.
 */

#include "render_internal.h"

#include <chiaki/time.h>

#include <math.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* No display API in this C module: the refresh interval starts at 60 Hz. With a vsync (FIFO)
 * swapchain it is measured from back-to-back swaps (see swap_and_record). */
#define CHIAKI_RENDER_DEFAULT_REFRESH_US 16667

static double refresh_interval_s(struct chiaki_renderer_t *r)
{
	int64_t us = atomic_load(&r->refresh_interval_us);
	return (double)(us > 0 ? us : CHIAKI_RENDER_DEFAULT_REFRESH_US) / 1000000.0;
}

static int64_t ema_update(int64_t prev, int64_t sample)
{
	return prev > 0 ? (prev * 7 + sample) / 8 : sample;
}

/* ------------------------------------------------------------------------------------------
 * Draw (shared with the offscreen test)
 * ------------------------------------------------------------------------------------------ */

static const struct pl_frame *mix_hint_frame(const struct pl_frame_mix *mix)
{
	if(!mix || mix->num_frames <= 0)
		return NULL;
	const struct pl_frame *hint = NULL;
	for(int i = 0; i < mix->num_frames; i++)
	{
		if(mix->timestamps[i] > 0.0f)
			break;
		hint = mix->frames[i];
	}
	return hint ? hint : mix->frames[0];
}

bool chiaki_render_core_draw(ChiakiRenderCore *core, const struct pl_frame_mix *mix, bool direct,
	struct pl_frame *target, bool target_has_alpha)
{
	struct pl_render_params params;
	chiaki_render_core_build_params(core, direct, &params);

	const struct pl_frame *hint_frame = mix_hint_frame(mix);
	if(!hint_frame)
		return pl_render_image(core->renderer, NULL, target, &params);

	for(int i = 0; i < mix->num_frames; i++)
	{
		if(!mix->frames[i] || mix->frames[i]->num_planes <= 0)
		{
			CHIAKI_LOGW(core->log, "Renderer: frame mix contains an invalid frame, skipping render");
			return false;
		}
	}

	/* Render mode: the crop of the target inside the view */
	pl_rect2df crop = hint_frame->crop;
	switch(core->mode)
	{
		case CHIAKI_RENDER_MODE_NORMAL:
			pl_rect2df_aspect_copy(&target->crop, &crop, 0.0);
			break;
		case CHIAKI_RENDER_MODE_STRETCH:
			/* target->crop already covers the full image */
			break;
		case CHIAKI_RENDER_MODE_ZOOM:
			if(core->params.zoom_factor == -1.0f)
				pl_rect2df_aspect_copy(&target->crop, &crop, 1.0);
			else
			{
				const float z = powf(2.0f, core->params.zoom_factor);
				const float sx = z * fabsf(pl_rect_w(crop)) / pl_rect_w(target->crop);
				const float sy = z * fabsf(pl_rect_h(crop)) / pl_rect_h(target->crop);
				pl_rect2df_stretch(&target->crop, sx, sy);
			}
			break;
	}

	/* No background transparency if the target has no alpha */
	if(!target_has_alpha)
		params.background_transparency = 0.0f;

	const struct pl_hook *hook = NULL;
	const float src_w = fabsf(pl_rect_w(hint_frame->crop));
	const float src_h = fabsf(pl_rect_h(hint_frame->crop));
	const float dst_w = fabsf(pl_rect_w(target->crop));
	const float dst_h = fabsf(pl_rect_h(target->crop));
	if(src_w > 0.0f && src_h > 0.0f)
	{
		const float sx = dst_w / src_w, sy = dst_h / src_h;
		hook = chiaki_render_select_spatial_hook(core, sx < sy ? sx : sy);
	}
	const struct pl_hook *hooks[] = { hook };
	if(hook)
	{
		params.hooks = hooks;
		params.num_hooks = 1;
	}

	if(direct || mix->num_frames == 1)
		return pl_render_image(core->renderer, hint_frame, target, &params);
	return pl_render_image_mix(core->renderer, mix, target, &params);
}

/* ------------------------------------------------------------------------------------------
 * Present pacing
 * ------------------------------------------------------------------------------------------ */

static void throttle_presentation(struct chiaki_renderer_t *r, double interval_s)
{
	if(interval_s <= 0.0)
	{
		r->next_frame_target_us = 0;
		r->last_throttle_interval_s = 0.0;
		return;
	}
	const uint64_t interval_us = (uint64_t)(interval_s * 1000000.0 + 0.5);
	if(!interval_us)
		return;
	if(fabs(r->last_throttle_interval_s - interval_s) > 1e-6)
		r->next_frame_target_us = 0;
	r->last_throttle_interval_s = interval_s;

	uint64_t now_us = chiaki_time_now_monotonic_us();
	if(!r->next_frame_target_us)
		r->next_frame_target_us = now_us + interval_us;
	while(r->next_frame_target_us <= now_us)
		r->next_frame_target_us += interval_us;

	int64_t lead = 0;
	if(r->start_frame_block_est_us > 0)
		lead += r->start_frame_block_est_us;
	if(r->render_submit_est_us > 0)
		lead += r->render_submit_est_us;
	if(r->submit_swap_est_us > 0)
		lead += r->submit_swap_est_us;
	const uint64_t remaining_us = r->next_frame_target_us - now_us;
	const uint64_t wakeup_us = remaining_us > (uint64_t)lead ? r->next_frame_target_us - (uint64_t)lead : now_us;
	while(1)
	{
		now_us = chiaki_time_now_monotonic_us();
		if(now_us >= wakeup_us)
			break;
		uint64_t wait_us = wakeup_us - now_us;
		usleep((useconds_t)(wait_us < 1000 ? wait_us : 1000));
	}
	r->next_frame_target_us += interval_us;
}

static double present_interval_s(struct chiaki_renderer_t *r, bool mixer_active, bool backpressure)
{
	double interval = mixer_active ? refresh_interval_s(r) : r->source_frame_interval_s;
	if(interval <= 0.0)
		interval = 1.0 / 60.0;
	return interval * (backpressure ? 0.90 : 1.0);
}

static void swap_and_record(struct chiaki_renderer_t *r, uint64_t submit_begin_us, uint64_t arrival_us)
{
	pl_swapchain_swap_buffers(r->vk.swapchain);
	uint64_t swap_us = chiaki_time_now_monotonic_us();
	if(swap_us > submit_begin_us)
		r->submit_swap_est_us = ema_update(r->submit_swap_est_us, (int64_t)(swap_us - submit_begin_us));
	if(r->vk.swapchain_vsync && r->last_swap_us && swap_us > r->last_swap_us)
	{
		/* only back-to-back swaps (4 to 34 ms apart) measure the refresh interval */
		int64_t delta = (int64_t)(swap_us - r->last_swap_us);
		if(delta >= 4000 && delta <= 34000)
			atomic_store(&r->refresh_interval_us, ema_update(atomic_load(&r->refresh_interval_us), delta));
	}
	r->last_swap_us = swap_us;
	chiaki_render_stats_add_present(&r->stats, submit_begin_us, swap_us, arrival_us);
}

/* Deferred swap thread: pl_swapchain_swap_buffers off the render thread */
static void *swap_thread_func(void *arg)
{
	struct chiaki_renderer_t *r = arg;
	pthread_mutex_lock(&r->swap_mutex);
	while(1)
	{
		while(!r->swap_stop && !r->swap_requested)
			pthread_cond_wait(&r->swap_cond, &r->swap_mutex);
		if(r->swap_stop && !r->swap_requested)
			break;
		uint64_t submit_begin_us = r->swap_submit_begin_us;
		uint64_t arrival_us = r->swap_arrival_us;
		double interval_s = r->swap_interval_s;
		pthread_mutex_unlock(&r->swap_mutex);
		/* the deferred present is paced here, before the swap */
		throttle_presentation(r, interval_s);
		swap_and_record(r, submit_begin_us, arrival_us);
		pthread_mutex_lock(&r->swap_mutex);
		r->swap_requested = false;
		pthread_cond_broadcast(&r->swap_cond);
	}
	pthread_mutex_unlock(&r->swap_mutex);
	return NULL;
}

static void swap_wait_idle(struct chiaki_renderer_t *r)
{
	if(!r->swap_thread_started)
		return;
	pthread_mutex_lock(&r->swap_mutex);
	while(r->swap_requested)
		pthread_cond_wait(&r->swap_cond, &r->swap_mutex);
	pthread_mutex_unlock(&r->swap_mutex);
}

static void swap_thread_stop(struct chiaki_renderer_t *r)
{
	if(!r->swap_thread_started)
		return;
	pthread_mutex_lock(&r->swap_mutex);
	r->swap_stop = true;
	pthread_cond_broadcast(&r->swap_cond);
	pthread_mutex_unlock(&r->swap_mutex);
	pthread_join(r->swap_thread, NULL);
	r->swap_thread_started = false;
	r->swap_stop = false;
	r->swap_requested = false;
}

static void swap_thread_start(struct chiaki_renderer_t *r)
{
	if(r->swap_thread_started)
		return;
	r->swap_stop = false;
	r->swap_requested = false;
	if(pthread_create(&r->swap_thread, NULL, swap_thread_func, r) == 0)
		r->swap_thread_started = true;
	else
		CHIAKI_LOGW(r->log, "Renderer: failed to start the deferred swap thread, swapping on the render thread");
}

/* ------------------------------------------------------------------------------------------
 * Swapchain upkeep
 * ------------------------------------------------------------------------------------------ */

static void ensure_swapchain(struct chiaki_renderer_t *r)
{
	if(!r->metal_layer)
		return;
	if(r->swapchain_recreate_pending)
	{
		swap_wait_idle(r);
		chiaki_render_vk_destroy_swapchain(&r->vk);
		r->swapchain_recreate_pending = false;
	}
	if(!r->vk.swapchain)
		chiaki_render_vk_create_swapchain(&r->vk, r->log, r->core.params.vsync_enabled);
}

static void resize_swapchain(struct chiaki_renderer_t *r, uint32_t w, uint32_t h)
{
	if(!r->vk.swapchain || !w || !h)
		return;
	swap_wait_idle(r);
	int sw = (int)w, sh = (int)h;
	if(!chiaki_render_vk_resize_swapchain(&r->vk, &sw, &sh))
		CHIAKI_LOGW(r->log, "Renderer: swapchain resize to %ux%u failed", w, h);
}

/* ------------------------------------------------------------------------------------------
 * One render cycle
 * ------------------------------------------------------------------------------------------ */

/* Returns true if a frame was swapped (or handed to the swap thread) */
static bool present_mix(struct chiaki_renderer_t *r, const struct pl_frame_mix *mix, bool direct,
	uint64_t arrival_us, bool mixer_active, bool backpressure)
{
	if(!r->vk.swapchain)
		return false;
	swap_wait_idle(r);

	uint64_t start_begin_us = chiaki_time_now_monotonic_us();
	struct pl_swapchain_frame sw_frame;
	memset(&sw_frame, 0, sizeof(sw_frame));
	if(!pl_swapchain_start_frame(r->vk.swapchain, &sw_frame))
	{
		/* A hidden window (zero extent, a locked session) cannot present; libplacebo recreates
		 * the swapchain itself on a later start. Recreate it here only if it keeps failing. */
		if(r->start_frame_failures++ == 0)
			CHIAKI_LOGW(r->log, "Renderer: failed to start a swapchain frame (hidden window?)");
		if(r->start_frame_failures >= 120)
		{
			CHIAKI_LOGW(r->log, "Renderer: swapchain frames keep failing, recreating the swapchain");
			r->swapchain_recreate_pending = true;
			r->start_frame_failures = 0;
		}
		return false;
	}
	if(r->start_frame_failures)
		CHIAKI_LOGI(r->log, "Renderer: swapchain frames work again after %u failures", r->start_frame_failures);
	r->start_frame_failures = 0;
	uint64_t start_end_us = chiaki_time_now_monotonic_us();
	r->start_frame_block_est_us = ema_update(r->start_frame_block_est_us, (int64_t)(start_end_us - start_begin_us));

	struct pl_color_space hint;
	chiaki_render_color_hint(&r->core, mix_hint_frame(mix), &sw_frame.color_space, &hint);
	pl_swapchain_colorspace_hint(r->vk.swapchain, &hint);

	struct pl_frame target;
	pl_frame_from_swapchain(&target, &sw_frame);
	bool ok = target.num_planes > 0;
	if(!ok)
		CHIAKI_LOGW(r->log, "Renderer: swapchain frame contains no planes, skipping render");
	if(ok)
	{
		chiaki_render_apply_display_target(&r->core, &sw_frame.color_space, &target);
		ok = chiaki_render_core_draw(&r->core, mix, direct, &target, sw_frame.color_repr.alpha != PL_ALPHA_NONE);
		if(!ok)
		{
			CHIAKI_LOGW(r->log, "Renderer: failed to render a frame");
			if(!direct)
			{
				pthread_mutex_lock(&r->mutex);
				r->fifo_reset_pending = true;
				r->fifo_reset_keep_timeline = true;
				pthread_mutex_unlock(&r->mutex);
			}
		}
	}

	uint64_t submit_ready_us = chiaki_time_now_monotonic_us();
	r->render_submit_est_us = ema_update(r->render_submit_est_us, (int64_t)(submit_ready_us - start_end_us));

	const bool deferred = ok && r->core.params.vulkan_deferred_swap && r->swap_thread_started;
	if(!deferred)
		throttle_presentation(r, ok ? present_interval_s(r, mixer_active, backpressure) : 0.0);

	uint64_t submit_begin_us = chiaki_time_now_monotonic_us();
	if(!pl_swapchain_submit_frame(r->vk.swapchain))
	{
		CHIAKI_LOGW(r->log, "Renderer: failed to submit a swapchain frame");
		return false;
	}
	if(!ok)
		return false;
	if(deferred)
	{
		pthread_mutex_lock(&r->swap_mutex);
		r->swap_submit_begin_us = submit_begin_us;
		r->swap_arrival_us = arrival_us;
		r->swap_interval_s = present_interval_s(r, mixer_active, backpressure);
		r->swap_requested = true;
		pthread_cond_broadcast(&r->swap_cond);
		pthread_mutex_unlock(&r->swap_mutex);
		return true;
	}
	swap_and_record(r, submit_begin_us, arrival_us);
	return true;
}

static void render_cycle_direct(struct chiaki_renderer_t *r, AVFrame *incoming, uint64_t arrival_us)
{
	const bool new_frame = incoming != NULL;
	if(incoming)
	{
		if(r->direct_frame_valid)
			pl_unmap_avframe(r->core.gpu, &r->direct_frame);
		memset(&r->direct_frame, 0, sizeof(r->direct_frame));
		r->direct_frame_valid = chiaki_render_map_direct(r, r->core.gpu, r->direct_tex, incoming, &r->direct_frame);
		if(!r->direct_frame_valid)
			chiaki_render_stats_add_dropped(&r->stats, 1);
		r->direct_frame_arrival_us = arrival_us;
		av_frame_free(&incoming);
	}
	if(!r->direct_frame_valid)
		return;

	const struct pl_frame *frames[] = { &r->direct_frame };
	const float timestamps[] = { 0.0f };
	struct pl_frame_mix mix = {
		.num_frames = 1,
		.frames = frames,
		.timestamps = timestamps,
		.vsync_duration = 1.0f,
	};
	/* decode_to_present only counts the first present of a frame, not a redraw */
	present_mix(r, &mix, true, new_frame ? arrival_us : 0, false, false);
}

static void render_cycle_fifo(struct chiaki_renderer_t *r)
{
	struct pl_render_params params;
	chiaki_render_core_build_params(&r->core, false, &params);
	const bool mixer_active = params.frame_mixer != NULL;
	atomic_store(&r->deinterlace, params.deinterlace_params != NULL);

	const double vsync = refresh_interval_s(r);
	struct pl_frame_mix mix;
	memset(&mix, 0, sizeof(mix));

	pthread_mutex_lock(&r->mutex);
	chiaki_render_fifo_service_locked(r);
	if(r->renderer_flush_pending)
	{
		pl_renderer_flush_cache(r->core.renderer);
		r->renderer_flush_pending = false;
	}
	uint64_t now_us = chiaki_time_now_monotonic_us();
	struct pl_queue_params qp = {
		.pts = r->playback_started
			? (double)(now_us - r->ts_start_us) / 1000000.0 + vsync - CHIAKI_RENDER_PTS_STALE_MARGIN_S
			: 0.0,
		.radius = pl_frame_mix_radius(&params),
		.vsync_duration = (float)vsync,
		.drift_compensation = 1e-3f,
		.interpolation_threshold = mixer_active ? 0.01f : 0.0f,
		.timeout = 0,
	};
	enum pl_queue_status status = pl_queue_update(r->fifo, &mix, &qp);
	/* the update may have freed room: move the waiting frame in for the next cycle */
	if(r->fifo_pending && !r->fifo_reset_pending && pl_queue_num_frames(r->fifo) < CHIAKI_RENDER_FIFO_DEPTH_LIMIT)
		chiaki_render_fifo_service_locked(r);
	const bool backpressure = r->fifo_pending != NULL || pl_queue_num_frames(r->fifo) >= CHIAKI_RENDER_FIFO_DEPTH_LIMIT;
	uint64_t arrival_us = mix.num_frames > 0 ? chiaki_render_fifo_arrival_locked(r, qp.pts) : 0;
	const bool has_waiting = r->fifo_pending != NULL || pl_queue_num_frames(r->fifo) > 1;

	/* Pacing of the next cycle */
	const bool paced = r->playback_started && (mixer_active || has_waiting);
	double interval = mixer_active ? vsync : r->source_frame_interval_s;
	if(interval <= 0.0)
		interval = 1.0 / 60.0;
	r->next_wake_us = paced ? now_us + (uint64_t)(interval * 1000000.0) : 0;
	pthread_mutex_unlock(&r->mutex);

	if(status == PL_QUEUE_ERR || mix.num_frames == 0)
		return; /* nothing to draw: keep the last picture */
	r->fifo_has_frames = true;
	bool swapped = present_mix(r, &mix, false, arrival_us, mixer_active, backpressure);
	/* With a frame mixer and vsync, a swap blocks until the refresh, so the swapchain paces the
	 * loop. Without a swap (no frame, hidden window), the timer above paces it. */
	if(swapped && mixer_active && r->vk.swapchain_vsync)
	{
		pthread_mutex_lock(&r->mutex);
		if(r->next_wake_us)
			r->next_wake_us = chiaki_time_now_monotonic_us();
		pthread_mutex_unlock(&r->mutex);
	}
}

/* ------------------------------------------------------------------------------------------
 * The render thread
 * ------------------------------------------------------------------------------------------ */

static bool has_requests_locked(struct chiaki_renderer_t *r)
{
	return r->stop || r->resize_pending || r->params_pending || r->mode_pending || r->work_pending;
}

static void abs_time_from_monotonic(uint64_t target_us, struct timespec *out)
{
	uint64_t now_mono = chiaki_time_now_monotonic_us();
	uint64_t delta_us = target_us > now_mono ? target_us - now_mono : 0;
	struct timespec now;
	clock_gettime(CLOCK_REALTIME, &now);
	uint64_t ns = (uint64_t)now.tv_nsec + (delta_us % 1000000) * 1000;
	out->tv_sec = now.tv_sec + (time_t)(delta_us / 1000000) + (time_t)(ns / 1000000000);
	out->tv_nsec = (long)(ns % 1000000000);
}

static void *render_thread_func(void *arg)
{
	struct chiaki_renderer_t *r = arg;

	ensure_swapchain(r);
	if(r->core.params.vulkan_deferred_swap)
		swap_thread_start(r);

	pthread_mutex_lock(&r->mutex);
	while(1)
	{
		while(!has_requests_locked(r))
		{
			if(r->next_wake_us)
			{
				if(chiaki_time_now_monotonic_us() >= r->next_wake_us)
					break;
				struct timespec ts;
				abs_time_from_monotonic(r->next_wake_us, &ts);
				pthread_cond_timedwait(&r->cond, &r->mutex, &ts);
			}
			else
				pthread_cond_wait(&r->cond, &r->mutex);
		}
		if(r->stop)
			break;

		bool resize = r->resize_pending;
		uint32_t w = r->width_px, h = r->height_px;
		r->resize_pending = false;
		bool params_changed = r->params_pending;
		ChiakiRenderParams params = r->params_next;
		r->params_pending = false;
		bool mode_changed = r->mode_pending;
		ChiakiRenderMode mode = r->mode_next;
		r->mode_pending = false;
		AVFrame *incoming = r->direct_pending;
		uint64_t arrival_us = r->direct_pending_arrival_us;
		r->direct_pending = NULL;
		r->work_pending = false;
		pthread_mutex_unlock(&r->mutex);

		if(params_changed)
		{
			const bool vsync_changed = params.vsync_enabled != r->core.params.vsync_enabled;
			const bool deferred_changed = params.vulkan_deferred_swap != r->core.params.vulkan_deferred_swap;
			chiaki_render_core_set_params(&r->core, &params);
			if(deferred_changed)
			{
				if(params.vulkan_deferred_swap)
					swap_thread_start(r);
				else
					swap_thread_stop(r);
			}
			if(vsync_changed)
			{
				r->swapchain_recreate_pending = true;
				resize = true;
				w = r->width_px;
				h = r->height_px;
			}
		}
		if(mode_changed)
			r->core.mode = mode;

		bool had_swapchain = r->vk.swapchain != NULL && !r->swapchain_recreate_pending;
		ensure_swapchain(r);
		if(resize || (!had_swapchain && r->vk.swapchain))
		{
			pthread_mutex_lock(&r->mutex);
			w = r->width_px;
			h = r->height_px;
			pthread_mutex_unlock(&r->mutex);
			resize_swapchain(r, w, h);
		}

		if(r->direct)
			render_cycle_direct(r, incoming, arrival_us);
		else
			render_cycle_fifo(r);

		pthread_mutex_lock(&r->mutex);
	}
	pthread_mutex_unlock(&r->mutex);

	swap_thread_stop(r);
	return NULL;
}

bool chiaki_render_thread_start(struct chiaki_renderer_t *r)
{
	if(pthread_create(&r->thread, NULL, render_thread_func, r) != 0)
		return false;
	r->thread_started = true;
	return true;
}

void chiaki_render_thread_stop(struct chiaki_renderer_t *r)
{
	if(!r->thread_started)
		return;
	pthread_mutex_lock(&r->mutex);
	r->stop = true;
	pthread_cond_broadcast(&r->cond);
	pthread_mutex_unlock(&r->mutex);
	pthread_join(r->thread, NULL);
	r->thread_started = false;
}
