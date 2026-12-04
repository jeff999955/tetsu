// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

/*
 * The decoded video frame of the native video path (contract C1 of
 * docs/native-video/README.md).
 *
 * Producers: the VideoToolbox decoder (chiaki/vtdecoder.h) and the FFmpeg adapter in
 * macos/Sources/Session/VideoPath.swift. Consumer: the Metal renderer
 * (macos/RenderMetal/include/chiaki_metal_render.h).
 *
 * Ownership: the consumer owns the frame and calls chiaki_video_frame_release() once.
 */

#ifndef CHIAKI_VIDEOFRAME_H
#define CHIAKI_VIDEOFRAME_H

#include <chiaki/common.h>

#include <CoreVideo/CoreVideo.h>

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * HDR10 static metadata: SMPTE ST 2086 mastering display and CTA-861.3 content light level.
 * The units are those of the H.265 SEI messages (and of AVMasteringDisplayMetadata scaled
 * to integers).
 */
typedef struct chiaki_video_hdr_metadata_t
{
	/* Display primaries, in the order red, green, blue. Units of 0.00002 (CIE 1931 xy). */
	uint16_t display_primaries_x[3];
	uint16_t display_primaries_y[3];
	/* White point, units of 0.00002 (CIE 1931 xy). */
	uint16_t white_point_x;
	uint16_t white_point_y;
	/* Mastering display luminance, units of 0.0001 cd/m². */
	uint32_t max_display_mastering_luminance;
	uint32_t min_display_mastering_luminance;
	/* Content light level, cd/m². 0 means unknown. */
	uint16_t max_cll;
	uint16_t max_fall;
} ChiakiVideoHdrMetadata;

/*
 * Colour description of a frame. The three CICP values are the numbers of ITU-T H.273
 * (the same numbers as FFmpeg's AVCOL_PRI_*, AVCOL_TRC_* and AVCOL_SPC_*).
 * 2 means "unspecified".
 */
typedef struct chiaki_video_color_t
{
	uint8_t color_primaries;          /* 1 = BT.709, 9 = BT.2020 */
	uint8_t transfer_characteristics; /* 1 = BT.709, 16 = PQ (SMPTE ST 2084), 18 = HLG */
	uint8_t matrix_coefficients;      /* 1 = BT.709, 9 = BT.2020 non-constant luminance */
	bool full_range;                  /* false: video (limited) range */
	bool has_hdr_metadata;            /* true if hdr_metadata holds values */
	ChiakiVideoHdrMetadata hdr_metadata;
} ChiakiVideoColor;

typedef struct chiaki_video_frame_t
{
	CVPixelBufferRef pixel_buffer; /* retained; NV12 (8 bit) or P010 (10 bit), bi-planar */
	double pts;                    /* seconds, monotonic */
	double duration;               /* seconds */
	int32_t frames_lost;           /* since the previous frame */
	bool recovered;
	ChiakiVideoColor color;        /* primaries, transfer, matrix, full_range, hdr metadata */
} ChiakiVideoFrame;

/* CVPixelBufferRelease on pixel_buffer (if not NULL), then sets the whole frame to zero. */
CHIAKI_EXPORT void chiaki_video_frame_release(ChiakiVideoFrame *frame);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_VIDEOFRAME_H */
