// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

/*
 * The C side of ChiakiSpike.app (docs/ipados/S-spike.md, step 5). See spike_session.h.
 */

#include "spike_session.h"

#include <chiaki/config.h>
#include <chiaki/common.h>
#include <chiaki/log.h>
#include <chiaki/session.h>
#include <chiaki/videoframe.h>
#include <chiaki/vtdecoder.h>

#include <CoreVideo/CoreVideo.h>

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SPIKE_LOG_SIZE (64 * 1024)

struct spike_session_t
{
	ChiakiLog log;
	ChiakiSession session;
	ChiakiVtDecoder decoder;
	char *host;
	bool decoder_init;
	bool session_init;
	bool started;

	pthread_mutex_t mutex; /* guards everything below */
	SpikeStats stats;
	char log_buf[SPIKE_LOG_SIZE];
	size_t log_len;
};

static pthread_once_t lib_once = PTHREAD_ONCE_INIT;
static ChiakiErrorCode lib_err = CHIAKI_ERR_SUCCESS;

static void lib_init_once(void)
{
	lib_err = chiaki_lib_init();
}

/* Appends one line to the log buffer. When the buffer is full, it starts again. */
static void append_line(SpikeSession *s, const char *line)
{
	size_t n = strlen(line);
	if(n + 2 > SPIKE_LOG_SIZE)
		return;
	pthread_mutex_lock(&s->mutex);
	if(s->log_len + n + 2 > SPIKE_LOG_SIZE)
	{
		static const char dropped[] = "(log lines dropped)\n";
		memcpy(s->log_buf, dropped, sizeof(dropped) - 1);
		s->log_len = sizeof(dropped) - 1;
	}
	memcpy(s->log_buf + s->log_len, line, n);
	s->log_len += n;
	s->log_buf[s->log_len++] = '\n';
	pthread_mutex_unlock(&s->mutex);
}

static void log_cb(ChiakiLogLevel level, const char *msg, void *user)
{
	SpikeSession *s = user;
	char line[1024];
	snprintf(line, sizeof(line), "[%c] %s", chiaki_log_level_char(level), msg);
	fprintf(stderr, "[ChiakiSpike] %s\n", line);
	append_line(s, line);
}

static void frame_cb(ChiakiVideoFrame *frame, void *user)
{
	SpikeSession *s = user;
	CVPixelBufferRef pb = frame->pixel_buffer;
	pthread_mutex_lock(&s->mutex);
	s->stats.frames_decoded++;
	s->stats.frames_lost += frame->frames_lost;
	if(pb)
	{
		s->stats.width = (uint32_t)CVPixelBufferGetWidth(pb);
		s->stats.height = (uint32_t)CVPixelBufferGetHeight(pb);
		s->stats.pixel_format = (uint32_t)CVPixelBufferGetPixelFormatType(pb);
	}
	pthread_mutex_unlock(&s->mutex);
	chiaki_video_frame_release(frame);
}

static void event_cb(ChiakiEvent *event, void *user)
{
	SpikeSession *s = user;
	switch(event->type)
	{
		case CHIAKI_EVENT_CONNECTED:
			pthread_mutex_lock(&s->mutex);
			s->stats.connected = true;
			pthread_mutex_unlock(&s->mutex);
			append_line(s, "[spike] connected");
			break;
		case CHIAKI_EVENT_QUIT:
		{
			char text[256];
			snprintf(text, sizeof(text), "%s%s%s", chiaki_quit_reason_string(event->quit.reason),
				event->quit.reason_str ? ": " : "", event->quit.reason_str ? event->quit.reason_str : "");
			pthread_mutex_lock(&s->mutex);
			s->stats.quit = true;
			snprintf(s->stats.quit_text, sizeof(s->stats.quit_text), "%s", text);
			pthread_mutex_unlock(&s->mutex);
			char line[300];
			snprintf(line, sizeof(line), "[spike] quit: %s", text);
			append_line(s, line);
			break;
		}
		case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
			append_line(s, "[spike] the console asks for a login PIN; the spike cannot enter one");
			break;
		default:
			break;
	}
}

static void spike_free(SpikeSession *s)
{
	if(s->session_init)
	{
		if(s->started)
		{
			chiaki_session_stop(&s->session);
			chiaki_session_join(&s->session);
		}
		chiaki_session_fini(&s->session);
	}
	if(s->decoder_init)
		chiaki_vt_decoder_fini(&s->decoder);
	pthread_mutex_destroy(&s->mutex);
	free(s->host);
	free(s);
}

SpikeSession *spike_session_start(const char *host, bool ps5,
	const uint8_t *regist_key, size_t regist_key_size,
	const uint8_t *morning, size_t morning_size,
	char *err, size_t err_size)
{
	pthread_once(&lib_once, lib_init_once);
	if(lib_err != CHIAKI_ERR_SUCCESS)
	{
		snprintf(err, err_size, "chiaki_lib_init failed: %s", chiaki_error_string(lib_err));
		return NULL;
	}

	ChiakiConnectInfo ci;
	memset(&ci, 0, sizeof(ci));
	if(regist_key_size == 0 || regist_key_size > sizeof(ci.regist_key))
	{
		snprintf(err, err_size, "rp_regist_key has %zu bytes, expected at most %zu", regist_key_size, sizeof(ci.regist_key));
		return NULL;
	}
	if(morning_size != sizeof(ci.morning))
	{
		snprintf(err, err_size, "rp_key has %zu bytes, expected %zu", morning_size, sizeof(ci.morning));
		return NULL;
	}

	SpikeSession *s = calloc(1, sizeof(SpikeSession));
	if(!s)
	{
		snprintf(err, err_size, "out of memory");
		return NULL;
	}
	pthread_mutex_init(&s->mutex, NULL);
	s->host = strdup(host);
	chiaki_log_init(&s->log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, log_cb, s);

	/* 1080p at 60 fps, as the Mac app's default. H.265 (8 bit) on a PS5, H.264 on a PS4. */
	ChiakiConnectVideoProfile profile;
	chiaki_connect_video_profile_preset(&profile, CHIAKI_VIDEO_RESOLUTION_PRESET_1080p, CHIAKI_VIDEO_FPS_PRESET_60);
	profile.codec = ps5 ? CHIAKI_CODEC_H265 : CHIAKI_CODEC_H264;
	snprintf(s->stats.codec, sizeof(s->stats.codec), "%s", chiaki_codec_name(profile.codec));

	ChiakiErrorCode e = chiaki_vt_decoder_init(&s->decoder, &s->log, profile.codec, profile.max_fps, frame_cb, s);
	if(e != CHIAKI_ERR_SUCCESS)
	{
		snprintf(err, err_size, "chiaki_vt_decoder_init failed: %s", chiaki_error_string(e));
		spike_free(s);
		return NULL;
	}
	s->decoder_init = true;

	ci.ps5 = ps5;
	ci.host = s->host;
	memcpy(ci.regist_key, regist_key, regist_key_size);
	memcpy(ci.morning, morning, morning_size);
	ci.video_profile = profile;
	ci.video_profile_auto_downgrade = true;
	ci.enable_keyboard = false;
	ci.enable_dualsense = false;
	ci.audio_video_disabled = 0;
	ci.packet_loss_max = 0.05;
	ci.enable_idr_on_fec_failure = true;

	e = chiaki_session_init(&s->session, &ci, &s->log);
	if(e != CHIAKI_ERR_SUCCESS)
	{
		snprintf(err, err_size, "chiaki_session_init failed: %s", chiaki_error_string(e));
		spike_free(s);
		return NULL;
	}
	s->session_init = true;
	chiaki_session_set_video_sample_cb(&s->session, chiaki_vt_decoder_video_sample_cb, &s->decoder);
	chiaki_session_set_event_cb(&s->session, event_cb, s);

	e = chiaki_session_start(&s->session);
	if(e != CHIAKI_ERR_SUCCESS)
	{
		snprintf(err, err_size, "chiaki_session_start failed: %s", chiaki_error_string(e));
		spike_free(s);
		return NULL;
	}
	s->started = true;
	return s;
}

void spike_session_get_stats(SpikeSession *s, SpikeStats *out)
{
	pthread_mutex_lock(&s->mutex);
	*out = s->stats;
	pthread_mutex_unlock(&s->mutex);
}

size_t spike_session_drain_log(SpikeSession *s, char *buf, size_t buf_size)
{
	if(buf_size == 0)
		return 0;
	pthread_mutex_lock(&s->mutex);
	size_t n = s->log_len < buf_size - 1 ? s->log_len : buf_size - 1;
	memcpy(buf, s->log_buf, n);
	buf[n] = '\0';
	memmove(s->log_buf, s->log_buf + n, s->log_len - n);
	s->log_len -= n;
	pthread_mutex_unlock(&s->mutex);
	return n;
}

void spike_session_stop(SpikeSession *s)
{
	if(s)
		spike_free(s);
}
