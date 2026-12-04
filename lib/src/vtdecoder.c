// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

/*
 * VideoToolbox decoder (contract C2 of docs/native-video/README.md).
 *
 * SPIKE (task D, step 1). This is a minimal path that proves the chain
 * Annex B -> CMVideoFormatDescription -> VTDecompressionSession -> CVPixelBuffer.
 * Steps 2-4 of docs/native-video/D-vt-decoder.md replace the rough parts:
 * - the parameter sets are compared byte for byte and the session is rebuilt on any change;
 * - pts is a plain frame counter / max_fps (not yet the chiaki_ffmpeg_decoder clock);
 * - the colour comes only from the CVPixelBuffer attachments;
 * - there is no packet-loss handling yet (no "drop until IDR").
 */

#include <chiaki/vtdecoder.h>

#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CoreMedia.h>
#include <VideoToolbox/VideoToolbox.h>

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define VT_PS_MAX 1024
#define VT_PS_SLOTS 3 /* VPS (HEVC only), SPS, PPS */

typedef struct vt_param_set_t
{
	uint8_t data[VT_PS_MAX];
	size_t size;
} VtParamSet;

struct chiaki_vt_decoder_impl_t
{
	VTDecompressionSessionRef session;
	CMVideoFormatDescriptionRef format;
	VtParamSet ps[VT_PS_SLOTS];
	bool ps_changed[VT_PS_SLOTS];
	uint8_t *sample_buf; /* AVCC (4 byte length) copy of the slice NAL units */
	size_t sample_buf_cap;
	uint64_t frame_index;
	atomic_int decode_errors;
};

static bool codec_is_hevc(ChiakiCodec codec)
{
	return codec == CHIAKI_CODEC_H265 || codec == CHIAKI_CODEC_H265_HDR;
}

/* Finds the next start code (00 00 01) at or after pos. Returns size if there is none. */
static size_t find_start_code(const uint8_t *buf, size_t size, size_t pos)
{
	for(size_t i = pos; i + 3 <= size; i++)
	{
		if(buf[i] == 0 && buf[i + 1] == 0 && buf[i + 2] == 1)
			return i;
	}
	return size;
}

/* Calls fn for each NAL unit (without its start code) of an Annex B buffer. */
typedef void (*NalFn)(const uint8_t *nal, size_t size, void *user);

static void for_each_nal(const uint8_t *buf, size_t size, NalFn fn, void *user)
{
	size_t sc = find_start_code(buf, size, 0);
	while(sc < size)
	{
		size_t start = sc + 3;
		size_t next = find_start_code(buf, size, start);
		size_t end = next;
		while(end > start && buf[end - 1] == 0) /* trailing_zero_8bits and 4 byte start codes */
			end--;
		if(end > start)
			fn(buf + start, end - start, user);
		sc = next;
	}
}

/* Slot of a parameter set NAL unit, or -1 if the NAL unit is not a parameter set. */
static int param_set_slot(ChiakiCodec codec, const uint8_t *nal)
{
	if(codec_is_hevc(codec))
	{
		switch((nal[0] >> 1) & 0x3f)
		{
			case 32: return 0; /* VPS */
			case 33: return 1; /* SPS */
			case 34: return 2; /* PPS */
			default: return -1;
		}
	}
	switch(nal[0] & 0x1f)
	{
		case 7: return 1; /* SPS */
		case 8: return 2; /* PPS */
		default: return -1;
	}
}

static bool nal_is_dropped(ChiakiCodec codec, const uint8_t *nal)
{
	/* Access unit delimiters carry nothing that VideoToolbox needs. */
	if(codec_is_hevc(codec))
		return ((nal[0] >> 1) & 0x3f) == 35;
	return (nal[0] & 0x1f) == 9;
}

typedef struct nal_ctx_t
{
	ChiakiVtDecoder *d;
	size_t sample_size;
	bool overflow;
} NalCtx;

static void handle_nal(const uint8_t *nal, size_t size, void *user)
{
	NalCtx *ctx = user;
	ChiakiVtDecoderImpl *impl = ctx->d->impl;
	int slot = param_set_slot(ctx->d->codec, nal);
	if(slot >= 0)
	{
		if(size > VT_PS_MAX)
		{
			ctx->overflow = true;
			return;
		}
		VtParamSet *ps = &impl->ps[slot];
		if(ps->size != size || memcmp(ps->data, nal, size) != 0)
		{
			memcpy(ps->data, nal, size);
			ps->size = size;
			impl->ps_changed[slot] = true;
		}
		return;
	}
	if(nal_is_dropped(ctx->d->codec, nal))
		return;
	size_t need = ctx->sample_size + 4 + size;
	if(need > impl->sample_buf_cap)
	{
		size_t cap = impl->sample_buf_cap ? impl->sample_buf_cap : 64 * 1024;
		while(cap < need)
			cap *= 2;
		uint8_t *nb = realloc(impl->sample_buf, cap);
		if(!nb)
		{
			ctx->overflow = true;
			return;
		}
		impl->sample_buf = nb;
		impl->sample_buf_cap = cap;
	}
	uint8_t *p = impl->sample_buf + ctx->sample_size;
	p[0] = (uint8_t)(size >> 24);
	p[1] = (uint8_t)(size >> 16);
	p[2] = (uint8_t)(size >> 8);
	p[3] = (uint8_t)size;
	memcpy(p + 4, nal, size);
	ctx->sample_size = need;
}

/* ITU-T H.273 numbers from the CoreVideo attachment strings. 2 = unspecified. */
static uint8_t cicp_primaries(CFTypeRef v)
{
	if(!v || CFGetTypeID(v) != CFStringGetTypeID())
		return 2;
	if(CFEqual(v, kCVImageBufferColorPrimaries_ITU_R_709_2))
		return 1;
	if(CFEqual(v, kCVImageBufferColorPrimaries_ITU_R_2020))
		return 9;
	if(CFEqual(v, kCVImageBufferColorPrimaries_SMPTE_C))
		return 6;
	if(CFEqual(v, kCVImageBufferColorPrimaries_EBU_3213))
		return 5;
	return 2;
}

static uint8_t cicp_transfer(CFTypeRef v)
{
	if(!v || CFGetTypeID(v) != CFStringGetTypeID())
		return 2;
	if(CFEqual(v, kCVImageBufferTransferFunction_ITU_R_709_2))
		return 1;
	if(CFEqual(v, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ))
		return 16;
	if(CFEqual(v, kCVImageBufferTransferFunction_ITU_R_2100_HLG))
		return 18;
	if(CFEqual(v, kCVImageBufferTransferFunction_ITU_R_2020))
		return 14;
	return 2;
}

static uint8_t cicp_matrix(CFTypeRef v)
{
	if(!v || CFGetTypeID(v) != CFStringGetTypeID())
		return 2;
	if(CFEqual(v, kCVImageBufferYCbCrMatrix_ITU_R_709_2))
		return 1;
	if(CFEqual(v, kCVImageBufferYCbCrMatrix_ITU_R_2020))
		return 9;
	if(CFEqual(v, kCVImageBufferYCbCrMatrix_ITU_R_601_4))
		return 6;
	return 2;
}

static uint32_t be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }
static uint16_t be16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[0] << 8) | p[1]); }

static void fill_color(ChiakiVideoColor *c, CVPixelBufferRef pb)
{
	memset(c, 0, sizeof(*c));
	CFTypeRef v;
	v = CVBufferCopyAttachment(pb, kCVImageBufferColorPrimariesKey, NULL);
	c->color_primaries = cicp_primaries(v);
	if(v) CFRelease(v);
	v = CVBufferCopyAttachment(pb, kCVImageBufferTransferFunctionKey, NULL);
	c->transfer_characteristics = cicp_transfer(v);
	if(v) CFRelease(v);
	v = CVBufferCopyAttachment(pb, kCVImageBufferYCbCrMatrixKey, NULL);
	c->matrix_coefficients = cicp_matrix(v);
	if(v) CFRelease(v);

	OSType fmt = CVPixelBufferGetPixelFormatType(pb);
	c->full_range = fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
		|| fmt == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;

	/* Mastering display: 24 bytes, big endian, in the order of the H.265 SEI (G, B, R). */
	v = CVBufferCopyAttachment(pb, kCVImageBufferMasteringDisplayColorVolumeKey, NULL);
	if(v && CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength(v) == 24)
	{
		const uint8_t *p = CFDataGetBytePtr(v);
		static const int sei_index_of_rgb[3] = { 2, 0, 1 }; /* R is SEI index 2, G 0, B 1 */
		for(int i = 0; i < 3; i++)
		{
			c->hdr_metadata.display_primaries_x[i] = be16(p + sei_index_of_rgb[i] * 4);
			c->hdr_metadata.display_primaries_y[i] = be16(p + sei_index_of_rgb[i] * 4 + 2);
		}
		c->hdr_metadata.white_point_x = be16(p + 12);
		c->hdr_metadata.white_point_y = be16(p + 14);
		c->hdr_metadata.max_display_mastering_luminance = be32(p + 16);
		c->hdr_metadata.min_display_mastering_luminance = be32(p + 20);
		c->has_hdr_metadata = true;
	}
	if(v) CFRelease(v);
	v = CVBufferCopyAttachment(pb, kCVImageBufferContentLightLevelInfoKey, NULL);
	if(v && CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength(v) == 4)
	{
		const uint8_t *p = CFDataGetBytePtr(v);
		c->hdr_metadata.max_cll = be16(p);
		c->hdr_metadata.max_fall = be16(p + 2);
		c->has_hdr_metadata = true;
	}
	if(v) CFRelease(v);
}

static void output_cb(void *refcon, void *frame_refcon, OSStatus status, VTDecodeInfoFlags flags,
	CVImageBufferRef image, CMTime pts, CMTime duration)
{
	ChiakiVtDecoder *d = refcon;
	if(status != noErr || !image)
	{
		atomic_fetch_add(&d->impl->decode_errors, 1);
		CHIAKI_LOGW(d->log, "VideoToolbox decode failed: sample %lu, status %d, flags 0x%x, image %p",
			(unsigned long)(uintptr_t)frame_refcon, (int)status, (unsigned)flags, (void *)image);
		return;
	}
	ChiakiVideoFrame frame;
	memset(&frame, 0, sizeof(frame));
	frame.pixel_buffer = (CVPixelBufferRef)CVPixelBufferRetain(image);
	frame.pts = CMTIME_IS_VALID(pts) ? CMTimeGetSeconds(pts) : 0.0;
	frame.duration = CMTIME_IS_VALID(duration) ? CMTimeGetSeconds(duration) : 0.0;
	fill_color(&frame.color, image);
	if(d->frame_cb)
		d->frame_cb(&frame, d->frame_cb_user);
	else
		chiaki_video_frame_release(&frame);
}

static void destroy_session(ChiakiVtDecoderImpl *impl)
{
	if(impl->session)
	{
		VTDecompressionSessionWaitForAsynchronousFrames(impl->session);
		VTDecompressionSessionInvalidate(impl->session);
		CFRelease(impl->session);
		impl->session = NULL;
	}
	if(impl->format)
	{
		CFRelease(impl->format);
		impl->format = NULL;
	}
}

static void cf_dict_set_int(CFMutableDictionaryRef dict, CFStringRef key, int32_t value)
{
	CFNumberRef n = CFNumberCreate(NULL, kCFNumberSInt32Type, &value);
	CFDictionarySetValue(dict, key, n);
	CFRelease(n);
}

/* The format description from the stored parameter sets, or NULL if a set is missing. */
static CMVideoFormatDescriptionRef create_format(ChiakiVtDecoder *d)
{
	ChiakiVtDecoderImpl *impl = d->impl;
	CMVideoFormatDescriptionRef format = NULL;
	OSStatus st;
	if(codec_is_hevc(d->codec))
	{
		if(!impl->ps[0].size || !impl->ps[1].size || !impl->ps[2].size)
			return NULL;
		const uint8_t *sets[3] = { impl->ps[0].data, impl->ps[1].data, impl->ps[2].data };
		size_t sizes[3] = { impl->ps[0].size, impl->ps[1].size, impl->ps[2].size };
		st = CMVideoFormatDescriptionCreateFromHEVCParameterSets(NULL, 3, sets, sizes, 4, NULL, &format);
	}
	else
	{
		if(!impl->ps[1].size || !impl->ps[2].size)
			return NULL;
		const uint8_t *sets[2] = { impl->ps[1].data, impl->ps[2].data };
		size_t sizes[2] = { impl->ps[1].size, impl->ps[2].size };
		st = CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL, 2, sets, sizes, 4, &format);
	}
	if(st != noErr)
	{
		CHIAKI_LOGE(d->log, "VideoToolbox: format description from parameter sets failed: %d", (int)st);
		return NULL;
	}
	return format;
}

static bool format_is_full_range(CMVideoFormatDescriptionRef format)
{
	CFTypeRef v = CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_FullRangeVideo);
	return v && CFGetTypeID(v) == CFBooleanGetTypeID() && CFBooleanGetValue(v);
}

/* Makes a new session for impl->format. */
static bool create_session(ChiakiVtDecoder *d)
{
	ChiakiVtDecoderImpl *impl = d->impl;
	bool ten_bit = d->codec == CHIAKI_CODEC_H265_HDR;
	bool full_range = format_is_full_range(impl->format);
	OSType pixel_format = ten_bit
		? (full_range ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
		: (full_range ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);

	CFMutableDictionaryRef attrs = CFDictionaryCreateMutable(NULL, 0,
		&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	cf_dict_set_int(attrs, kCVPixelBufferPixelFormatTypeKey, (int32_t)pixel_format);
	CFDictionarySetValue(attrs, kCVPixelBufferMetalCompatibilityKey, kCFBooleanTrue);
	CFDictionaryRef iosurface = CFDictionaryCreate(NULL, NULL, NULL, 0,
		&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDictionarySetValue(attrs, kCVPixelBufferIOSurfacePropertiesKey, iosurface);
	CFRelease(iosurface);

	VTDecompressionOutputCallbackRecord cb = { output_cb, d };
	OSStatus st = VTDecompressionSessionCreate(NULL, impl->format, NULL, attrs, &cb, &impl->session);
	CFRelease(attrs);
	if(st != noErr)
	{
		CHIAKI_LOGE(d->log, "VTDecompressionSessionCreate failed: %d", (int)st);
		impl->session = NULL;
		return false;
	}
	CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(impl->format);
	CHIAKI_LOGI(d->log, "VideoToolbox session created: %dx%d, %s, %s range", (int)dim.width, (int)dim.height,
		ten_bit ? "10 bit" : "8 bit", full_range ? "full" : "video");
	return true;
}

/*
 * Called when a parameter set changed or there is no session. Keeps the session if only the
 * PPS changed and VideoToolbox accepts the new format description. Otherwise it waits for
 * the frames in flight and makes a new session.
 */
static bool update_session(ChiakiVtDecoder *d)
{
	ChiakiVtDecoderImpl *impl = d->impl;
	bool sps_changed = impl->ps_changed[0] || impl->ps_changed[1];
	memset(impl->ps_changed, 0, sizeof(impl->ps_changed));

	CMVideoFormatDescriptionRef format = create_format(d);
	if(!format)
		return false;
	if(impl->session && !sps_changed
		&& VTDecompressionSessionCanAcceptFormatDescription(impl->session, format))
	{
		CFRelease(impl->format);
		impl->format = format;
		CHIAKI_LOGI(d->log, "VideoToolbox session kept for the new PPS");
		return true;
	}
	destroy_session(impl);
	impl->format = format;
	return create_session(d);
}

CHIAKI_EXPORT ChiakiErrorCode chiaki_vt_decoder_init(ChiakiVtDecoder *d, ChiakiLog *log, ChiakiCodec codec,
	unsigned int max_fps, ChiakiVtFrameCallback cb, void *user)
{
	memset(d, 0, sizeof(*d));
	d->log = log;
	d->codec = codec;
	d->max_fps = max_fps;
	d->frame_cb = cb;
	d->frame_cb_user = user;
	d->impl = calloc(1, sizeof(ChiakiVtDecoderImpl));
	if(!d->impl)
		return CHIAKI_ERR_MEMORY;
	atomic_init(&d->impl->decode_errors, 0);
	return CHIAKI_ERR_SUCCESS;
}

CHIAKI_EXPORT void chiaki_vt_decoder_fini(ChiakiVtDecoder *d)
{
	if(!d->impl)
		return;
	destroy_session(d->impl);
	free(d->impl->sample_buf);
	free(d->impl);
	d->impl = NULL;
}

CHIAKI_EXPORT bool chiaki_vt_decoder_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost,
	bool frame_recovered, void *user)
{
	(void)frames_lost;
	(void)frame_recovered;
	ChiakiVtDecoder *d = user;
	ChiakiVtDecoderImpl *impl = d->impl;
	if(!impl)
		return false;

	NalCtx ctx = { d, 0, false };
	for_each_nal(buf, buf_size, handle_nal, &ctx);
	if(ctx.overflow)
		return false;

	if(impl->ps_changed[0] || impl->ps_changed[1] || impl->ps_changed[2] || !impl->session)
	{
		if(!update_session(d))
			return false;
	}
	if(!ctx.sample_size)
		return true; /* parameter sets only */

	CMBlockBufferRef block = NULL;
	OSStatus st = CMBlockBufferCreateWithMemoryBlock(NULL, NULL, ctx.sample_size, NULL, NULL, 0,
		ctx.sample_size, kCMBlockBufferAssureMemoryNowFlag, &block);
	if(st != noErr)
		return false;
	st = CMBlockBufferReplaceDataBytes(impl->sample_buf, block, 0, ctx.sample_size);
	if(st != noErr)
	{
		CFRelease(block);
		return false;
	}

	int32_t fps = d->max_fps > 0 ? (int32_t)d->max_fps : 60;
	CMSampleTimingInfo timing = {
		.duration = CMTimeMake(1, fps),
		.presentationTimeStamp = CMTimeMake((int64_t)impl->frame_index, fps),
		.decodeTimeStamp = kCMTimeInvalid
	};
	void *frame_refcon = (void *)(uintptr_t)impl->frame_index;
	impl->frame_index++;
	CMSampleBufferRef sample = NULL;
	size_t sample_size = ctx.sample_size;
	st = CMSampleBufferCreateReady(NULL, block, impl->format, 1, 1, &timing, 1, &sample_size, &sample);
	CFRelease(block);
	if(st != noErr)
		return false;

	VTDecodeInfoFlags info = 0;
	st = VTDecompressionSessionDecodeFrame(impl->session, sample,
		kVTDecodeFrame_EnableAsynchronousDecompression, frame_refcon, &info);
	CFRelease(sample);
	if(st != noErr)
	{
		CHIAKI_LOGW(d->log, "VTDecompressionSessionDecodeFrame failed: %d", (int)st);
		return false;
	}
	return true;
}
