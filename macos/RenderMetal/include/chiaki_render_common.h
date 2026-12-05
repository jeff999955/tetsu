/*
 * Types that both renderers of the macOS app share (contract CON-403 of
 * docs/native-video/README.md): the placebo renderer (macos/Render/include/chiaki_render.h)
 * and the Metal renderer (chiaki_metal_render.h).
 */

#ifndef CHIAKI_RENDER_COMMON_H
#define CHIAKI_RENDER_COMMON_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum chiaki_render_mode_t
{
	CHIAKI_RENDER_MODE_NORMAL = 0, /* keep the aspect ratio, fit inside the view */
	CHIAKI_RENDER_MODE_ZOOM = 1,   /* keep the aspect ratio, fill the view and crop */
	CHIAKI_RENDER_MODE_STRETCH = 2 /* fill the view, ignore the aspect ratio */
} ChiakiRenderMode;

/*
 * Values of the last complete one-second window. frames_lost is the sum of the frames_lost
 * values of the presented frames; frames_dropped counts the frames that the renderer dropped.
 * The old stream overlay showed their sum as "dropped frames". decode_to_present_ms starts
 * at the present_frame call.
 */
typedef struct chiaki_render_stats_t
{
	double render_fps, present_latency_ms, decode_to_present_ms;
	int32_t frames_lost, frames_dropped;
} ChiakiRenderStats;

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_RENDER_COMMON_H */
