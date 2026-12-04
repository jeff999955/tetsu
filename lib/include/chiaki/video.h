// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#ifndef CHIAKI_VIDEO_H
#define CHIAKI_VIDEO_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct chiaki_video_profile_t
{
	unsigned int width;
	unsigned int height;
	size_t header_sz;
	uint8_t *header;
} ChiakiVideoProfile;

/**
 * Zero bytes after each video sample that lib/ passes to a ChiakiVideoSampleCallback
 * (chiaki/session.h). The VideoToolbox decoder copies each sample and does not need them;
 * the callback contract still promises them.
 */
#define CHIAKI_VIDEO_BUFFER_PADDING_SIZE 64

#ifdef __cplusplus
}
#endif

#endif // CHIAKI_VIDEO_H
