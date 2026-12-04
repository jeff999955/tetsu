/*
 * Internal header of CChiakiRender. It is not part of the public API (include/chiaki_render.h)
 * and it is not in the Swift module map. The C files in src/ and the offscreen test use it.
 *
 * Threads:
 * - ChiakiRenderCore and ChiakiRenderVk belong to the render thread. Only the render thread
 *   calls libplacebo, pl_options and swapchain functions (except pl_queue_push, which the
 *   frame intake calls under the renderer mutex; pl_queue is internally synchronized).
 * - The fields of ChiakiRenderer that are marked "mutex" are shared. Lock r->mutex to use them.
 */

#ifndef CHIAKI_RENDER_INTERNAL_H
#define CHIAKI_RENDER_INTERNAL_H

#define VK_USE_PLATFORM_METAL_EXT 1

#include <chiaki_render.h>

#include <libplacebo/log.h>
#include <libplacebo/cache.h>
#include <libplacebo/renderer.h>
#include <libplacebo/options.h>
#include <libplacebo/shaders/custom.h>
#include <libplacebo/utils/frame_queue.h>
#include <libplacebo/vulkan.h>

#define PL_LIBAV_IMPLEMENTATION 0
#include <libplacebo/utils/libav.h>

#include <pthread.h>
#include <stdatomic.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Frames in the libplacebo frame FIFO (pl_queue) before new frames wait in the pending slot. Two is the
 * minimum that libplacebo needs to advance past a displayed frame. */
#define CHIAKI_RENDER_FIFO_DEPTH_LIMIT 2
/* Target time safety margin: the target is a little before the next vsync. */
#define CHIAKI_RENDER_PTS_STALE_MARGIN_S 0.0005
/* Textures that the direct (bypass) path maps a frame into. */
#define CHIAKI_RENDER_DIRECT_TEX_COUNT 8
/* An FSRCNNX hook is used from this upscale factor; below it FSR is used. */
#define CHIAKI_RENDER_SPATIAL_UPSCALE_THRESHOLD 1.2f

/* Index values of the enum fields of ChiakiRenderParams (see chiaki_render.h). */
enum
{
	CHIAKI_RENDER_PRESET_FAST = 0,
	CHIAKI_RENDER_PRESET_DEFAULT = 1,
	CHIAKI_RENDER_PRESET_HIGH_QUALITY = 2,
	CHIAKI_RENDER_PRESET_HIGH_QUALITY_SPATIAL = 3,
	CHIAKI_RENDER_PRESET_HIGH_QUALITY_ADVANCED_SPATIAL = 4,
	CHIAKI_RENDER_PRESET_CUSTOM = 5
};

enum
{
	CHIAKI_RENDER_UPSCALER_FSR = 11,
	CHIAKI_RENDER_UPSCALER_FSRCNNX8 = 12,
	CHIAKI_RENDER_UPSCALER_FSRCNNX16 = 13
};

/* ------------------------------------------------------------------------------------------
 * Vulkan objects (vulkan.c)
 * ------------------------------------------------------------------------------------------ */

typedef struct chiaki_render_vk_t
{
	pl_vk_inst inst;
	pl_vulkan vulkan;
	VkSurfaceKHR surface;
	PFN_vkCreateMetalSurfaceEXT create_metal_surface;
	PFN_vkDestroySurfaceKHR destroy_surface;
	pl_swapchain swapchain;
	bool swapchain_vsync;   /* the swapchain was made with FIFO */
	int swapchain_w;
	int swapchain_h;
} ChiakiRenderVk;

/* Creates the instance and the device. With metal_layer NULL, the device is headless (no
 * surface, no swapchain): the offscreen test uses that. */
bool chiaki_render_vk_init(ChiakiRenderVk *vk, pl_log log, ChiakiLog *clog, void *metal_layer);
/* Creates the swapchain. vsync selects FIFO, else IMMEDIATE (FIFO if IMMEDIATE fails). */
bool chiaki_render_vk_create_swapchain(ChiakiRenderVk *vk, ChiakiLog *log, bool vsync);
void chiaki_render_vk_destroy_swapchain(ChiakiRenderVk *vk);
/* Resizes the swapchain. w and h get the real size. */
bool chiaki_render_vk_resize_swapchain(ChiakiRenderVk *vk, int *w, int *h);
/* Destroys the swapchain, the surface, the device and the instance. */
void chiaki_render_vk_fini(ChiakiRenderVk *vk);

/* ------------------------------------------------------------------------------------------
 * GPU-side render state (params.c, render.c). Render thread only.
 * ------------------------------------------------------------------------------------------ */

typedef struct chiaki_render_core_t
{
	ChiakiLog *log;
	pl_log pl_log;
	pl_gpu gpu;
	pl_renderer renderer;
	pl_cache cache;
	pl_options opts;              /* the custom preset's options */
	bool opts_dirty;              /* rebuild opts from params before the next custom render */
	const struct pl_hook *fsr_hook;
	const struct pl_hook *fsrcnnx8_hook;
	const struct pl_hook *fsrcnnx16_hook;
	ChiakiRenderParams params;    /* the render thread's copy */
	ChiakiRenderMode mode;
	bool stream_active;           /* apply the display_target_* fields */
} ChiakiRenderCore;

/* Makes the renderer, the cache and the options, and loads the hooks from shader_dir. */
bool chiaki_render_core_init(ChiakiRenderCore *core, ChiakiLog *log, pl_log pl_log, pl_gpu gpu,
	const char *shader_dir, const ChiakiRenderParams *params);
void chiaki_render_core_fini(ChiakiRenderCore *core);
/* Stores new params. The custom options are rebuilt before the next render. */
void chiaki_render_core_set_params(ChiakiRenderCore *core, const ChiakiRenderParams *params);

/* params.c */
pl_log chiaki_render_pl_log_create(ChiakiLog *log);
/* The defaults of chiaki_render.h (the defaults of gui/src/settings.cpp). */
void chiaki_render_params_init_default(ChiakiRenderParams *p);
const struct pl_filter_config *chiaki_render_frame_mixer_config(const ChiakiRenderParams *params);
/* Fills out with the preset's params (or the custom options), and sets the frame mixer. */
void chiaki_render_core_build_params(ChiakiRenderCore *core, bool direct, struct pl_render_params *out);
const struct pl_hook *chiaki_render_select_spatial_hook(const ChiakiRenderCore *core, float upscale_factor);
/* The swapchain colour space hint for the frame in hint_frame (may be NULL). */
void chiaki_render_color_hint(const ChiakiRenderCore *core, const struct pl_frame *hint_frame,
	const struct pl_color_space *swapchain_csp, struct pl_color_space *out);
/* Applies the display_target_* fields to the target frame. */
void chiaki_render_apply_display_target(const ChiakiRenderCore *core,
	const struct pl_color_space *swapchain_csp, struct pl_frame *target);

/* render.c: draws mix (or the single frame in direct mode) into target, with the params, the
 * render mode crop and the spatial hook. The offscreen test calls it too. */
bool chiaki_render_core_draw(ChiakiRenderCore *core, const struct pl_frame_mix *mix, bool direct,
	struct pl_frame *target, bool target_has_alpha);

/* ------------------------------------------------------------------------------------------
 * Frame intake (frames.c)
 * ------------------------------------------------------------------------------------------ */

/* Data of one frame in the libplacebo frame FIFO (pl_queue) (pl_source_frame.frame_data). */
typedef struct chiaki_render_source_t
{
	AVFrame *frame;
	struct chiaki_renderer_t *renderer;
	uint64_t arrival_us;
} ChiakiRenderSource;

/* Prepares a decoded frame for libplacebo on the caller's thread: a Vulkan frame stays as it
 * is (zero copy), any other hardware frame (VideoToolbox) is copied to a software frame.
 * Returns false and frees the frame if it cannot be used. */
bool chiaki_render_prepare_frame(struct chiaki_renderer_t *r, AVFrame **frame);
/* Maps a frame for the direct path into the textures tex[CHIAKI_RENDER_DIRECT_TEX_COUNT]. */
bool chiaki_render_map_direct(struct chiaki_renderer_t *r, pl_gpu gpu, pl_tex *tex, AVFrame *frame,
	struct pl_frame *out);
/* Frame intake: direct slot or libplacebo frame FIFO (pl_queue). Takes ownership of frame. */
bool chiaki_render_intake(struct chiaki_renderer_t *r, ChiakiFfmpegFrame frame, uint64_t arrival_us);
/* Render thread, renderer mutex held: does a pending FIFO reset and moves the pending frame
 * into the FIFO if it has room. */
void chiaki_render_fifo_service_locked(struct chiaki_renderer_t *r);
/* Arrival time of the FIFO frame on screen at target_pts (relative to the origin), once per
 * frame; 0 if unknown or already counted. Renderer mutex held. */
uint64_t chiaki_render_fifo_arrival_locked(struct chiaki_renderer_t *r, double target_pts);
/* Frees every waiting frame and resets the FIFO. Render thread only, renderer mutex held. */
void chiaki_render_frames_clear_locked(struct chiaki_renderer_t *r);

/* ------------------------------------------------------------------------------------------
 * Statistics (stats.c)
 * ------------------------------------------------------------------------------------------ */

typedef struct chiaki_render_stats_state_t
{
	pthread_mutex_t mutex;
	uint64_t window_start_us;
	/* current one-second window */
	uint32_t presents;
	double present_latency_sum_ms;
	double decode_to_present_sum_ms;
	uint32_t decode_to_present_samples;
	int32_t frames_lost;
	int32_t frames_dropped;
	/* last complete window */
	ChiakiRenderStats last;
} ChiakiRenderStatsState;

void chiaki_render_stats_init(ChiakiRenderStatsState *s);
void chiaki_render_stats_fini(ChiakiRenderStatsState *s);
void chiaki_render_stats_add_lost(ChiakiRenderStatsState *s, int32_t frames_lost);
void chiaki_render_stats_add_dropped(ChiakiRenderStatsState *s, int32_t frames_dropped);
/* One presented frame. arrival_us is 0 if unknown. */
void chiaki_render_stats_add_present(ChiakiRenderStatsState *s, uint64_t submit_begin_us,
	uint64_t swap_end_us, uint64_t arrival_us);
void chiaki_render_stats_get(ChiakiRenderStatsState *s, ChiakiRenderStats *out);

/* ------------------------------------------------------------------------------------------
 * The renderer
 * ------------------------------------------------------------------------------------------ */

struct chiaki_renderer_t
{
	ChiakiLog *log;
	char *shader_dir;
	void *metal_layer;
	pl_log pl_log;
	ChiakiRenderVk vk;
	ChiakiRenderCore core;
	ChiakiRenderStatsState stats;

	/* Fixed at create: direct_frame_mapping bypasses the frame FIFO (as in the old frontend, a
	 * change takes effect on the next create). */
	bool direct;
	atomic_bool zero_copy_disabled;
	atomic_bool deinterlace;      /* mark FIFO frames as interlaced (render thread sets it) */

	pthread_t thread;
	bool thread_started;
	pthread_mutex_t mutex;
	pthread_cond_t cond;

	/* mutex: requests to the render thread */
	bool stop;
	bool resize_pending;
	uint32_t width_px;
	uint32_t height_px;
	bool params_pending;
	ChiakiRenderParams params_next;
	bool mode_pending;
	ChiakiRenderMode mode_next;
	bool work_pending;            /* a frame arrived */
	double source_frame_interval_s;

	/* mutex: direct path */
	AVFrame *direct_pending;
	uint64_t direct_pending_arrival_us;

	/* mutex: frame FIFO path */
	pl_queue fifo;
	double fifo_pts_origin;       /* below 0: not set */
	bool playback_started;
	uint64_t ts_start_us;
	bool fifo_reset_pending;
	bool fifo_reset_keep_timeline;
	AVFrame *fifo_pending;        /* newest frame that waits for room in the FIFO */
	double fifo_pending_pts;
	float fifo_pending_duration;
	uint64_t fifo_pending_arrival_us;
	/* arrival times of the frames in the FIFO, for decode_to_present_ms */
	struct { double pts; uint64_t arrival_us; } fifo_arrivals[16];
	unsigned fifo_arrivals_next;

	/* render thread only */
	pl_tex direct_tex[CHIAKI_RENDER_DIRECT_TEX_COUNT];
	struct pl_frame direct_frame;
	bool direct_frame_valid;
	uint64_t direct_frame_arrival_us;
	bool fifo_has_frames;         /* the FIFO gave frames at least once since the last reset */
	bool renderer_flush_pending;  /* flush the renderer cache after a FIFO reset */
	bool swapchain_recreate_pending;
	unsigned start_frame_failures;
	/* refresh interval, measured from swap intervals of a vsync (FIFO) swapchain; 60 Hz else */
	atomic_int_fast64_t refresh_interval_us;
	uint64_t last_swap_us;
	uint64_t next_wake_us;        /* FIFO path: the next paced cycle, 0 for none */
	/* present pacing (throttle before submit), render thread or swap thread, never both */
	uint64_t next_frame_target_us;
	double last_throttle_interval_s;
	int64_t start_frame_block_est_us;
	int64_t render_submit_est_us;
	int64_t submit_swap_est_us;

	/* deferred swap thread (vulkan_deferred_swap) */
	pthread_t swap_thread;
	bool swap_thread_started;
	pthread_mutex_t swap_mutex;   /* also guards every swapchain call while the thread runs */
	pthread_cond_t swap_cond;
	bool swap_stop;
	bool swap_requested;
	uint64_t swap_submit_begin_us;
	uint64_t swap_arrival_us;
	double swap_interval_s;
};

/* render.c */
bool chiaki_render_thread_start(struct chiaki_renderer_t *r);
void chiaki_render_thread_stop(struct chiaki_renderer_t *r);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_RENDER_INTERNAL_H */
