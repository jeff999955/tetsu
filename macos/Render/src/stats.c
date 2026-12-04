/*
 * Statistics of the native renderer (ChiakiRenderStats).
 *
 * The values are for the last complete one-second window, like the dropped frames counter of
 * the old stream overlay (it was reset every second):
 * - render_fps: presented frames in the window;
 * - present_latency_ms: mean time from submit to the end of the swap;
 * - decode_to_present_ms: mean time from chiaki_renderer_present_frame() to the end of the
 *   swap of that frame (the API has no decoder timestamp, so it starts at present_frame);
 * - frames_lost: the sum of the frames_lost arguments of present_frame;
 * - frames_dropped: frames that the renderer dropped (replaced, discarded or not mappable).
 * The old overlay showed frames_lost + frames_dropped as "dropped frames".
 */

#include "render_internal.h"

#include <chiaki/time.h>

#include <string.h>

#define WINDOW_US 1000000ULL

void chiaki_render_stats_init(ChiakiRenderStatsState *s)
{
	memset(s, 0, sizeof(*s));
	pthread_mutex_init(&s->mutex, NULL);
	s->window_start_us = chiaki_time_now_monotonic_us();
}

void chiaki_render_stats_fini(ChiakiRenderStatsState *s)
{
	pthread_mutex_destroy(&s->mutex);
}

/* mutex held */
static void roll_window_locked(ChiakiRenderStatsState *s, uint64_t now_us)
{
	if(now_us < s->window_start_us + WINDOW_US)
		return;
	uint64_t elapsed_us = now_us - s->window_start_us;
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

void chiaki_render_stats_add_lost(ChiakiRenderStatsState *s, int32_t frames_lost)
{
	if(frames_lost <= 0)
		return;
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, chiaki_time_now_monotonic_us());
	s->frames_lost += frames_lost;
	pthread_mutex_unlock(&s->mutex);
}

void chiaki_render_stats_add_dropped(ChiakiRenderStatsState *s, int32_t frames_dropped)
{
	if(frames_dropped <= 0)
		return;
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, chiaki_time_now_monotonic_us());
	s->frames_dropped += frames_dropped;
	pthread_mutex_unlock(&s->mutex);
}

void chiaki_render_stats_add_present(ChiakiRenderStatsState *s, uint64_t submit_begin_us,
	uint64_t swap_end_us, uint64_t arrival_us)
{
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, swap_end_us);
	s->presents++;
	if(swap_end_us >= submit_begin_us)
		s->present_latency_sum_ms += (double)(swap_end_us - submit_begin_us) / 1000.0;
	if(arrival_us && swap_end_us >= arrival_us)
	{
		s->decode_to_present_sum_ms += (double)(swap_end_us - arrival_us) / 1000.0;
		s->decode_to_present_samples++;
	}
	pthread_mutex_unlock(&s->mutex);
}

void chiaki_render_stats_get(ChiakiRenderStatsState *s, ChiakiRenderStats *out)
{
	pthread_mutex_lock(&s->mutex);
	roll_window_locked(s, chiaki_time_now_monotonic_us());
	*out = s->last;
	pthread_mutex_unlock(&s->mutex);
}
