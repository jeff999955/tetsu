// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

/*
 * VideoToolbox decoder (contract C2 of docs/native-video/README.md).
 *
 * The chain: Annex B sample -> NAL units -> parameter sets (CMVideoFormatDescription) and an
 * AVCC sample -> asynchronous VTDecompressionSession -> CVPixelBuffer (NV12 or P010) ->
 * ChiakiVideoFrame to the frame callback, on a VideoToolbox thread.
 *
 * - Parameter sets: a VPS or SPS change makes a new session. A PPS-only change keeps the
 *   session if VideoToolbox accepts the new format description.
 * - pts and duration: the synthetic clock of chiaki_ffmpeg_decoder (sample arrival time and
 *   max_fps), in microseconds.
 * - Colour: CICP from the pixel buffer attachments (from the VUI), else from the format
 *   description. HDR10 static metadata from the SEI messages 137 and 144, which VideoToolbox
 *   does not pass on. The last values stay for the later frames.
 * - The per-sample values (frames_lost, recovered, HDR metadata) go to the output callback
 *   through a ring indexed by sourceFrameRefCon.
 * - Packet loss (D-2, D-3 of docs/native-video/README.md): every sample that lib/ delivers is
 *   decoded, also with frames_lost > 0 (lib/ repairs the references). After a VideoToolbox
 *   decode error, the output callback drops the frames until an IDR decodes, and the sample
 *   callback skips the samples until the next IDR and returns false for them. The error
 *   arrives late (asynchronous decode), so the next sample returns false. The frames that
 *   were dropped count in frames_lost of the next frame.
 */

#include <chiaki/vtdecoder.h>

#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CoreMedia.h>
#include <VideoToolbox/VideoToolbox.h>

#include <chiaki/time.h>

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define VT_PS_MAX 1024
#define VT_PS_SLOTS 3 /* VPS (HEVC only), SPS, PPS */
/* Samples in flight. VideoToolbox in real time holds one or two. */
#define VT_RING_SIZE 64

typedef struct vt_param_set_t
{
	uint8_t data[VT_PS_MAX];
	size_t size;
} VtParamSet;

/* What the output callback needs to know about one sample. */
typedef struct vt_sample_info_t
{
	int32_t frames_lost;
	bool recovered;
	bool idr;
	ChiakiVideoColor color; /* CICP and range from the format description, HDR10 from the SEI */
} VtSampleInfo;

struct chiaki_vt_decoder_impl_t
{
	VTDecompressionSessionRef session;
	CMVideoFormatDescriptionRef format;
	VtParamSet ps[VT_PS_SLOTS];
	bool ps_changed[VT_PS_SLOTS];
	uint8_t *sample_buf; /* AVCC (4 byte length) copy of the slice NAL units */
	size_t sample_buf_cap;
	ChiakiVideoColor format_color; /* CICP and range of the current format description */
	bool has_hdr;                  /* hdr holds the last HDR10 SEI values */
	ChiakiVideoHdrMetadata hdr;

	/* Synthetic clock, as in chiaki_ffmpeg_decoder (microseconds). */
	int64_t clock_pts_us;
	double clock_frame_duration_us;
	double clock_candidate_duration_us;
	int clock_candidate_count;
	uint64_t clock_last_sample_time_us;

	uint64_t sample_index; /* sourceFrameRefCon of the next sample */
	VtSampleInfo ring[VT_RING_SIZE];
	atomic_int decode_errors;

	/* Packet loss. Sample thread: */
	bool waiting_for_idr;   /* skip samples until the next IDR */
	int32_t pending_lost;   /* skipped samples, for frames_lost of the next sample */
	uint64_t last_idr_index; /* sample index of the last IDR sent to VideoToolbox */
	uint64_t seen_error;     /* the value of error_index that the sample thread has handled */
	/* Shared between the output callback and the sample thread: */
	_Atomic uint64_t error_index; /* sample index + 1 of the last decode error, 0: none */
	atomic_bool cb_dropping;   /* the output callback drops frames until an IDR decodes */
	atomic_int cb_dropped;     /* frames the output callback dropped, for the next frame */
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
	bool idr;
} NalCtx;

/* IDR or other random access point: H.264 type 5, HEVC types 16 to 21 (BLA, IDR, CRA). */
static bool nal_is_idr(ChiakiCodec codec, const uint8_t *nal)
{
	if(codec_is_hevc(codec))
	{
		int t = (nal[0] >> 1) & 0x3f;
		return t >= 16 && t <= 21;
	}
	return (nal[0] & 0x1f) == 5;
}

static bool nal_is_sei(ChiakiCodec codec, const uint8_t *nal)
{
	if(codec_is_hevc(codec))
		return ((nal[0] >> 1) & 0x3f) == 39; /* prefix SEI */
	return (nal[0] & 0x1f) == 6;
}

static uint32_t be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }
static uint16_t be16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[0] << 8) | p[1]); }

/* SMPTE ST 2086 payload (H.265 D.2.28, H.264 D.1.29): primaries in the order G, B, R. */
static void parse_mastering_display(ChiakiVideoHdrMetadata *m, const uint8_t *p)
{
	static const int sei_index_of_rgb[3] = { 2, 0, 1 };
	for(int i = 0; i < 3; i++)
	{
		m->display_primaries_x[i] = be16(p + sei_index_of_rgb[i] * 4);
		m->display_primaries_y[i] = be16(p + sei_index_of_rgb[i] * 4 + 2);
	}
	m->white_point_x = be16(p + 12);
	m->white_point_y = be16(p + 14);
	m->max_display_mastering_luminance = be32(p + 16);
	m->min_display_mastering_luminance = be32(p + 20);
}

/*
 * Reads the SEI messages of one SEI NAL unit. Keeps the values of 137 (mastering display
 * colour volume) and 144 (content light level). The other messages are skipped.
 */
static void parse_sei(ChiakiVtDecoderImpl *impl, const uint8_t *nal, size_t size, size_t header_size)
{
	/* RBSP: the payload without emulation prevention bytes. SEI NAL units are small. */
	uint8_t rbsp[1024];
	size_t n = 0, zeros = 0;
	for(size_t i = header_size; i < size && n < sizeof(rbsp); i++)
	{
		if(zeros >= 2 && nal[i] == 3)
		{
			zeros = 0;
			continue;
		}
		zeros = nal[i] == 0 ? zeros + 1 : 0;
		rbsp[n++] = nal[i];
	}

	size_t p = 0;
	while(p + 2 <= n && rbsp[p] != 0x80) /* 0x80: rbsp_trailing_bits */
	{
		unsigned type = 0, len = 0;
		while(p < n && rbsp[p] == 0xff)
			type += rbsp[p++];
		if(p >= n)
			return;
		type += rbsp[p++];
		while(p < n && rbsp[p] == 0xff)
			len += rbsp[p++];
		if(p >= n)
			return;
		len += rbsp[p++];
		if(p + len > n)
			return;
		if(type == 137 && len >= 24)
		{
			parse_mastering_display(&impl->hdr, rbsp + p);
			impl->has_hdr = true;
		}
		else if(type == 144 && len >= 4)
		{
			impl->hdr.max_cll = be16(rbsp + p);
			impl->hdr.max_fall = be16(rbsp + p + 2);
			impl->has_hdr = true;
		}
		p += len;
	}
}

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
	if(nal_is_sei(ctx->d->codec, nal))
		parse_sei(impl, nal, size, codec_is_hevc(ctx->d->codec) ? 2 : 1);
	if(nal_is_idr(ctx->d->codec, nal))
		ctx->idr = true;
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

/*
 * The colour of a decoded frame. CICP: the pixel buffer attachments (VideoToolbox sets them
 * from the VUI), else the values of the format description in info. Range: the pixel format.
 * HDR10: the attachments if VideoToolbox ever sets them, else the SEI values in info.
 */
static void fill_color(ChiakiVideoColor *c, CVPixelBufferRef pb, const VtSampleInfo *info)
{
	*c = info->color;
	CFTypeRef v;
	uint8_t x;
	v = CVBufferCopyAttachment(pb, kCVImageBufferColorPrimariesKey, NULL);
	if((x = cicp_primaries(v)) != 2)
		c->color_primaries = x;
	if(v) CFRelease(v);
	v = CVBufferCopyAttachment(pb, kCVImageBufferTransferFunctionKey, NULL);
	if((x = cicp_transfer(v)) != 2)
		c->transfer_characteristics = x;
	if(v) CFRelease(v);
	v = CVBufferCopyAttachment(pb, kCVImageBufferYCbCrMatrixKey, NULL);
	if((x = cicp_matrix(v)) != 2)
		c->matrix_coefficients = x;
	if(v) CFRelease(v);

	OSType fmt = CVPixelBufferGetPixelFormatType(pb);
	c->full_range = fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
		|| fmt == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;

	v = CVBufferCopyAttachment(pb, kCVImageBufferMasteringDisplayColorVolumeKey, NULL);
	if(v && CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength(v) == 24)
	{
		parse_mastering_display(&c->hdr_metadata, CFDataGetBytePtr(v));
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

/* CICP and range of a format description (the same strings as the CoreVideo attachments). */
static void format_color(ChiakiVideoColor *c, CMVideoFormatDescriptionRef format)
{
	memset(c, 0, sizeof(*c));
	c->color_primaries = cicp_primaries(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_ColorPrimaries));
	c->transfer_characteristics = cicp_transfer(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_TransferFunction));
	c->matrix_coefficients = cicp_matrix(CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_YCbCrMatrix));
	CFTypeRef v = CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_FullRangeVideo);
	c->full_range = v && CFGetTypeID(v) == CFBooleanGetTypeID() && CFBooleanGetValue(v);
}

static void output_cb(void *refcon, void *frame_refcon, OSStatus status, VTDecodeInfoFlags flags,
	CVImageBufferRef image, CMTime pts, CMTime duration)
{
	ChiakiVtDecoder *d = refcon;
	uint64_t index = (uint64_t)(uintptr_t)frame_refcon;
	const VtSampleInfo *info = &d->impl->ring[index % VT_RING_SIZE];
	ChiakiVtDecoderImpl *impl = d->impl;
	if(status != noErr || !image)
	{
		atomic_fetch_add(&impl->decode_errors, 1);
		atomic_fetch_add(&impl->cb_dropped, info->frames_lost + 1);
		atomic_store(&impl->cb_dropping, true);
		atomic_store(&impl->error_index, index + 1);
		CHIAKI_LOGW(d->log, "VideoToolbox decode failed: sample %llu, status %d, flags 0x%x",
			(unsigned long long)index, (int)status, (unsigned)flags);
		return;
	}
	if(atomic_load(&impl->cb_dropping))
	{
		if(!info->idr)
		{
			/* Decoded from broken references: drop it. */
			atomic_fetch_add(&impl->cb_dropped, info->frames_lost + 1);
			return;
		}
		/* The IDR decoded: the stream is whole again. */
		atomic_store(&impl->cb_dropping, false);
	}
	ChiakiVideoFrame frame;
	memset(&frame, 0, sizeof(frame));
	frame.pixel_buffer = (CVPixelBufferRef)CVPixelBufferRetain(image);
	frame.pts = CMTIME_IS_VALID(pts) ? CMTimeGetSeconds(pts) : 0.0;
	frame.duration = CMTIME_IS_VALID(duration) ? CMTimeGetSeconds(duration) : 0.0;
	frame.frames_lost = info->frames_lost + atomic_exchange(&impl->cb_dropped, 0);
	frame.recovered = info->recovered;
	fill_color(&frame.color, image, info);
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
		format_color(&impl->format_color, format);
		CHIAKI_LOGI(d->log, "VideoToolbox session kept for the new PPS");
		return true;
	}
	destroy_session(impl);
	impl->format = format;
	format_color(&impl->format_color, format);
	return create_session(d);
}

static double default_frame_duration_us(unsigned int max_fps)
{
	double fps = max_fps > 0 ? (double)max_fps : 60.0;
	return 1000000.0 / fps;
}

/*
 * The synthetic clock of chiaki_ffmpeg_decoder_video_sample_cb: the frame duration follows
 * the sample arrival time when it differs from the current one by 20 % or more for three
 * samples in a row, clamped to [1/max_fps, 1/15] s. Lost frames move the pts forward.
 * Returns the pts of this sample and sets *duration_us.
 */
static int64_t clock_next(ChiakiVtDecoder *d, int32_t frames_lost, int64_t *duration_us)
{
	ChiakiVtDecoderImpl *impl = d->impl;
	uint64_t now = chiaki_time_now_monotonic_us();
	if(impl->clock_last_sample_time_us)
	{
		double observed = (double)(now - impl->clock_last_sample_time_us);
		int64_t delivered = (int64_t)frames_lost + 1;
		double default_duration = default_frame_duration_us(d->max_fps);
		if(delivered > 1)
			observed /= (double)delivered;
		if(observed < default_duration)
			observed = default_duration;
		else if(observed > 1000000.0 / 15.0)
			observed = 1000000.0 / 15.0;

		double candidate_diff = impl->clock_candidate_duration_us > 0.0
			? fabs(observed - impl->clock_candidate_duration_us) / impl->clock_candidate_duration_us
			: 1.0;
		double current_diff = impl->clock_frame_duration_us > 0.0
			? fabs(observed - impl->clock_frame_duration_us) / impl->clock_frame_duration_us
			: 1.0;
		if(current_diff >= 0.20)
		{
			if(candidate_diff <= 0.10)
				impl->clock_candidate_count++;
			else
			{
				impl->clock_candidate_duration_us = observed;
				impl->clock_candidate_count = 1;
			}
			if(impl->clock_candidate_count >= 3)
			{
				impl->clock_frame_duration_us = impl->clock_candidate_duration_us;
				impl->clock_candidate_count = 0;
			}
		}
		else
		{
			impl->clock_candidate_duration_us = impl->clock_frame_duration_us;
			impl->clock_candidate_count = 0;
		}
	}
	impl->clock_last_sample_time_us = now;

	int64_t duration = (int64_t)(impl->clock_frame_duration_us + 0.5);
	if(duration < 1)
		duration = 1;
	if(frames_lost > 0)
		impl->clock_pts_us += duration * (int64_t)frames_lost;
	int64_t pts = impl->clock_pts_us;
	impl->clock_pts_us += duration;
	*duration_us = duration;
	return pts;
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
	atomic_init(&d->impl->error_index, 0);
	atomic_init(&d->impl->cb_dropping, false);
	atomic_init(&d->impl->cb_dropped, 0);
	d->impl->clock_frame_duration_us = default_frame_duration_us(max_fps);
	d->impl->clock_candidate_duration_us = d->impl->clock_frame_duration_us;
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
	ChiakiVtDecoder *d = user;
	ChiakiVtDecoderImpl *impl = d->impl;
	if(!impl)
		return false;

	NalCtx ctx = { d, 0, false, false };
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

	int64_t duration_us;
	int64_t pts_us = clock_next(d, frames_lost, &duration_us);

	/*
	 * D-2, D-3: a decode error (reported late) makes this sample and all until the IDR fail.
	 * An error of a sample before the last IDR that was sent does not count: that IDR
	 * repairs the stream (the output callback drops the frames up to it).
	 */
	uint64_t error_index = atomic_load(&impl->error_index);
	bool error = error_index != impl->seen_error && error_index - 1 >= impl->last_idr_index;
	impl->seen_error = error_index;
	if(error && !impl->waiting_for_idr)
	{
		impl->waiting_for_idr = true;
		CHIAKI_LOGW(d->log, "VideoToolbox decode error: dropping frames until the next IDR frame");
	}
	if(impl->waiting_for_idr)
	{
		if(!ctx.idr)
		{
			impl->pending_lost += frames_lost + 1;
			return false;
		}
		/* Let the frames in flight finish first: their late errors and drops then belong
		 * to the time before this IDR. Only on the error path, for one or two frames. */
		VTDecompressionSessionWaitForAsynchronousFrames(impl->session);
		impl->seen_error = atomic_load(&impl->error_index);
		impl->waiting_for_idr = false;
		CHIAKI_LOGI(d->log, "VideoToolbox: IDR frame, resuming decode");
	}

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

	CMSampleTimingInfo timing = {
		.duration = CMTimeMake(duration_us, 1000000),
		.presentationTimeStamp = CMTimeMake(pts_us, 1000000),
		.decodeTimeStamp = kCMTimeInvalid
	};

	uint64_t index = impl->sample_index++;
	if(ctx.idr)
		impl->last_idr_index = index;
	VtSampleInfo *info = &impl->ring[index % VT_RING_SIZE];
	info->frames_lost = frames_lost + impl->pending_lost;
	impl->pending_lost = 0;
	info->recovered = frame_recovered;
	info->idr = ctx.idr;
	info->color = impl->format_color;
	info->color.has_hdr_metadata = impl->has_hdr;
	if(impl->has_hdr)
		info->color.hdr_metadata = impl->hdr;
	void *frame_refcon = (void *)(uintptr_t)index;
	CMSampleBufferRef sample = NULL;
	size_t sample_size = ctx.sample_size;
	st = CMSampleBufferCreateReady(NULL, block, impl->format, 1, 1, &timing, 1, &sample_size, &sample);
	CFRelease(block);
	if(st != noErr)
		return false;

	VTDecodeInfoFlags info_flags = 0;
	st = VTDecompressionSessionDecodeFrame(impl->session, sample,
		kVTDecodeFrame_EnableAsynchronousDecompression, frame_refcon, &info_flags);
	CFRelease(sample);
	if(st != noErr)
	{
		CHIAKI_LOGW(d->log, "VTDecompressionSessionDecodeFrame failed: %d", (int)st);
		impl->pending_lost += info->frames_lost + 1;
		impl->waiting_for_idr = true;
		return false;
	}
	return true;
}
