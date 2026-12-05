// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

/*
 * Tests of the VideoToolbox decoder (lib/src/vtdecoder.c).
 *
 * Each test encodes its own stream with VTCompressionSession, converts it to Annex B (start
 * codes, parameter sets before each IDR, as lib/ delivers it), and decodes it with
 * chiaki_vt_decoder_*. No fixture files, no network.
 *
 * VideoToolbox does not work in a child that munit forks without exec, so test/main.c runs
 * the suite with --no-fork on Apple (D-4).
 *
 * To see the decoder log and the measurements:
 *   chiaki-unit --show-stderr --log-visible info /chiaki/vtdecoder
 */

#include <munit.h>

#include <chiaki/vtdecoder.h>

#include <TargetConditionals.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---------------------------------------------------------------------------------------- */
/* Encoder: VTCompressionSession to Annex B                                                  */
/* ---------------------------------------------------------------------------------------- */

typedef struct encoded_frame_t
{
	uint8_t *data;
	size_t size;
	bool keyframe;
} EncodedFrame;

typedef struct stream_t
{
	EncodedFrame frames[256];
	size_t count;
	bool hevc;
	OSStatus error;
} Stream;

static const uint8_t start_code[4] = { 0, 0, 0, 1 };

static void append(uint8_t **buf, size_t *size, const void *data, size_t len)
{
	*buf = realloc(*buf, *size + len);
	munit_assert_not_null(*buf);
	memcpy(*buf + *size, data, len);
	*size += len;
}

static void encode_cb(void *refcon, void *frame_refcon, OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sb)
{
	(void)frame_refcon;
	(void)flags;
	Stream *s = refcon;
	if(status != noErr || !sb)
	{
		s->error = status ? status : -1;
		return;
	}
	if(s->count >= sizeof(s->frames) / sizeof(s->frames[0]))
		return;

	bool keyframe = true;
	CFArrayRef att = CMSampleBufferGetSampleAttachmentsArray(sb, false);
	if(att && CFArrayGetCount(att) > 0)
	{
		CFDictionaryRef dict = CFArrayGetValueAtIndex(att, 0);
		CFBooleanRef not_sync = CFDictionaryGetValue(dict, kCMSampleAttachmentKey_NotSync);
		if(not_sync && CFBooleanGetValue(not_sync))
			keyframe = false;
	}

	CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription(sb);
	EncodedFrame *f = &s->frames[s->count++];
	f->data = NULL;
	f->size = 0;
	f->keyframe = keyframe;

	size_t ps_count = 0;
	int nal_len_size = 4;
	if(s->hevc)
		CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, 0, NULL, NULL, &ps_count, &nal_len_size);
	else
		CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, 0, NULL, NULL, &ps_count, &nal_len_size);
	if(keyframe)
	{
		for(size_t i = 0; i < ps_count; i++)
		{
			const uint8_t *ps;
			size_t ps_size;
			OSStatus st = s->hevc
				? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, i, &ps, &ps_size, NULL, NULL)
				: CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, i, &ps, &ps_size, NULL, NULL);
			munit_assert_int(st, ==, noErr);
			append(&f->data, &f->size, start_code, 4);
			append(&f->data, &f->size, ps, ps_size);
		}
	}

	CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
	size_t total = CMBlockBufferGetDataLength(bb);
	uint8_t *avcc = malloc(total);
	munit_assert_not_null(avcc);
	munit_assert_int(CMBlockBufferCopyDataBytes(bb, 0, total, avcc), ==, noErr);
	size_t pos = 0;
	while(pos + (size_t)nal_len_size <= total)
	{
		size_t len = 0;
		for(int i = 0; i < nal_len_size; i++)
			len = (len << 8) | avcc[pos + i];
		pos += nal_len_size;
		if(pos + len > total)
			break;
		append(&f->data, &f->size, start_code, 4);
		append(&f->data, &f->size, avcc + pos, len);
		pos += len;
	}
	free(avcc);
}

typedef struct encode_params_t
{
	CMVideoCodecType codec;
	CFStringRef profile;
	OSType pixel_format;
	int width;
	int height;
	int frames;
	int keyframe_interval;
	bool hdr10;
	CFStringRef h264_entropy; /* NULL: the encoder's default */
} EncodeParams;

/* SMPTE ST 2086 in the order of the H.265 SEI: G, B, R, white point, max, min (big endian).
 * P3 D65 primaries, 1000 cd/m² max, 0.005 cd/m² min. */
static const uint8_t hdr_mastering[24] = {
	0x33, 0xc2, 0x86, 0xc4, /* G 13250, 34500 */
	0x1d, 0x4c, 0x0b, 0xb8, /* B 7500, 3000 */
	0x84, 0xd0, 0x3e, 0x80, /* R 34000, 16000 */
	0x3d, 0x13, 0x40, 0x42, /* white 15635, 16450 */
	0x00, 0x98, 0x96, 0x80, /* max 10000000 */
	0x00, 0x00, 0x00, 0x32  /* min 50 */
};
static const uint8_t hdr_cll[4] = { 0x03, 0xe8, 0x01, 0x90 }; /* MaxCLL 1000, MaxFALL 400 */

static void set_prop(VTCompressionSessionRef s, CFStringRef key, CFTypeRef value)
{
	OSStatus st = VTSessionSetProperty(s, key, value);
	if(st != noErr)
	{
		char name[128] = "?";
		CFStringGetCString(key, name, sizeof(name), kCFStringEncodingUTF8);
		munit_logf(MUNIT_LOG_INFO, "encoder property %s: %d", name, (int)st);
	}
}

static void fill_picture(CVPixelBufferRef pb, int index, bool ten_bit)
{
	CVPixelBufferLockBaseAddress(pb, 0);
	size_t w = CVPixelBufferGetWidthOfPlane(pb, 0);
	size_t h = CVPixelBufferGetHeightOfPlane(pb, 0);
	uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(pb, 0);
	size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
	for(size_t r = 0; r < h; r++)
	{
		for(size_t c = 0; c < w; c++)
		{
			unsigned v = 16 + (unsigned)((c + r + (size_t)index * 8) % 220);
			if(ten_bit)
				((uint16_t *)(y + r * ys))[c] = (uint16_t)((v << 2) << 6);
			else
				y[r * ys + c] = (uint8_t)v;
		}
	}
	size_t cw = CVPixelBufferGetWidthOfPlane(pb, 1);
	size_t ch = CVPixelBufferGetHeightOfPlane(pb, 1);
	uint8_t *uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
	size_t uvs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
	for(size_t r = 0; r < ch; r++)
	{
		for(size_t c = 0; c < cw * 2; c++)
		{
			unsigned v = 112 + (unsigned)((r / 8 + (size_t)index) % 32);
			if(ten_bit)
				((uint16_t *)(uv + r * uvs))[c] = (uint16_t)((v << 2) << 6);
			else
				uv[r * uvs + c] = (uint8_t)v;
		}
	}
	CVPixelBufferUnlockBaseAddress(pb, 0);
}

static void encode(Stream *s, const EncodeParams *p)
{
	memset(s, 0, sizeof(*s));
	s->hevc = p->codec == kCMVideoCodecType_HEVC;

	CFMutableDictionaryRef src = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	int32_t fmt = (int32_t)p->pixel_format, w = p->width, h = p->height;
	CFNumberRef n;
	n = CFNumberCreate(NULL, kCFNumberSInt32Type, &fmt); CFDictionarySetValue(src, kCVPixelBufferPixelFormatTypeKey, n); CFRelease(n);
	n = CFNumberCreate(NULL, kCFNumberSInt32Type, &w); CFDictionarySetValue(src, kCVPixelBufferWidthKey, n); CFRelease(n);
	n = CFNumberCreate(NULL, kCFNumberSInt32Type, &h); CFDictionarySetValue(src, kCVPixelBufferHeightKey, n); CFRelease(n);
	CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDictionarySetValue(src, kCVPixelBufferIOSurfacePropertiesKey, ios);
	CFRelease(ios);

	VTCompressionSessionRef cs = NULL;
	OSStatus st = VTCompressionSessionCreate(NULL, p->width, p->height, p->codec, NULL, src, NULL, encode_cb, s, &cs);
	CFRelease(src);
	munit_assert_int(st, ==, noErr);

	set_prop(cs, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
	set_prop(cs, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
	set_prop(cs, kVTCompressionPropertyKey_ProfileLevel, p->profile);
	int32_t ki = p->keyframe_interval;
	n = CFNumberCreate(NULL, kCFNumberSInt32Type, &ki);
	set_prop(cs, kVTCompressionPropertyKey_MaxKeyFrameInterval, n);
	CFRelease(n);
	if(p->h264_entropy)
		set_prop(cs, kVTCompressionPropertyKey_H264EntropyMode, p->h264_entropy);
	if(p->hdr10)
	{
		set_prop(cs, kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_2020);
		set_prop(cs, kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ);
		set_prop(cs, kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_2020);
		CFDataRef md = CFDataCreate(NULL, hdr_mastering, sizeof(hdr_mastering));
		set_prop(cs, kVTCompressionPropertyKey_MasteringDisplayColorVolume, md);
		CFRelease(md);
		CFDataRef cll = CFDataCreate(NULL, hdr_cll, sizeof(hdr_cll));
		set_prop(cs, kVTCompressionPropertyKey_ContentLightLevelInfo, cll);
		CFRelease(cll);
	}
	VTCompressionSessionPrepareToEncodeFrames(cs);

	CVPixelBufferPoolRef pool = VTCompressionSessionGetPixelBufferPool(cs);
	munit_assert_not_null(pool);
	bool ten_bit = p->pixel_format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
	for(int i = 0; i < p->frames; i++)
	{
		CVPixelBufferRef pb = NULL;
		munit_assert_int(CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb), ==, kCVReturnSuccess);
		fill_picture(pb, i, ten_bit);
		if(p->hdr10)
		{
			CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, kCVAttachmentMode_ShouldPropagate);
			CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, kCVAttachmentMode_ShouldPropagate);
			CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, kCVAttachmentMode_ShouldPropagate);
		}
		CFDictionaryRef opts = NULL;
		if(i == 0)
		{
			const void *k[] = { kVTEncodeFrameOptionKey_ForceKeyFrame };
			const void *v[] = { kCFBooleanTrue };
			opts = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		}
		st = VTCompressionSessionEncodeFrame(cs, pb, CMTimeMake(i, 60), CMTimeMake(1, 60), opts, NULL, NULL);
		if(opts)
			CFRelease(opts);
		CVPixelBufferRelease(pb);
		munit_assert_int(st, ==, noErr);
	}
	munit_assert_int(VTCompressionSessionCompleteFrames(cs, kCMTimeInvalid), ==, noErr);
	VTCompressionSessionInvalidate(cs);
	CFRelease(cs);
	munit_assert_int(s->error, ==, noErr);
	munit_assert_size(s->count, ==, (size_t)p->frames);
	munit_assert_true(s->frames[0].keyframe);
}

static void stream_free(Stream *s)
{
	for(size_t i = 0; i < s->count; i++)
		free(s->frames[i].data);
	s->count = 0;
}

/* NAL unit types of one Annex B buffer, as text, for the log. */
static void nal_types(const Stream *s, const EncodedFrame *f, char *out, size_t out_size)
{
	out[0] = '\0';
	size_t used = 0;
	for(size_t i = 0; i + 4 < f->size; i++)
	{
		if(f->data[i] == 0 && f->data[i + 1] == 0 && f->data[i + 2] == 1)
		{
			uint8_t h = f->data[i + 3];
			int t = s->hevc ? (h >> 1) & 0x3f : h & 0x1f;
			used += (size_t)snprintf(out + used, out_size - used, "%d ", t);
			if(used >= out_size)
				break;
			i += 2;
		}
	}
}

/* Lists the payload types of all SEI messages in the HEVC prefix SEI NAL units (type 39) of
 * a frame, as text, and counts 137 (mastering display) and 144 (content light level). */
static void hevc_sei_types(const EncodedFrame *f, char *out, size_t out_size, int *mastering, int *cll)
{
	size_t used = 0;
	out[0] = '\0';
	for(size_t i = 0; i + 5 < f->size; i++)
	{
		if(!(f->data[i] == 0 && f->data[i + 1] == 0 && f->data[i + 2] == 1 && ((f->data[i + 3] >> 1) & 0x3f) == 39))
			continue;
		/* RBSP of the NAL unit: up to the next start code, without emulation prevention. */
		uint8_t rbsp[4096];
		size_t n = 0, zeros = 0;
		for(size_t j = i + 5; j < f->size && n < sizeof(rbsp); j++)
		{
			if(j + 2 < f->size && f->data[j] == 0 && f->data[j + 1] == 0 && f->data[j + 2] == 1)
				break;
			if(zeros >= 2 && f->data[j] == 3)
			{
				zeros = 0;
				continue;
			}
			zeros = f->data[j] == 0 ? zeros + 1 : 0;
			rbsp[n++] = f->data[j];
		}
		size_t p = 0;
		while(p < n && rbsp[p] != 0x80)
		{
			unsigned pt = 0, ps = 0;
			while(p < n && rbsp[p] == 0xff) { pt += 255; p++; }
			if(p >= n) break;
			pt += rbsp[p++];
			while(p < n && rbsp[p] == 0xff) { ps += 255; p++; }
			if(p >= n) break;
			ps += rbsp[p++];
			p += ps;
			used += (size_t)snprintf(out + used, used < out_size ? out_size - used : 0, "%u ", pt);
			if(pt == 137) (*mastering)++;
			if(pt == 144) (*cll)++;
		}
		i += 4;
	}
}

/* Writes an HEVC prefix SEI NAL unit (start code included) with the HDR10 messages
 * (137 mastering display, 144 content light level), with emulation prevention. */
static size_t build_hdr10_sei(uint8_t *out)
{
	uint8_t rbsp[64];
	size_t n = 0;
	rbsp[n++] = 137;
	rbsp[n++] = sizeof(hdr_mastering);
	memcpy(rbsp + n, hdr_mastering, sizeof(hdr_mastering));
	n += sizeof(hdr_mastering);
	rbsp[n++] = 144;
	rbsp[n++] = sizeof(hdr_cll);
	memcpy(rbsp + n, hdr_cll, sizeof(hdr_cll));
	n += sizeof(hdr_cll);
	rbsp[n++] = 0x80; /* rbsp_trailing_bits */

	size_t o = 0;
	out[o++] = 0; out[o++] = 0; out[o++] = 0; out[o++] = 1;
	out[o++] = 39 << 1; /* prefix SEI, layer 0 */
	out[o++] = 1;       /* temporal id 0 */
	size_t zeros = 0;
	for(size_t i = 0; i < n; i++)
	{
		if(zeros >= 2 && rbsp[i] <= 3)
		{
			out[o++] = 3;
			zeros = 0;
		}
		out[o++] = rbsp[i];
		zeros = rbsp[i] == 0 ? zeros + 1 : 0;
	}
	return o;
}

/* Puts the HDR10 SEI before the first slice of each keyframe (after the parameter sets). */
static void inject_hdr10_sei(Stream *s)
{
	uint8_t sei[128];
	size_t sei_size = build_hdr10_sei(sei);
	for(size_t fi = 0; fi < s->count; fi++)
	{
		EncodedFrame *f = &s->frames[fi];
		if(!f->keyframe)
			continue;
		size_t at = f->size;
		for(size_t i = 0; i + 4 < f->size; i++)
		{
			if(f->data[i] == 0 && f->data[i + 1] == 0 && f->data[i + 2] == 1 && ((f->data[i + 3] >> 1) & 0x3f) < 32)
			{
				at = (i > 0 && f->data[i - 1] == 0) ? i - 1 : i;
				break;
			}
		}
		uint8_t *nd = malloc(f->size + sei_size);
		munit_assert_not_null(nd);
		memcpy(nd, f->data, at);
		memcpy(nd + at, sei, sei_size);
		memcpy(nd + at + sei_size, f->data + at, f->size - at);
		free(f->data);
		f->data = nd;
		f->size += sei_size;
	}
}

/* ---------------------------------------------------------------------------------------- */
/* Decoder harness                                                                           */
/* ---------------------------------------------------------------------------------------- */

typedef struct decode_result_t
{
	pthread_mutex_t mutex;
	int frames;
	size_t first_width, first_height, last_width, last_height;
	OSType pixel_format;
	ChiakiVideoColor last_color;
	double last_pts;
	bool pts_monotonic;
	int decode_failures; /* "decode failed" warnings of the decoder */
	int sessions_created;
	int sessions_kept;
	int hdr_frames; /* frames with has_hdr_metadata */
	/* Per delivered frame, for the first 64 frames. */
	double pts[64];
	double duration[64];
	int32_t frames_lost[64];
	bool recovered[64];
} DecodeResult;

static void frame_cb(ChiakiVideoFrame *frame, void *user)
{
	DecodeResult *r = user;
	pthread_mutex_lock(&r->mutex);
	size_t w = CVPixelBufferGetWidth(frame->pixel_buffer);
	size_t h = CVPixelBufferGetHeight(frame->pixel_buffer);
	if(r->frames == 0)
	{
		r->first_width = w;
		r->first_height = h;
		r->pixel_format = CVPixelBufferGetPixelFormatType(frame->pixel_buffer);
		r->pts_monotonic = true;
	}
	else if(frame->pts <= r->last_pts)
		r->pts_monotonic = false;
	r->last_width = w;
	r->last_height = h;
	r->last_pts = frame->pts;
	r->last_color = frame->color;
	if(frame->color.has_hdr_metadata)
		r->hdr_frames++;
	if(r->frames < 64)
	{
		r->pts[r->frames] = frame->pts;
		r->duration[r->frames] = frame->duration;
		r->frames_lost[r->frames] = frame->frames_lost;
		r->recovered[r->frames] = frame->recovered;
	}
	r->frames++;
	pthread_mutex_unlock(&r->mutex);
	chiaki_video_frame_release(frame);
}

static void log_cb(ChiakiLogLevel level, const char *msg, void *user)
{
	DecodeResult *r = user;
	if(strstr(msg, "decode failed"))
	{
		pthread_mutex_lock(&r->mutex);
		r->decode_failures++;
		pthread_mutex_unlock(&r->mutex);
	}
	if(strstr(msg, "session created"))
		r->sessions_created++;
	if(strstr(msg, "session kept"))
		r->sessions_kept++;
	munit_logf(level == CHIAKI_LOG_ERROR ? MUNIT_LOG_WARNING : MUNIT_LOG_INFO, "[lib] %s", msg);
}

typedef struct decode_session_t
{
	DecodeResult result;
	ChiakiLog log;
	ChiakiVtDecoder decoder;
	int false_returns;
} DecodeSession;

static void decode_begin(DecodeSession *s, ChiakiCodec codec)
{
	memset(s, 0, sizeof(*s));
	pthread_mutex_init(&s->result.mutex, NULL);
	chiaki_log_init(&s->log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, log_cb, &s->result);
	munit_assert_int(chiaki_vt_decoder_init(&s->decoder, &s->log, codec, 60, frame_cb, &s->result), ==, CHIAKI_ERR_SUCCESS);
}

static void decode_push_ex(DecodeSession *s, uint8_t *buf, size_t size, int32_t frames_lost, bool recovered)
{
	if(!chiaki_vt_decoder_video_sample_cb(buf, size, frames_lost, recovered, &s->decoder))
		s->false_returns++;
}

static void decode_push(DecodeSession *s, uint8_t *buf, size_t size, int32_t frames_lost)
{
	if(!chiaki_vt_decoder_video_sample_cb(buf, size, frames_lost, false, &s->decoder))
		s->false_returns++;
}

static void decode_end(DecodeSession *s)
{
	chiaki_vt_decoder_fini(&s->decoder); /* waits for the asynchronous frames */
	pthread_mutex_destroy(&s->result.mutex);
}

static void decode_stream(DecodeSession *s, ChiakiCodec codec, Stream *st)
{
	decode_begin(s, codec);
	for(size_t i = 0; i < st->count; i++)
		decode_push(s, st->frames[i].data, st->frames[i].size, 0);
	decode_end(s);
}

/* ---------------------------------------------------------------------------------------- */
/* Tests                                                                                     */
/* ---------------------------------------------------------------------------------------- */

static MunitResult basic_decode(const EncodeParams *p, ChiakiCodec codec, OSType expected_format)
{
	Stream st;
	encode(&st, p);
	char types[128];
	nal_types(&st, &st.frames[0], types, sizeof(types));
	munit_logf(MUNIT_LOG_INFO, "first frame NAL types: %s(%zu bytes)", types, st.frames[0].size);

	DecodeSession s;
	decode_stream(&s, codec, &st);
	munit_logf(MUNIT_LOG_INFO, "decoded %d of %zu frames, %zux%zu, format '%c%c%c%c', colour %u/%u/%u",
		s.result.frames, st.count, s.result.first_width, s.result.first_height,
		(char)(s.result.pixel_format >> 24), (char)(s.result.pixel_format >> 16),
		(char)(s.result.pixel_format >> 8), (char)s.result.pixel_format,
		s.result.last_color.color_primaries, s.result.last_color.transfer_characteristics,
		s.result.last_color.matrix_coefficients);
	munit_assert_int(s.false_returns, ==, 0);
	munit_assert_int(s.result.decode_failures, ==, 0);
	munit_assert_int(s.result.sessions_created, ==, 1); /* the parameter sets repeat at each IDR */
	munit_assert_int(s.result.frames, ==, (int)st.count);
	munit_assert_size(s.result.first_width, ==, (size_t)p->width);
	munit_assert_size(s.result.first_height, ==, (size_t)p->height);
	munit_assert_uint32(s.result.pixel_format, ==, expected_format);
	munit_assert_true(s.result.pts_monotonic);
	/* The clock starts at 0 with 1/max_fps. It follows the arrival time, but never below
	 * 1/max_fps per frame. */
	munit_assert_double_equal(s.result.pts[0], 0.0, 6);
	munit_assert_double_equal(s.result.duration[0], 16667 / 1000000.0, 6);
	munit_assert_double(s.result.pts[29], >=, 29.0 * 16667 / 1000000.0 - 1e-6);
	munit_assert_false(s.result.last_color.has_hdr_metadata);
	stream_free(&st);
	return MUNIT_OK;
}

static MunitResult body_h264(void)
{
	EncodeParams p = { kCMVideoCodecType_H264, kVTProfileLevel_H264_Main_AutoLevel,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 1280, 720, 30, 15, false };
	return basic_decode(&p, CHIAKI_CODEC_H264, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
}

static MunitResult body_hevc(void)
{
	EncodeParams p = { kCMVideoCodecType_HEVC, kVTProfileLevel_HEVC_Main_AutoLevel,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 1280, 720, 30, 15, false };
	return basic_decode(&p, CHIAKI_CODEC_H265, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
}

static MunitResult body_hevc_main10(void)
{
	EncodeParams p = { kCMVideoCodecType_HEVC, kVTProfileLevel_HEVC_Main10_AutoLevel,
		kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, 1280, 720, 30, 15, false };
	return basic_decode(&p, CHIAKI_CODEC_H265_HDR, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange);
}

static void log_color(const char *what, const DecodeSession *s)
{
	const ChiakiVideoColor *c = &s->result.last_color;
	munit_logf(MUNIT_LOG_INFO, "%s: %d frames, %d decode failures, CICP %u/%u/%u, full_range %d, has_hdr_metadata %d, "
		"R %u,%u G %u,%u B %u,%u WP %u,%u max %u min %u MaxCLL %u MaxFALL %u",
		what, s->result.frames, s->result.decode_failures, c->color_primaries, c->transfer_characteristics,
		c->matrix_coefficients, c->full_range, c->has_hdr_metadata,
		c->hdr_metadata.display_primaries_x[0], c->hdr_metadata.display_primaries_y[0],
		c->hdr_metadata.display_primaries_x[1], c->hdr_metadata.display_primaries_y[1],
		c->hdr_metadata.display_primaries_x[2], c->hdr_metadata.display_primaries_y[2],
		c->hdr_metadata.white_point_x, c->hdr_metadata.white_point_y,
		c->hdr_metadata.max_display_mastering_luminance, c->hdr_metadata.min_display_mastering_luminance,
		c->hdr_metadata.max_cll, c->hdr_metadata.max_fall);
}

/*
 * HDR10: the VT encoder ignores the MasteringDisplayColorVolume and ContentLightLevelInfo
 * properties (it writes only SEI type 5), so the test puts a prefix SEI (137 + 144) before
 * each IDR slice, as a PS5 sends it. VideoToolbox decodes it but does not attach the values;
 * the decoder parses the SEI and keeps the values for the P-frames.
 */
static MunitResult body_hdr10_metadata(void)
{
	EncodeParams p = { kCMVideoCodecType_HEVC, kVTProfileLevel_HEVC_Main10_AutoLevel,
		kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, 1280, 720, 10, 5, true };
	Stream *st = malloc(sizeof(Stream));
	munit_assert_not_null(st);
	encode(st, &p);
	char types[128], sei[128];
	int mastering = 0, cll = 0;
	nal_types(st, &st->frames[0], types, sizeof(types));
	hevc_sei_types(&st->frames[0], sei, sizeof(sei), &mastering, &cll);
	munit_logf(MUNIT_LOG_INFO, "encoder stream: first frame NAL types %s; SEI payload types %s; 137: %d, 144: %d",
		types, sei, mastering, cll);

	/* 1. The stream as the encoder wrote it. */
	DecodeSession s;
	decode_stream(&s, CHIAKI_CODEC_H265_HDR, st);
	log_color("decode, encoder stream", &s);
	munit_assert_int(s.result.frames, ==, (int)st->count);
	munit_assert_uint32(s.result.pixel_format, ==, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange);

	/* 2. With an HDR10 prefix SEI (137 + 144) before each IDR slice, as a PS5 sends it. */
	inject_hdr10_sei(st);
	mastering = cll = 0;
	nal_types(st, &st->frames[0], types, sizeof(types));
	hevc_sei_types(&st->frames[0], sei, sizeof(sei), &mastering, &cll);
	munit_logf(MUNIT_LOG_INFO, "injected stream: first frame NAL types %s; SEI payload types %s; 137: %d, 144: %d",
		types, sei, mastering, cll);
	munit_assert_int(mastering, ==, 1);
	munit_assert_int(cll, ==, 1);
	decode_stream(&s, CHIAKI_CODEC_H265_HDR, st);
	log_color("decode, injected HDR10 SEI", &s);
	munit_assert_int(s.result.decode_failures, ==, 0);
	munit_assert_int(s.result.frames, ==, (int)st->count);
	munit_assert_int(s.result.hdr_frames, ==, (int)st->count);
	const ChiakiVideoColor *c = &s.result.last_color;
	munit_assert_true(c->has_hdr_metadata);
	munit_assert_false(c->full_range);
	munit_assert_uint16(c->hdr_metadata.display_primaries_x[0], ==, 34000); /* R */
	munit_assert_uint16(c->hdr_metadata.display_primaries_y[0], ==, 16000);
	munit_assert_uint16(c->hdr_metadata.display_primaries_x[1], ==, 13250); /* G */
	munit_assert_uint16(c->hdr_metadata.display_primaries_y[1], ==, 34500);
	munit_assert_uint16(c->hdr_metadata.display_primaries_x[2], ==, 7500); /* B */
	munit_assert_uint16(c->hdr_metadata.display_primaries_y[2], ==, 3000);
	munit_assert_uint16(c->hdr_metadata.white_point_x, ==, 15635);
	munit_assert_uint16(c->hdr_metadata.white_point_y, ==, 16450);
	munit_assert_uint32(c->hdr_metadata.max_display_mastering_luminance, ==, 10000000);
	munit_assert_uint32(c->hdr_metadata.min_display_mastering_luminance, ==, 50);
	munit_assert_uint16(c->hdr_metadata.max_cll, ==, 1000);
	munit_assert_uint16(c->hdr_metadata.max_fall, ==, 400);
	munit_assert_uint8(s.result.last_color.color_primaries, ==, 9);
	munit_assert_uint8(s.result.last_color.transfer_characteristics, ==, 16);
	munit_assert_uint8(s.result.last_color.matrix_coefficients, ==, 9);
	stream_free(st);
	free(st);
	return MUNIT_OK;
}

/* One decode run of the loss tests. cut: the frame to cut to half (-1: none). drop: the frame
 * not to deliver (-1: none); the next frame then carries frames_lost = 1, as lib/ sends it.
 * garbage: the frame whose middle third is overwritten (-1: none). first: the first frame
 * to deliver. */
static void loss_run(DecodeSession *s, ChiakiCodec codec, Stream *st, int first, int drop, int cut, int garbage)
{
	decode_begin(s, codec);
	for(int i = first; i < (int)st->count; i++)
	{
		if(i == drop)
			continue;
		size_t size = st->frames[i].size;
		uint8_t *data = st->frames[i].data;
		uint8_t *copy = NULL;
		if(i == cut)
			size /= 2;
		if(i == garbage)
		{
			copy = malloc(size);
			munit_assert_not_null(copy);
			memcpy(copy, data, size);
			for(size_t j = size / 3; j < size * 2 / 3; j++)
				copy[j] = 0x55;
			data = copy;
		}
		decode_push(s, data, size, i == drop + 1 ? 1 : 0);
		free(copy);
	}
	decode_end(s);
}

static void log_loss(const char *what, const DecodeSession *s)
{
	munit_logf(MUNIT_LOG_INFO, "%s: %d frames, %d decode failures, %d false returns",
		what, s->result.frames, s->result.decode_failures, s->false_returns);
}

/*
 * Packet loss (D-2, D-3). Keyframes at 0, 10, 20 of 30 frames. Each case: no crash, false
 * returned after a decode error, no frame between the error and the next IDR, the frames
 * resume at the IDR, and the frames that were not shown count in frames_lost of the IDR.

 */
static MunitResult loss_test(ChiakiCodec codec, CMVideoCodecType vt_codec, CFStringRef profile, OSType fmt)
{
	EncodeParams p = { vt_codec, profile, fmt, 1280, 720, 30, 10, false };
	Stream st;
	encode(&st, &p);
	munit_assert_true(st.frames[10].keyframe);
	munit_assert_true(st.frames[20].keyframe);
	const double frame_s = 16667 / 1000000.0;

	DecodeSession s;

	/* A cut slice in P-frame 13: frames 13-19 are not shown; frame 20 (the IDR) comes next. */
	loss_run(&s, codec, &st, 0, -1, 13, -1);
	log_loss("cut P-frame 13", &s);
	munit_assert_int(s.result.decode_failures, >=, 1);
	munit_assert_int(s.false_returns, >=, 1);
	munit_assert_int(s.result.frames, ==, 23);
	munit_assert_double(s.result.pts[13] - s.result.pts[12], >=, 8 * frame_s - 1e-6);
	munit_assert_int(s.result.frames_lost[13], ==, 7);

	/* Bad bytes in P-frame 13: the same. */
	loss_run(&s, codec, &st, 0, -1, -1, 13);
	log_loss("garbage in P-frame 13", &s);
	munit_assert_int(s.false_returns, >=, 1);
	munit_assert_int(s.result.frames, ==, 23);
	munit_assert_double(s.result.pts[13] - s.result.pts[12], >=, 8 * frame_s - 1e-6);
	munit_assert_int(s.result.frames_lost[13], ==, 7);

	/* A cut IDR frame 10: frames 10-19 are not shown. */
	loss_run(&s, codec, &st, 0, -1, 10, -1);
	log_loss("cut IDR frame 10", &s);
	munit_assert_int(s.false_returns, >=, 1);
	munit_assert_int(s.result.frames, ==, 20);
	munit_assert_double(s.result.pts[10] - s.result.pts[9], >=, 11 * frame_s - 1e-6);
	munit_assert_int(s.result.frames_lost[10], ==, 10);

	/* Start in the middle of a GOP (no parameter sets yet): false until IDR 10. */
	loss_run(&s, codec, &st, 5, -1, -1, -1);
	log_loss("start at P-frame 5", &s);
	munit_assert_int(s.false_returns, ==, 5);
	munit_assert_int(s.result.frames, ==, 20);
	munit_assert_int(s.result.frames_lost[0], ==, 0);

	stream_free(&st);
	return MUNIT_OK;
}

/* A lost P-frame (frames_lost = 1 on the next frame). D-2: the decoder decodes every frame
 * lib/ delivers. H.264 VideoToolbox reports no error, so all frames show. */
static MunitResult body_lost_frame_h264(void)
{
	EncodeParams p = { kCMVideoCodecType_H264, kVTProfileLevel_H264_Main_AutoLevel,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 1280, 720, 30, 10, false };
	Stream st;
	encode(&st, &p);
	DecodeSession s;
	loss_run(&s, CHIAKI_CODEC_H264, &st, 0, 3, -1, -1);
	log_loss("H.264, lost P-frame 3", &s);
	munit_assert_int(s.false_returns, ==, 0);
	munit_assert_int(s.result.frames, ==, 29);
	munit_assert_int(s.result.frames_lost[3], ==, 1);
	stream_free(&st);
	return MUNIT_OK;
}

/* HEVC VideoToolbox reports an error on the frame after the lost one: frames 4-9 are not
 * shown, IDR 10 comes next. */
static MunitResult body_lost_frame_hevc(void)
{
	EncodeParams p = { kCMVideoCodecType_HEVC, kVTProfileLevel_HEVC_Main10_AutoLevel,
		kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, 1280, 720, 30, 10, false };
	Stream st;
	encode(&st, &p);
	DecodeSession s;
	loss_run(&s, CHIAKI_CODEC_H265_HDR, &st, 0, 3, -1, -1);
	log_loss("HEVC, lost P-frame 3", &s);
	munit_assert_int(s.false_returns, >=, 1);
	munit_assert_int(s.result.frames, ==, 23);
	munit_assert_double(s.result.pts[3] - s.result.pts[2], >=, 8 * 16667 / 1000000.0 - 1e-6);
	munit_assert_int(s.result.frames_lost[3], ==, 7); /* frame 3 (lib/) and 4-9 (dropped) */
	stream_free(&st);
	return MUNIT_OK;
}

static MunitResult body_loss_h264(void)
{
	return loss_test(CHIAKI_CODEC_H264, kCMVideoCodecType_H264, kVTProfileLevel_H264_Main_AutoLevel,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
}

static MunitResult body_loss_hevc(void)
{
	return loss_test(CHIAKI_CODEC_H265_HDR, kCMVideoCodecType_HEVC, kVTProfileLevel_HEVC_Main10_AutoLevel,
		kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange);
}

/* A new resolution in mid-stream (new parameter sets before an IDR): a new session. */
static MunitResult body_resolution_change(void)
{
	EncodeParams p1 = { kCMVideoCodecType_HEVC, kVTProfileLevel_HEVC_Main_AutoLevel,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 1280, 720, 10, 10, false };
	EncodeParams p2 = p1;
	p2.width = 1920;
	p2.height = 1080;
	Stream *a = malloc(sizeof(Stream)), *b = malloc(sizeof(Stream));
	munit_assert_not_null(a);
	munit_assert_not_null(b);
	encode(a, &p1);
	encode(b, &p2);
	DecodeSession s;
	decode_begin(&s, CHIAKI_CODEC_H265);
	for(size_t i = 0; i < a->count; i++)
		decode_push(&s, a->frames[i].data, a->frames[i].size, 0);
	for(size_t i = 0; i < b->count; i++)
		decode_push(&s, b->frames[i].data, b->frames[i].size, 0);
	decode_end(&s);
	munit_logf(MUNIT_LOG_INFO, "resolution change: %d frames, first %zux%zu, last %zux%zu",
		s.result.frames, s.result.first_width, s.result.first_height, s.result.last_width, s.result.last_height);
	munit_assert_int(s.result.frames, ==, 20);
	munit_assert_int(s.result.sessions_created, ==, 2);
	munit_assert_size(s.result.first_width, ==, 1280);
	munit_assert_size(s.result.last_width, ==, 1920);
	munit_assert_size(s.result.last_height, ==, 1080);
	stream_free(a);
	stream_free(b);
	free(a);
	free(b);
	return MUNIT_OK;
}

/* Returns the NAL unit of the given type (H.264) in an Annex B frame, and its size. */
static const uint8_t *find_h264_nal(const EncodedFrame *f, int type, size_t *size)
{
	for(size_t i = 0; i + 4 < f->size; i++)
	{
		if(f->data[i] == 0 && f->data[i + 1] == 0 && f->data[i + 2] == 1 && (f->data[i + 3] & 0x1f) == type)
		{
			size_t end = i + 3;
			while(end + 3 <= f->size && !(f->data[end] == 0 && f->data[end + 1] == 0 && (f->data[end + 2] == 1 || f->data[end + 2] == 0)))
				end++;
			if(end + 3 > f->size)
				end = f->size;
			*size = end - (i + 3);
			return f->data + i + 3;
		}
	}
	*size = 0;
	return NULL;
}

/* A new PPS with the same SPS in mid-stream (CAVLC, then CABAC): the session stays. */
static MunitResult body_pps_change(void)
{
	EncodeParams p1 = { kCMVideoCodecType_H264, kVTProfileLevel_H264_Main_AutoLevel,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 1280, 720, 10, 10, false, kVTH264EntropyMode_CAVLC };
	EncodeParams p2 = p1;
	p2.h264_entropy = kVTH264EntropyMode_CABAC;
	Stream *a = malloc(sizeof(Stream)), *b = malloc(sizeof(Stream));
	munit_assert_not_null(a);
	munit_assert_not_null(b);
	encode(a, &p1);
	encode(b, &p2);

	size_t sps_a, sps_b, pps_a, pps_b;
	const uint8_t *sa = find_h264_nal(&a->frames[0], 7, &sps_a), *sb = find_h264_nal(&b->frames[0], 7, &sps_b);
	const uint8_t *pa = find_h264_nal(&a->frames[0], 8, &pps_a), *pb = find_h264_nal(&b->frames[0], 8, &pps_b);
	munit_assert_not_null(sa);
	munit_assert_not_null(sb);
	munit_assert_not_null(pa);
	munit_assert_not_null(pb);
	munit_assert_size(sps_a, ==, sps_b);
	munit_assert_memory_equal(sps_a, sa, sb);
	munit_assert_false(pps_a == pps_b && memcmp(pa, pb, pps_a) == 0);

	DecodeSession s;
	decode_begin(&s, CHIAKI_CODEC_H264);
	for(size_t i = 0; i < a->count; i++)
		decode_push(&s, a->frames[i].data, a->frames[i].size, 0);
	for(size_t i = 0; i < b->count; i++)
		decode_push(&s, b->frames[i].data, b->frames[i].size, 0);
	decode_end(&s);
	munit_logf(MUNIT_LOG_INFO, "PPS change: %d frames, %d sessions created, %d kept, %d failures",
		s.result.frames, s.result.sessions_created, s.result.sessions_kept, s.result.decode_failures);
	munit_assert_int(s.result.frames, ==, 20);
	munit_assert_int(s.result.decode_failures, ==, 0);
	munit_assert_int(s.result.sessions_created, ==, 1);
	munit_assert_int(s.result.sessions_kept, ==, 1);
	stream_free(a);
	stream_free(b);
	free(a);
	free(b);
	return MUNIT_OK;
}

/* frames_lost and recovered reach the frame; lost frames move the pts forward (D-2: the frame
 * is decoded, lib/ has repaired its references). */
static MunitResult body_frames_lost(void)
{
	EncodeParams p = { kCMVideoCodecType_H264, kVTProfileLevel_H264_Main_AutoLevel,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 1280, 720, 10, 10, false };
	Stream st;
	encode(&st, &p);
	DecodeSession s;
	decode_begin(&s, CHIAKI_CODEC_H264);
	for(size_t i = 0; i < st.count; i++)
		decode_push_ex(&s, st.frames[i].data, st.frames[i].size, i == 5 ? 2 : 0, i == 5);
	decode_end(&s);
	munit_assert_int(s.false_returns, ==, 0);
	munit_assert_int(s.result.frames, ==, 10);
	for(int i = 0; i < 10; i++)
	{
		munit_assert_int(s.result.frames_lost[i], ==, i == 5 ? 2 : 0);
		munit_assert(s.result.recovered[i] == (i == 5));
		/* Lost frames move the pts: three frame times between frame 4 and frame 5. */
		if(i > 0)
			munit_assert_double(s.result.pts[i] - s.result.pts[i - 1], >=, (i == 5 ? 3 : 1) * 16667 / 1000000.0 - 1e-6);
	}
	stream_free(&st);
	return MUNIT_OK;
}

#define VT_TEST(name, body) \
	static MunitResult test_##name(const MunitParameter params[], void *user) \
	{ \
		(void)params; \
		(void)user; \
		return body(); \
	}

/* The iOS Simulator has only software VideoToolbox codecs. These 5 tests check exactly how
 * the decoder recovers from a damaged stream, and the Simulator's software decoder recovers
 * differently from the hardware decoder of the Mac and the iPad (docs/ipados/TSK-601-report.md §4).
 * In the Simulator they are skipped; the owner's device test checks the hardware decoder. */
#if TARGET_OS_SIMULATOR
#define VT_TEST_HW(name, body) \
	static MunitResult test_##name(const MunitParameter params[], void *user) \
	{ \
		(void)params; \
		(void)user; \
		(void)body; \
		return MUNIT_SKIP; \
	}
#else
#define VT_TEST_HW(name, body) VT_TEST(name, body)
#endif

VT_TEST(decode_h264, body_h264)
VT_TEST(decode_hevc8, body_hevc)
VT_TEST(decode_hevc_main10, body_hevc_main10)
VT_TEST_HW(hdr10_metadata, body_hdr10_metadata)
VT_TEST_HW(loss_h264, body_loss_h264)
VT_TEST_HW(loss_hevc10, body_loss_hevc)
VT_TEST(lost_frame_h264, body_lost_frame_h264)
VT_TEST_HW(lost_frame_hevc10, body_lost_frame_hevc)
VT_TEST(resolution_change, body_resolution_change)
VT_TEST_HW(pps_change, body_pps_change)
VT_TEST(frames_lost, body_frames_lost)

MunitTest tests_vtdecoder[] = {
	{ "/decode_h264", test_decode_h264, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/decode_hevc8", test_decode_hevc8, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/decode_hevc_main10", test_decode_hevc_main10, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/hdr10_metadata", test_hdr10_metadata, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/loss_h264", test_loss_h264, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/loss_hevc10", test_loss_hevc10, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/lost_frame_h264", test_lost_frame_h264, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/lost_frame_hevc10", test_lost_frame_hevc10, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/resolution_change", test_resolution_change, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/pps_change", test_pps_change, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ "/frames_lost", test_frames_lost, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL },
	{ NULL, NULL, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL }
};
