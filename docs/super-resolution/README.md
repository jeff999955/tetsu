# VideoToolbox super resolution: note for the owner

Task SR adds ML super resolution on the Mac. This note tells you how to use it and what it
can do. Measured on 2026-12-05: MacBook Pro, Apple M5 Max, macOS 27.2.1.

## 1. Turn it on

1. Open Settings > Video > Metal Renderer Settings.
2. Set "Upscaler" to "VideoToolbox Super Resolution".
3. Start a stream.

The stored value is `metal_settings.upscaler = vt_super_resolution`. MetalFX Spatial stays
the default.

## 2. What it does

- The scaler works on the decoded frame, before the YUV shader. Deband, colour and HDR then
  work on the larger frame.
- The renderer uses the smallest scale factor that fills the view. If no factor is large
  enough, it uses the largest factor. MetalFX then does the remaining upscale.
- If the view is not larger than the frame, the renderer does not use super resolution.
- The ML model loads in the background. The first frames (about 0.2 s to 0.5 s) use MetalFX.
- One frame at a time goes through the scaler. A newer frame replaces a frame that waits.

## 3. The log lines

| Line | Meaning |
|---|---|
| `Metal renderer: super resolution 1280x720 to 1920x1080 factor 1.5, 420v (8 bit 4:2:0 video range) (session start 32 ms)` | Super resolution is on. |
| `Metal renderer: stats sr 1.9 ms (mean of 63 frames, max 4.8 ms)` | Time per frame. The line comes every 5 s. |
| `Metal renderer: super resolution off: <reason>; using MetalFX` | Super resolution is off. The stream uses MetalFX. |

Each reason is in the log one time.

## 4. Measured time (this Mac)

| Source | Output | Median of 30 frames |
|---|---|---|
| 1280x720, 8 bit | 1920x1080 (factor 1.5) | 2.9 ms (2.3 ms to 4.1 ms) |
| 640x352, 8 bit | 1280x704 (factor 2) | 0.6 ms |

The time adds to the latency of each frame. `chiaki-macos-tests` prints these values
again on each run.

## 5. Limits found

- **No 1080p.** The scaler takes at most 1280 pixels per side (1638400 pixels at factor
  1.5, 921600 at 2, 230400 at 4). A 1920x1080 stream uses MetalFX.
  Log: `source 1920x1080 is outside the supported sizes`.
- **Width and height must be multiples of 16.** Every frame of 960x540 and 640x360 fails
  with error -19730, although the API lists factors for these sizes. The renderer checks
  this before it starts the scaler. This rule is not in the API: I measured it with test
  buffers (`CVPixelBufferCreate`), not with decoder buffers. Check it on a real 540p
  stream. Log: `the scaler takes only widths and heights that are multiples of 16`.
- **So, of the PS5 resolutions, only 720p (1280x720) gets super resolution.** It goes to
  1920x1080 (factor 1.5). On a larger view, MetalFX does the rest.
- **No HDR.** The scaler takes only `420v` (8 bit 4:2:0 video range). 10 bit frames (HDR,
  P010) and full-range frames use MetalFX. Log: `pixel format x420 (10 bit 4:2:0 video
  range) is not supported`.
- **Factors:** 1.5, 2 and 4. The factors for a size depend on the size: 1280x720 has only
  1.5; 960x544 has 1.5 and 2.
- **A failed frame:** the renderer shows the frame without super resolution. Super
  resolution then stays off for the stream.
- **iPad:** the iOS Simulator SDK does not have the scaler. The code builds for the iPad.
  Nobody tested it on the iPad.

## 6. What to check

1. Stream at 720p with the new upscaler. Look at the picture and the latency.
2. Read the log for the `super resolution` line and the `stats sr` lines.
3. Stream at 1080p and with HDR. Make sure that the log shows the reason and that MetalFX
   works.

## 7. Possible next step

The PS5 sends 540p and 360p with heights that are not multiples of 16. A copy into a
960x544 (or 640x368) buffer, then a crop of the output, can enable these sizes. The renderer
then needs a crop rectangle for the frame.
