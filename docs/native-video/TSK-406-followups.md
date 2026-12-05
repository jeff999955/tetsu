# Task TSK-406: follow-ups from the owner's test

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/followups`, from `plan/qt-and-native-video` (after TSK-405) |
| Worktree | `../chiaki-ng-wsF` |
| Owns (edit only these) | `macos/Sources/SettingsUI/MetalSettingsView.swift`, `macos/Sources/SettingsUI/VideoTab.swift`, `macos/Sources/Core/SettingsStore+Properties.swift`, `macos/Sources/Session/StreamSession.swift`, `macos/RenderMetal/CMakeLists.txt`, `macos/RenderMetal/src/metal_render.m`, `macos/Tests/SettingsUI/SettingsUITests.swift`, `macos/Tests/Session/SessionTests.swift`, `macos/Tests/Core/CoreTests.swift` |
| Must not edit | `lib/**`, `macos/RenderMetal/include/**`, the stored key names, `docs/**` |
| Runs in parallel with | nothing |

## 1. Why: the problem

The owner tested the native pipeline (see `CHECKLIST.md`, notes at the end). The results:

- Checklist 2.3 fails: the colour and deband sliders use the libplacebo API ranges. Neutral
  sits at 1 % of the slider. A small move changes the picture too much.
- Without "Request IDR Frame on FEC Failure", a lost frame breaks the picture until the PS5
  sends a keyframe by itself. With it on, all 72 requests in the test were answered in a few frames.
- After a disconnect, the next stream retries the session request 357 times, 6 ms apart, while
  the PS5 answers "Remote is already in use". `Session.RetryPolicy.retryDelay` is 0.006 s:
  the Qt app passed 6 (seconds) to a millisecond timer.
- "Hardware Decoder" has no effect on the Native pipeline. "Zero-Copy" has no effect on any pipeline.
- The log does not say which pipeline a stream uses.
- `metal_render.m` finds CoreGraphics functions with `dlsym`, because the link line lacks CoreGraphics.

Error concealment (hole filling) is the owner's own work (README DEC-417). Do not add concealment,
frame holding or inpainting.

## 2. What to do

Make one commit per step.

1. **Perceptual sliders** in `MetalSettingsView.swift`. Change only the UI mapping. The stored
   keys and their API values stay the same, so no migration is needed.

   | Slider | Shown as | UI range | Mapping to the stored value |
   |---|---|---|---|
   | Brightness | % | −25 … +25 | value / 100 |
   | Contrast | × | 0.5 … 2, log₂ slider −1 … +1 | 2^x |
   | Saturation | % | 0 … 200 | value / 100 |
   | Gamma | × | 0.5 … 2, log₂ slider −1 … +1 | 2^x |
   | Hue | degrees | −30 … +30 | degrees × π / 180 (store negative angles as they are, or wrapped to 0 … 2π if the renderer needs it; check `post.c`) |
   | Temperature | K | 4500 … 9300, neutral 6500 | (K − 6500) / 3500 (see `temperature_matrix` in `post.c`) |
   | Deband threshold | | 0 … 20 | as is |
   | Deband radius | px | 0 … 64 | as is |
   | Deband grain | | 0 … 32 | as is |
   | Deband iterations | | 0 … 16 | as is |

   - A stored value outside the new UI range shows clamped. Do not rewrite it until the owner moves the slider.
   - Each colour slider snaps to neutral within about 2 % of its range from neutral.
   - Double-click on a slider resets it to neutral.
   - Add a "Reset to Neutral" button in the Color Adjustment section. It writes the neutral values
     (brightness 0, contrast 1, saturation 1, hue 0, gamma 1, temperature 0).
   - Show the value in the shown unit (for example "+5 %", "1.25×", "−10°", "7200 K").
2. **IDR on FEC failure on by default**: `iDROnFECFailureEnabled` default `true`. A stored value
   stays as it is. Update the test that checks the default.
3. **Retry delay**: `Session.RetryPolicy.retryDelay` becomes 1 s. `retrySeconds` stays 20.
   Fix the comment. Update the test.
4. **Video tab**: hide the "Hardware Decoder" row when the pipeline is `native`. Remove the
   "Zero-Copy" toggle from the UI. Keep the `useZeroCopy` property and its key (task TSK-408 removes
   them with FFmpeg).
5. **Pipeline log line**: at stream start, log one line `Video pipeline: <raw value>` with
   `AppLog` in `StreamSession.swift`, at the place where the decoder of the pipeline is chosen.
6. **CoreGraphics**: add `-framework CoreGraphics` to the link line of `CChiakiMetalRender`.
   Replace the `dlsym` lookups in `metal_render.m` with direct calls. Remove the helper if it
   has no other user.

## 3. Expected result

- `scripts/build-macos.sh -b build-wsF` builds with no new warning in the files you own.
- Unit tests: `124 of 124 (100%) tests successful` (you do not touch `lib/`).
- macOS tests: `N of N macOS tests passed`, where N is 91 plus the tests you add. Add at least:
  one test per slider mapping (the round trip UI → stored → UI, and neutral maps to neutral),
  one for "Reset to Neutral", and one for the hidden Hardware Decoder row with `native`.
- `chiaki-render-test` and `chiaki-metal-render-test` pass.
- `grep -n dlsym macos/RenderMetal/src/metal_render.m` prints nothing.
- `otool -L build-wsF/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac | grep CoreGraphics` prints a line.
- Start the app once with a test settings domain (`CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f`)
  and open the Metal Renderer Settings sheet. The log has no new error. Do not stream.

Not your check: the picture of a real stream. The owner re-checks checklist line 2.3.
