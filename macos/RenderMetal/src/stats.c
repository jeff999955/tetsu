/*
 * Statistics of the Metal renderer (ChiakiRenderStats), as in the libplacebo renderer
 * (macos/Render/src/stats.c). The values are for the last complete one-second window:
 * - render_fps: presented frames in the window;
 * - present_latency_ms: mean time from the commit of the command buffer to the moment the
 *   frame was on screen (MTLDrawable.presentedTime);
 * - decode_to_present_ms: mean time from chiaki_mtl_renderer_present_frame() to on screen,
 *   once per frame (redraws do not count);
 * - frames_lost: the sum of the frames_lost values of the frames given to present_frame;
 * - frames_dropped: frames that did not reach the screen: replaced while pending, not
 *   mappable, no drawable, or not presented by the system (presentedTime 0).
 *
 * Every function takes the time (chiaki_mtl_now_us), so the test can drive the clock.
 */

#include "metal_render_internal.h"

#include <string.h>
#include <time.h>

#define WINDOW_US 1000000ULL

uint64_t chiaki_mtl_now_us(void)
{
	/* The clock of CACurrentMediaTime() and of MTLDrawable.presentedTime */
	return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000;
}

void chiaki_mtl_stats_init(ChiakiMtlStats *s, uint64_t now_us)
{
	memset(s, 0, sizeof(*s));
	pthread_mutex_init(&s->mutex, NULL);
	s->window_start_us = now_us;
}

void chiaki_mtl_stats_fini(ChiakiMtlStats *s)
{
	pthread_mutex_destroy(&s->mutex);
}

/* mutex held */
static void roll_window_locked(ChiakiMtlStats *s, uint64_t now_us)
{
	if(now_us < s->window_start_us + WINDOW_US)
		return;
	const uint64_t elapsed_us = now_us - s->window_start_us;
	if(elapsed_us >= 2 * WINDOW_US)
	{
		/* a whole window without events */
		memset(&s->last, 0, sizeof(s->last));
	}
	else
	{
		s->last.render_fps = (double)s->presents * 1000000.0 / (double)elapsed_us;
		s->last.present_latency_ms = s->presents ? s->present_latency_sum_ms / s->presents : 0.0;
		s->last.decode_to_present_ms = s->decode_to_present_samples
			? s->decode_to_present_sum_ms / s->decode_to_present_samples : 0.0;
		s->last.frames_lost = s->frames_lost;
		s->last.frames_dropped = s->frames_dropped;
	}
	s->window_start_us = now_us;
	s->presents = 0;
	s->present_latency_sum_ms = 0.0;
	s->decode_to_present_sum_ms = 0.0;
	s->decode_to_present_samples = 0;
	s->frames_lost = 0;
	s->frames_dropped = 0;
}

void chiaki_mtl_stats_add_lost(ChiakiMtlStats *s, uint64_t now_us, int32_t frames_lost)
{
	if(frames_lost <= 0)
		return;
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, now_us);
	s->frames_lost += frames_lost;
	pthread_mutex_unlock(&s->mutex);
}

void chiaki_mtl_stats_add_dropped(ChiakiMtlStats *s, uint64_t now_us, int32_t frames_dropped)
{
	if(frames_dropped <= 0)
		return;
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, now_us);
	s->frames_dropped += frames_dropped;
	pthread_mutex_unlock(&s->mutex);
}

void chiaki_mtl_stats_add_present(ChiakiMtlStats *s, uint64_t submit_us, uint64_t presented_us, uint64_t arrival_us)
{
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, presented_us);
	s->presents++;
	if(presented_us >= submit_us)
		s->present_latency_sum_ms += (double)(presented_us - submit_us) / 1000.0;
	if(arrival_us && presented_us >= arrival_us)
	{
		s->decode_to_present_sum_ms += (double)(presented_us - arrival_us) / 1000.0;
		s->decode_to_present_samples++;
	}
	pthread_mutex_unlock(&s->mutex);
}

void chiaki_mtl_stats_get(ChiakiMtlStats *s, uint64_t now_us, ChiakiRenderStats *out)
{
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, now_us);
	*out = s->last;
	pthread_mutex_unlock(&s->mutex);
}
