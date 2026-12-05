// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

/*
 * The VideoToolbox decoder of the native video path (contract CON-402 of
 * docs/native-video/README.md). Task TSK-402 implements it in lib/src/vtdecoder.c and
 * lib/src/vt_*.c.
 *
 * - Input is Annex B (start codes), as lib/ delivers it. Codecs: H.264, H.265 and
 *   H.265 Main10 (HDR).
 * - The frame callback runs on a VideoToolbox thread and takes ownership of the frame.
 *   It never goes to the main actor (contract CON-206 of docs/native-macos-ui/README.md).
 * - pts and duration come from a synthetic clock: the sample arrival time and max_fps
 *   (clock_next in lib/src/vtdecoder.c).
 */

#ifndef CHIAKI_VTDECODER_H
#define CHIAKI_VTDECODER_H

#include <chiaki/common.h>
#include <chiaki/log.h>
#include <chiaki/videoframe.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Takes ownership of frame: call chiaki_video_frame_release() on it once. */
typedef void (*ChiakiVtFrameCallback)(ChiakiVideoFrame *frame, void *user);

/* Private state of lib/src/vtdecoder.c (task TSK-402). */
typedef struct chiaki_vt_decoder_impl_t ChiakiVtDecoderImpl;

/* The caller allocates this struct. chiaki_vt_decoder_init() fills it. */
typedef struct chiaki_vt_decoder_t
{
	ChiakiLog *log;
	ChiakiCodec codec;
	unsigned int max_fps;
	ChiakiVtFrameCallback frame_cb;
	void *frame_cb_user;
	ChiakiVtDecoderImpl *impl;
} ChiakiVtDecoder;

CHIAKI_EXPORT ChiakiErrorCode chiaki_vt_decoder_init(ChiakiVtDecoder *d, ChiakiLog *log, ChiakiCodec codec,
	unsigned int max_fps, ChiakiVtFrameCallback cb, void *user);
CHIAKI_EXPORT void chiaki_vt_decoder_fini(ChiakiVtDecoder *d);
/* A ChiakiVideoSampleCallback (chiaki/session.h); user is the ChiakiVtDecoder.
 * Returns false when the frame is corrupt: the sample after a VideoToolbox decode error, and
 * every sample until the next IDR frame. lib/ then does not use the frame as a reference and
 * reports it to the PS5 as corrupt. It does not request an IDR frame directly. */
CHIAKI_EXPORT bool chiaki_vt_decoder_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost,
	bool frame_recovered, void *user);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_VTDECODER_H */
