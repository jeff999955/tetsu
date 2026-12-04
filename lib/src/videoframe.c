// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#include <chiaki/videoframe.h>

#include <string.h>

CHIAKI_EXPORT void chiaki_video_frame_release(ChiakiVideoFrame *frame)
{
	if(!frame)
		return;
	if(frame->pixel_buffer)
		CVPixelBufferRelease(frame->pixel_buffer);
	memset(frame, 0, sizeof(*frame));
}
