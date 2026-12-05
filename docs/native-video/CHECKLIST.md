# Native video: owner acceptance checklist

Run each line with `native`. Compare with `placebo` on the same PS5 and screen.
Mark a line `[x]` when it passes. Write a problem in `feedback.md` (not committed).

## 1. Start and stream
- [x] 1.1 1080p60 H.264 stream starts. Picture and sound are correct. (2026-12-04: Native about equal to Placebo; both better than FFmpeg + Metal.)
- [-] 1.2 4K HEVC stream starts. (Not applicable: the app and the PS5 offer at most 1080p60.)
- [x] 1.3 HDR game: the picture is HDR on the MacBook screen. No washed-out colours. (2026-12-04: Native HDR, Metal EDR PQ, is much better than Placebo.)
- [x] 1.4 Window resize and full screen: no black frame, no stretch error. (2026-12-04: no problem.)
- [x] 1.5 Render modes normal, zoom, stretch. (2026-12-04: no problem.)

## 2. Picture
- [x] 2.1 Sharpness with MetalFX is as good as `ewa_lanczossharp`. (2026-12-04: MetalFX is better than Placebo.)
- [x] 2.2 Deband removes banding in dark gradients. (2026-12-04: looks good.)
- [x] 2.3 Colour adjustment works. (2026-12-04: the first ranges changed too much. Task TSK-406 gave perceptual ranges and the double-click reset. The owner tested TSK-406: passes.)

## 3. Timing
- [x] 3.1 Latency in the stats overlay is the same or lower than `placebo`. (2026-12-04: equal to Placebo.)
- [-] 3.2 No stutter in a 120 Hz game on a 120 Hz screen. (Not applicable: at most 60 fps.)

## 4. Errors
- [x] 4.1 Packet loss: the picture recovers in under 1 s. No frozen frame. (2026-12-04, with "Request IDR Frame on FEC Failure" on: 41 of 41 and 31 of 31 keyframe requests answered; recovery in a few frames.)
- [x] 4.2 Stream end and a new stream: no crash, no leak in Activity Monitor. (2026-12-04: 3 streams in one app run; memory is freed; under 1 GB, about 10 % GPU at 1080p60 HDR. Reconnect hammers the PS5 with about 350 retries 6 ms apart: task TSK-406.)

## Notes from the owner's test (2026-12-04)

- Packet loss (4.1): without keyframe requests, Native shows broken pixels and Placebo (FFmpeg HEVC)
  freezes ("Error constructing the frame RPS", about 420 skipped frames). With "Request IDR Frame on
  FEC Failure" on, both recover fast. Error concealment is the owner's own work (README DEC-417).
- The pipeline setting applies at the next stream. Metal renderer settings apply live.
