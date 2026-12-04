/*
 * Frame intake of the native renderer.
 *
 * Two paths, chosen at create by direct_frame_mapping (ChiakiRenderParams):
 * - direct: one slot holds the newest frame. The render thread maps it into its own textures
 *   and draws it. A newer frame replaces a waiting one (counted as dropped).
 * - FIFO: frames go into a libplacebo pl_queue with timestamps. The render thread asks the
 *   FIFO for the frames of each vsync (pl_queue_update), which allows a frame mixer. When the
 *   FIFO holds CHIAKI_RENDER_FIFO_DEPTH_LIMIT frames, the newest frame waits in a pending slot.
 *   A timestamp that goes back (a new stream, a recovered frame) resets the FIFO. The render
 *   thread does the reset, because it frees the frames that a render may still draw.
 */

#include "render_internal.h"

#include <chiaki/time.h>

#include <libavutil/hwcontext.h>
#include <libavutil/pixdesc.h>

#include <stdlib.h>
#include <string.h>

static void source_free(ChiakiRenderSource *src)
{
	if(!src)
		return;
	av_frame_free(&src->frame);
	free(src);
}

static bool frame_has_planes(const AVFrame *frame)
{
	if(!frame)
		return false;
	if(frame->hw_frames_ctx)
		return true;
	int planes = av_pix_fmt_count_planes((enum AVPixelFormat)frame->format);
	return frame->data[0] && planes > 0;
}

bool chiaki_render_prepare_frame(struct chiaki_renderer_t *r, AVFrame **frame)
{
	AVFrame *f = *frame;
	if(!f || f->format == AV_PIX_FMT_NONE)
	{
		av_frame_free(frame);
		return false;
	}
	if(!f->hw_frames_ctx)
	{
		if(frame_has_planes(f))
			return true;
		av_frame_free(frame);
		return false;
	}

	/* Zero copy: libplacebo maps Vulkan frames directly. It cannot map VideoToolbox frames,
	 * so those (and every hardware frame after a failed zero-copy map) are copied to a
	 * software frame (NV12 or P010) here, on the decoder's thread. */
	if(f->format == AV_PIX_FMT_VULKAN && !atomic_load(&r->zero_copy_disabled))
		return true;

	AVFrame *sw = av_frame_alloc();
	if(!sw)
	{
		av_frame_free(frame);
		return false;
	}
	if(av_hwframe_transfer_data(sw, f, 0) < 0)
	{
		const char *name = av_get_pix_fmt_name((enum AVPixelFormat)f->format);
		CHIAKI_LOGW(r->log, "Renderer: failed to transfer a hardware frame (%s)", name ? name : "unknown");
		av_frame_free(&sw);
		av_frame_free(frame);
		return false;
	}
	av_frame_copy_props(sw, f);
	av_frame_free(frame);
	*frame = sw;
	if(frame_has_planes(sw))
		return true;
	av_frame_free(frame);
	return false;
}

static void note_map_failure(struct chiaki_renderer_t *r, const AVFrame *frame)
{
	CHIAKI_LOGW(r->log, "Renderer: failed to map a frame to libplacebo");
	if(frame && frame->hw_frames_ctx && !atomic_exchange(&r->zero_copy_disabled, true))
		CHIAKI_LOGI(r->log, "Renderer: mapping failed, using frames without zero copy from now on");
}

bool chiaki_render_map_direct(struct chiaki_renderer_t *r, pl_gpu gpu, pl_tex *tex, AVFrame *frame,
	struct pl_frame *out)
{
	struct pl_avframe_params params = {
		.frame = frame,
		.tex = tex,
	};
	if(!pl_map_avframe_ex(gpu, out, &params))
	{
		note_map_failure(r, frame);
		pl_unmap_avframe(gpu, out);
		memset(out, 0, sizeof(*out));
		return false;
	}
	if(out->num_planes <= 0)
	{
		CHIAKI_LOGI(r->log, "Renderer: mapped frame contains no planes, dropping");
		pl_unmap_avframe(gpu, out);
		memset(out, 0, sizeof(*out));
		return false;
	}
	return true;
}

/* pl_source_frame callbacks of the FIFO */

static bool map_frame(pl_gpu gpu, pl_tex *tex, const struct pl_source_frame *src, struct pl_frame *out_frame)
{
	ChiakiRenderSource *s = src->frame_data;
	struct pl_avframe_params params = {
		.frame = s->frame,
		.tex = tex,
	};
	if(!pl_map_avframe_ex(gpu, out_frame, &params))
	{
		note_map_failure(s->renderer, s->frame);
		chiaki_render_stats_add_dropped(&s->renderer->stats, 1);
		source_free(s);
		return false;
	}
	if(out_frame->num_planes <= 0)
	{
		CHIAKI_LOGI(s->renderer->log, "Renderer: mapped frame contains no planes, dropping");
		pl_unmap_avframe(gpu, out_frame);
		chiaki_render_stats_add_dropped(&s->renderer->stats, 1);
		source_free(s);
		return false;
	}
	return true;
}

static void unmap_frame(pl_gpu gpu, struct pl_frame *frame, const struct pl_source_frame *src)
{
	pl_unmap_avframe(gpu, frame);
	source_free(src->frame_data);
}

static void discard_frame(const struct pl_source_frame *src)
{
	ChiakiRenderSource *s = src->frame_data;
	CHIAKI_LOGV(s->renderer->log, "Renderer: dropped frame with PTS %f", src->pts);
	chiaki_render_stats_add_dropped(&s->renderer->stats, 1);
	source_free(s);
}

/* FIFO helpers. Renderer mutex held. */

static void fifo_drop_pending_locked(struct chiaki_renderer_t *r, bool count_dropped)
{
	if(!r->fifo_pending)
		return;
	av_frame_free(&r->fifo_pending);
	if(count_dropped)
		chiaki_render_stats_add_dropped(&r->stats, 1);
}

static void fifo_store_pending_locked(struct chiaki_renderer_t *r, AVFrame *frame, double pts,
	float duration, uint64_t arrival_us)
{
	/* One slot: the newest frame wins, an older waiting frame is dropped */
	fifo_drop_pending_locked(r, true);
	r->fifo_pending = frame;
	r->fifo_pending_pts = pts;
	r->fifo_pending_duration = duration;
	r->fifo_pending_arrival_us = arrival_us;
}

static void fifo_push_locked(struct chiaki_renderer_t *r, AVFrame *frame, double pts, float duration,
	uint64_t arrival_us)
{
	ChiakiRenderSource *s = calloc(1, sizeof(*s));
	if(!s)
	{
		av_frame_free(&frame);
		chiaki_render_stats_add_dropped(&r->stats, 1);
		return;
	}
	s->frame = frame;
	s->renderer = r;
	s->arrival_us = arrival_us;

	double rel_pts = pts - r->fifo_pts_origin;
	struct pl_source_frame src = {
		.pts = rel_pts,
		.duration = duration,
		/* allow soft-disabling deinterlacing at the source frame level */
		.first_field = atomic_load(&r->deinterlace) ? pl_field_from_avframe(frame) : PL_FIELD_NONE,
		.frame_data = s,
		.map = map_frame,
		.unmap = unmap_frame,
		.discard = discard_frame,
	};
	pl_queue_push(r->fifo, &src);

	r->fifo_arrivals[r->fifo_arrivals_next].pts = rel_pts;
	r->fifo_arrivals[r->fifo_arrivals_next].arrival_us = arrival_us;
	r->fifo_arrivals_next = (r->fifo_arrivals_next + 1) % (sizeof(r->fifo_arrivals) / sizeof(r->fifo_arrivals[0]));

	if(!r->playback_started)
	{
		uint64_t now_us = chiaki_time_now_monotonic_us();
		uint64_t pts_us = rel_pts > 0.0 ? (uint64_t)(rel_pts * 1000000.0) : 0;
		r->ts_start_us = pts_us < now_us ? now_us - pts_us : 0;
		r->playback_started = true;
	}
}

uint64_t chiaki_render_fifo_arrival_locked(struct chiaki_renderer_t *r, double target_pts)
{
	/* The frame on screen at target_pts is the newest frame with pts <= target_pts */
	int best = -1;
	for(int i = 0; i < (int)(sizeof(r->fifo_arrivals) / sizeof(r->fifo_arrivals[0])); i++)
	{
		if(!r->fifo_arrivals[i].arrival_us || r->fifo_arrivals[i].pts > target_pts + 1e-3)
			continue;
		if(best < 0 || r->fifo_arrivals[i].pts > r->fifo_arrivals[best].pts)
			best = i;
	}
	if(best < 0)
		return 0;
	uint64_t arrival_us = r->fifo_arrivals[best].arrival_us;
	/* count each frame once, not each redraw of it */
	r->fifo_arrivals[best].arrival_us = 0;
	return arrival_us;
}

void chiaki_render_fifo_service_locked(struct chiaki_renderer_t *r)
{
	if(r->fifo_reset_pending)
	{
		pl_queue_reset(r->fifo);
		r->fifo_has_frames = false;
		r->renderer_flush_pending = true;
		memset(r->fifo_arrivals, 0, sizeof(r->fifo_arrivals));
		bool keep_timeline = r->fifo_reset_keep_timeline && r->fifo_pts_origin >= 0.0 && r->playback_started;
		if(!keep_timeline)
		{
			r->fifo_pts_origin = -1.0;
			r->playback_started = false;
			r->ts_start_us = 0;
		}
		r->fifo_reset_pending = false;
		r->fifo_reset_keep_timeline = false;
		CHIAKI_LOGI(r->log, "Renderer: frame FIFO reset, keep_timeline=%d", keep_timeline ? 1 : 0);
	}

	if(!r->fifo_pending)
		return;
	if(r->fifo_pts_origin < 0.0)
		r->fifo_pts_origin = r->fifo_pending_pts;
	if(r->fifo_pending_pts + 1e-6 < r->fifo_pts_origin)
	{
		/* older than the timeline: it can never be shown */
		fifo_drop_pending_locked(r, true);
		return;
	}
	if(pl_queue_num_frames(r->fifo) >= CHIAKI_RENDER_FIFO_DEPTH_LIMIT)
		return;
	AVFrame *frame = r->fifo_pending;
	r->fifo_pending = NULL;
	fifo_push_locked(r, frame, r->fifo_pending_pts, r->fifo_pending_duration, r->fifo_pending_arrival_us);
}

bool chiaki_render_intake(struct chiaki_renderer_t *r, ChiakiFfmpegFrame frame, uint64_t arrival_us)
{
	if(!frame.frame)
		return false;
	if(!chiaki_render_prepare_frame(r, &frame.frame))
	{
		chiaki_render_stats_add_dropped(&r->stats, 1);
		return false;
	}

	pthread_mutex_lock(&r->mutex);
	if(r->stop)
	{
		pthread_mutex_unlock(&r->mutex);
		av_frame_free(&frame.frame);
		return false;
	}
	if(frame.duration > 0.0)
		r->source_frame_interval_s = frame.duration;

	if(r->direct)
	{
		if(r->direct_pending)
		{
			av_frame_free(&r->direct_pending);
			chiaki_render_stats_add_dropped(&r->stats, 1);
		}
		r->direct_pending = frame.frame;
		r->direct_pending_arrival_us = arrival_us;
		r->work_pending = true;
		pthread_cond_signal(&r->cond);
		pthread_mutex_unlock(&r->mutex);
		return true;
	}

	if(frame.recovered)
	{
		/* A recovered frame may be older than what the FIFO plays now: reset the FIFO but keep
		 * the timeline, and show the frame next */
		double current_pts = r->fifo_pts_origin;
		if(r->fifo_pts_origin >= 0.0 && r->playback_started && r->ts_start_us)
			current_pts += (double)(chiaki_time_now_monotonic_us() - r->ts_start_us) / 1000000.0;
		bool need_reset = r->fifo_pts_origin < 0.0 || frame.pts + 1e-6 < current_pts;
		fifo_store_pending_locked(r, frame.frame, frame.pts, (float)frame.duration, arrival_us);
		if(need_reset && !r->fifo_reset_pending)
		{
			r->fifo_reset_pending = true;
			r->fifo_reset_keep_timeline = true;
		}
	}
	else if(r->fifo_pts_origin < 0.0 || frame.pts + 1e-6 < r->fifo_pts_origin || r->fifo_reset_pending)
	{
		/* Rollback (or the first frame): the timeline restarts at this frame. Waiting frames
		 * are from the old timeline. */
		if(r->fifo_pts_origin >= 0.0 && frame.pts + 1e-6 < r->fifo_pts_origin)
			CHIAKI_LOGI(r->log, "Renderer: PTS rollback from origin %f to %f", r->fifo_pts_origin, frame.pts);
		fifo_drop_pending_locked(r, false);
		r->fifo_pending = frame.frame;
		r->fifo_pending_pts = frame.pts;
		r->fifo_pending_duration = (float)frame.duration;
		r->fifo_pending_arrival_us = arrival_us;
		if(!r->fifo_reset_pending)
		{
			r->fifo_reset_pending = true;
			r->fifo_reset_keep_timeline = false;
		}
	}
	else
	{
		/* A waiting frame is older: it goes first if the FIFO has room */
		if(r->fifo_pending && pl_queue_num_frames(r->fifo) < CHIAKI_RENDER_FIFO_DEPTH_LIMIT)
		{
			AVFrame *pending = r->fifo_pending;
			r->fifo_pending = NULL;
			if(r->fifo_pending_pts + 1e-6 < frame.pts)
				fifo_push_locked(r, pending, r->fifo_pending_pts, r->fifo_pending_duration, r->fifo_pending_arrival_us);
			else
			{
				av_frame_free(&pending);
				chiaki_render_stats_add_dropped(&r->stats, 1);
			}
		}
		if(!r->fifo_pending && pl_queue_num_frames(r->fifo) < CHIAKI_RENDER_FIFO_DEPTH_LIMIT)
			fifo_push_locked(r, frame.frame, frame.pts, (float)frame.duration, arrival_us);
		else
			fifo_store_pending_locked(r, frame.frame, frame.pts, (float)frame.duration, arrival_us);
	}

	r->work_pending = true;
	pthread_cond_signal(&r->cond);
	pthread_mutex_unlock(&r->mutex);
	return true;
}

void chiaki_render_frames_clear_locked(struct chiaki_renderer_t *r)
{
	if(r->direct_pending)
		av_frame_free(&r->direct_pending);
	fifo_drop_pending_locked(r, false);
	if(r->fifo)
		pl_queue_reset(r->fifo);
	r->fifo_has_frames = false;
	r->fifo_pts_origin = -1.0;
	r->playback_started = false;
	r->ts_start_us = 0;
	r->fifo_reset_pending = false;
	r->fifo_reset_keep_timeline = false;
	memset(r->fifo_arrivals, 0, sizeof(r->fifo_arrivals));
}
