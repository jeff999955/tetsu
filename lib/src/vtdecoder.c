// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

/*
 * Stub of the VideoToolbox decoder (task V0). Task D replaces this file.
 * chiaki_vt_decoder_init() fails, so the app falls back to the placebo path.
 */

#include <chiaki/vtdecoder.h>

#include <string.h>

CHIAKI_EXPORT ChiakiErrorCode chiaki_vt_decoder_init(ChiakiVtDecoder *d, ChiakiLog *log, ChiakiCodec codec,
	unsigned int max_fps, ChiakiVtFrameCallback cb, void *user)
{
	memset(d, 0, sizeof(*d));
	d->log = log;
	d->codec = codec;
	d->max_fps = max_fps;
	d->frame_cb = cb;
	d->frame_cb_user = user;
	CHIAKI_LOGW(log, "VideoToolbox decoder is not implemented yet");
	return CHIAKI_ERR_UNKNOWN;
}

CHIAKI_EXPORT void chiaki_vt_decoder_fini(ChiakiVtDecoder *d)
{
	(void)d;
}

CHIAKI_EXPORT bool chiaki_vt_decoder_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost,
	bool frame_recovered, void *user)
{
	(void)buf;
	(void)buf_size;
	(void)frames_lost;
	(void)frame_recovered;
	(void)user;
	return false;
}
