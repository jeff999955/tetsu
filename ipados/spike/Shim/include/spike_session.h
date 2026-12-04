/*
 * The C side of ChiakiSpike.app (docs/ipados/S-spike.md, step 5).
 *
 * It runs one lib/ session (chiaki_session_*) with the VideoToolbox decoder
 * (chiaki_vt_decoder_*) and counts the decoded frames. The Swift side polls it once per
 * second: no lib/ callback ever calls into Swift, and no frame goes to the main actor.
 * No sound, no input, no rendering: the frames are counted and released.
 */

#ifndef CHIAKI_SPIKE_SESSION_H
#define CHIAKI_SPIKE_SESSION_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct spike_session_t SpikeSession;

typedef struct spike_stats_t
{
	bool connected;          /* CHIAKI_EVENT_CONNECTED came */
	bool quit;               /* CHIAKI_EVENT_QUIT came */
	char quit_text[256];     /* the quit reason, when quit */
	uint64_t frames_decoded; /* frames out of VideoToolbox */
	int64_t frames_lost;     /* sum of frames_lost of the decoded frames */
	uint32_t width;          /* of the last frame, pixels */
	uint32_t height;
	uint32_t pixel_format;   /* CVPixelBuffer format of the last frame (FourCC) */
	char codec[16];          /* the codec asked for: "H264" or "H265" */
} SpikeStats;

/*
 * Starts a session to host (an IP address or a host name). regist_key and morning are the
 * rp_regist_key and rp_key of the registered host, 16 bytes each.
 * Returns NULL on failure, with a message in err.
 */
SpikeSession *spike_session_start(const char *host, bool ps5,
	const uint8_t *regist_key, size_t regist_key_size,
	const uint8_t *morning, size_t morning_size,
	char *err, size_t err_size);

void spike_session_get_stats(SpikeSession *s, SpikeStats *out);

/* Moves the log lines collected since the last call into buf (NUL-terminated, lines end
 * with \n). Returns the number of bytes written, without the NUL. */
size_t spike_session_drain_log(SpikeSession *s, char *buf, size_t buf_size);

/* Stops the session, waits for its thread and frees everything. Blocks: call it off the
 * main thread. */
void spike_session_stop(SpikeSession *s);

#ifdef __cplusplus
}
#endif

#endif /* CHIAKI_SPIKE_SESSION_H */
