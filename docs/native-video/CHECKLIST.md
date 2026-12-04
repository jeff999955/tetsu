# Native video: owner acceptance checklist

Run each line with `native`. Compare with `placebo` on the same PS5 and screen.
Mark a line `[x]` when it passes. Write a problem in `feedback.md` (not committed).

## 1. Start and stream
- [ ] 1.1 1080p60 H.264 stream starts. Picture and sound are correct.
- [ ] 1.2 4K HEVC stream starts.
- [ ] 1.3 HDR game: the picture is HDR on the MacBook screen. No washed-out colours.
- [ ] 1.4 Window resize and full screen: no black frame, no stretch error.
- [ ] 1.5 Render modes normal, zoom, stretch.

## 2. Picture
- [ ] 2.1 Sharpness with MetalFX is as good as `ewa_lanczossharp`.
- [ ] 2.2 Deband removes banding in dark gradients.
- [ ] 2.3 Colour adjustment works.

## 3. Timing
- [ ] 3.1 Latency in the stats overlay is the same or lower than `placebo`.
- [ ] 3.2 No stutter in a 120 Hz game on a 120 Hz screen.

## 4. Errors
- [ ] 4.1 Packet loss: the picture recovers in under 1 s. No frozen frame.
- [ ] 4.2 Stream end and a new stream: no crash, no leak in Activity Monitor.
