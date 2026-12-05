# VideoToolbox super resolution: note for the owner

Tasks TSK-501 and TSK-502 add ML super resolution on the Mac. This note tells you how to use it and
what it can do. Measured on 2026-12-05: MacBook Pro, Apple M5 Max, macOS 27.2.1.

## 0. The scaler for each stream size

| PS5 stream | What runs | Output | Time per frame (median) |
|---|---|---|---|
| 1920x1080 | MetalFX only (no super resolution) | - | - |
| 1280x720 | MetalFX only (factor 1.5 not used, see below) | - | - |
| 960x540 | Low-latency scaler, padded to 960x544, factor 2 | 1920x1080 | 1.9 ms |
| 640x360 | Low-latency scaler, padded to 640x368, factor 2 | 1280x720 | 0.5 ms |
| HDR (10 bit), any size | MetalFX only | - | - |

On a view that is larger than the output, MetalFX does the rest of the upscale.

**Owner test (2026-12-05):** at 540p (factor 2) super resolution is much sharper than
MetalFX. At 720p (factor 1.5) it is blurrier than MetalFX. So the renderer uses whole-number
factors only. You can keep the setting on: 720p and 1080p streams use MetalFX.

## 1. Turn it on

1. Open Settings > Video > Metal Renderer Settings.
2. Set "Upscaler" to "VideoToolbox Super Resolution".
3. Start a stream.

The stored value is `metal_settings.upscaler = vt_super_resolution`. MetalFX Spatial stays
the default.

## 2. What it does

- The scaler works on the decoded frame, before the YUV shader. Deband, colour and HDR then
  work on the larger frame.
- The renderer uses the smallest whole-number scale factor that fills the view. If no factor is large
  enough, it uses the largest factor. MetalFX then does the remaining upscale.
- If the view is not larger than the frame, the renderer does not use super resolution.
- The ML model loads in the background. The first frames (about 0.2 s to 0.5 s) use MetalFX.
- One frame at a time goes through the scaler. A newer frame replaces a frame that waits.

## 3. The log lines

| Line | Meaning |
|---|---|
| `Metal renderer: super resolution 960x540 to 1920x1080 factor 2, 420v (8 bit 4:2:0 video range), padded to 960x544 and cropped from 1920x1088 (session start …)` | Super resolution is on, with the padded copy. |
| `Metal renderer: stats sr 1.9 ms (mean of 63 frames, max 4.8 ms)` | Time per frame. The line comes every 5 s. |
| `Metal renderer: super resolution off: <reason>; using MetalFX` | Super resolution is off. The stream uses MetalFX. |
| `Metal renderer: super resolution off: no whole-number factor for 1280x720 (1.5x is softer than MetalFX); using MetalFX` | A 720p stream: MetalFX, as intended. |

Each reason is in the log one time.

## 4. Measured time (this Mac)

Low-latency scaler (`VTLowLatencySuperResolutionScaler`), in the renderer:

| Source | Output | Median of 30 frames |
|---|---|---|
| 1280x720, 8 bit | 1920x1080 (factor 1.5, no longer used) | 2.9 ms (2.3 ms to 4.1 ms) |
| 960x540, 8 bit, padded | 1920x1080 (factor 2) | 1.9 ms (1.4 ms to 2.5 ms); the copy 0.03 ms |
| 640x360, 8 bit, padded | 1280x720 (factor 2) | 0.5 ms (0.4 ms to 0.7 ms); the copy 0.01 ms |
| 640x352, 8 bit | 1280x704 (factor 2) | 0.6 ms |

Full scaler (`VTSuperResolutionScaler`), measured only (task TSK-502), 60 frames. The test runs
only with `CHIAKI_SR_MEASURE_FULL_SCALER=1` (about 20 s):

| Source | Output | Session start | Median | Min | Max |
|---|---|---|---|---|---|
| 1920x1080 | 7680x4320 (factor 4) | 832 ms | 172.7 ms | 165.9 ms | 194.8 ms |
| 1280x720 | 5120x2880 (factor 4) | 455 ms | 85.7 ms | 81.3 ms | 94.0 ms |

The full scaler is not in the renderer. The TSK-502 limit is a median of 10 ms and a maximum of
16 ms (one 60 fps frame) at 1080p. At 1080p the full scaler needs about 173 ms, 17 times the
limit. Its other limits on this Mac:
- It takes only the factor 4, only the quality level "normal" and only revision 1.
- It takes only `RGhA` (64-bit RGBA half float) frames. A stream frame (`420v`) needs a
  colour conversion first. It takes no 10 bit 4:2:0 frame either.
- It needs a model download. At the first use the status was "download required". The
  system downloaded the model in about 8 s. The test does this download again when needed.

The time adds to the latency of each frame. `chiaki-macos-tests` prints these values
again on each run.

## 5. Limits found

- **No 1080p.** The scaler takes at most 1280 pixels per side (1638400 pixels at factor
  1.5, 921600 at 2, 230400 at 4). A 1920x1080 stream uses MetalFX.
  Log: `source 1920x1080 is outside the supported sizes`.
- **Width and height must be multiples of 16.** Every frame of 960x540 and 640x360 fails
  with error -19730, although the API lists factors for these sizes. This rule is not in the
  API: I measured it with test buffers (`CVPixelBufferCreate`), not with decoder buffers.
  Since task TSK-502 the renderer copies such a frame into a padded buffer (the edge rows and
  columns repeat), runs the scaler and does not draw the padding.
- **So 720p, 540p and 360p get super resolution. 1080p does not.**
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
2. Stream at 540p and at 360p. Look at the bottom edge of the picture: it must show no
   stripe and no repeated rows.
3. Read the log for the `super resolution` line and the `stats sr` lines.
4. Stream at 1080p and with HDR. Make sure that the log shows the reason and that MetalFX
   works.

## IDs

The items of this plan have `XXX-NNN` IDs (`docs/PROCESS.md` §2a). Commits before 2026-12-05
use the old IDs.

| ID | Old ID | Meaning |
|---|---|---|
| TSK-501 | SR | ML super resolution on macOS (VideoToolbox) |
| TSK-502 | SR2 | super resolution for 1080p streams (full VideoToolbox scaler) |
