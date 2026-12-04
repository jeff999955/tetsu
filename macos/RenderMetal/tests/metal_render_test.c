/*
 * chiaki-metal-render-test (task V0 writes this placeholder; task M owns tests/).
 * Usage: chiaki-metal-render-test <metal resources folder>
 *
 * V0 checks only what holds for the stub and for the real renderer: create() without a
 * layer fails, and releasing an empty frame is safe. Exit code 0 means pass.
 */

#include "chiaki_metal_render.h"

#include <stdio.h>
#include <string.h>

static int failures = 0;

#define CHECK(cond) do { \
	if(!(cond)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); failures++; } \
	else printf("ok   %s\n", #cond); \
} while(0)

int main(int argc, char *argv[])
{
	(void)argc;
	(void)argv;
	ChiakiLog log;
	chiaki_log_init(&log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, chiaki_log_cb_print, NULL);

	ChiakiMtlRenderParams params;
	memset(&params, 0, sizeof(params));
	CHECK(chiaki_mtl_renderer_create(NULL, &params, &log) == NULL);

	ChiakiVideoFrame frame;
	memset(&frame, 0, sizeof(frame));
	frame.pts = 1.0;
	chiaki_video_frame_release(&frame);
	CHECK(frame.pts == 0.0 && frame.pixel_buffer == NULL);

	printf(failures ? "chiaki-metal-render-test: FAILED\n" : "chiaki-metal-render-test: passed\n");
	return failures ? 1 : 0;
}
