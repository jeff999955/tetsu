# Task TSK-501: ML super resolution on macOS (VideoToolbox)

One agent does this whole task. Read `AGENTS.md`, `docs/ipados/README.md` §5 (contract CON-601, CON-605,
CON-608: the renderer and its threads) and the head comment of `macos/RenderMetal/src/metal_render.m`
first.

| | |
|---|---|
| Branch | `macos/super-resolution`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsSR` |
| Owns (edit only these) | `macos/RenderMetal/**`, `macos/Sources/Core/SettingsStore+Metal.swift`, `macos/Sources/SettingsUI/MetalSettingsView.swift`, `macos/Tests/Core/MetalSettingsTests.swift`, new files under `macos/Tests/Stream/` (one new test file), `docs/super-resolution/**` |
| Must not edit | `lib/**`, `macos/Sources/Platform/**`, `macos/Sources/Session/**`, `macos/CMakeLists.txt`, the test runner |
| Runs in parallel with | Nothing |

## 1. Why: the problem

The owner (MSc in computer vision) wants real super resolution on the Mac. The PS5 sends at
most 1920x1080 (often less). The Mac screen is larger. Today the renderer upscales with
MetalFX Spatial (default), MPS Lanczos or bilinear (`metal_settings.upscaler`, DEC-407). These
are spatial filters. macOS 26+ has an ML video super-resolution scaler for live video in
VideoToolbox: `VTLowLatencySuperResolutionScalerConfiguration` and `VTFrameProcessor`
(`VTFrameProcessor_LowLatencySuperResolutionScaler.h` in the macOS 27 SDK). It works on
`CVPixelBuffer`s, which the VideoToolbox decoder already gives.

## 2. Decisions (settled for this task)

- A **new upscaler choice**, "VideoToolbox Super Resolution". The default stays MetalFX
  Spatial. Settings key `metal_settings.upscaler` keeps its name; the new stored value is
  `vt_super_resolution`. C enum: `CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION = 3` in
  `chiaki_metal_render.h`. This is the only new public name.
- **Where:** on the decoded frame, before the YUV shader. The super-resolved pixel buffer
  then goes through the existing path (deband, colour, HDR) as if the PS5 had sent it. If
  it is not yet the view size, the existing scalers do the rest (MetalFX up, the downscaler
  down).
- **Scale factor:** query the supported factors for the source size. Use the smallest one
  whose output is at least the view size; if none, the largest. No super resolution when
  the view is not larger than the source.
- **Fallback:** if the API is not supported, the source size is over the maximum, the pixel
  format is not supported (check 10-bit HDR formats), or a frame fails: use MetalFX for that
  stream, and log the reason once. Never drop a frame because of super resolution.
- **Latency:** frames never wait on the main thread (CON-608). Do not let the processor queue grow:
  at most one frame in flight; if a new frame comes while one is in process, the newest wins
  (same rule as the renderer's mailbox). Measure the time per frame and add it to the
  renderer's stats log (the line that already reports timing), for example `sr 3.1 ms`.
- **iOS:** the code must still build for iOS (device and Simulator). Guard the API with
  `__has_include` and availability checks if needed. Showing the choice on the iPad is
  allowed when the API is supported; the owner tests on the Mac only now.

## 3. What to do (one commit per step)

1. Settings and UI: the enum value, the stored value, the picker entry, the C enum. Tests in
   `MetalSettingsTests.swift` (round trip of the new value; an unknown stored value still
   gives MetalFX).
2. Renderer: the VideoToolbox super-resolution stage, the scale factor rule, the fallback,
   at most one frame in flight, the timing in the stats line. Log at stream start one line:
   `Metal renderer: super resolution <in>x<out> factor <f>, <format>` or the fallback reason.
3. Test on this Mac (new file under `macos/Tests/Stream/`): make a synthetic 1920x1080 frame
   (8-bit 4:2:0 video range, and 10-bit if the API supports it), run it through the stage,
   check the output size, and print the median time of 30 frames. Skip with `TestSkipped`
   when the API is not supported (and always in the Simulator).
4. A short note `docs/super-resolution/README.md` for the owner (ASD-STE100): how to turn
   it on, what the log line shows, the measured time, the limits found (maximum size,
   formats, HDR).

## 4. Expected result

- Mac: `scripts/build-macos.sh -b build-wsSR`. `chiaki-unit`: `121 of 121` (two takion
  tests are flaky when the Mac is busy, handover OPN-606; report the line as it is). App tests
  (`build-wsSR/macos/chiaki-macos-tests macos/Tests/Fixtures`): `N of N macOS tests passed`,
  N = 103 plus your new tests, `7 tests skipped on macOS`. `ctest -R render` passes.
- The synthetic test prints the output size and the median time per frame on this Mac.
- Mac app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-SR` for 5 s: no new
  error. Set the test domain's upscaler to the new value first and check the picker shows it.
  Delete the test domain after.
- Simulator: `scripts/build-ipados.sh -s -b build-wsSR-sim -u chiaki-wsSR` (create and delete
  the Simulator): `116 of 116`, 5 skipped; `100 + your iOS-run tests of … iPadOS tests passed`.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsSR-ios` builds.

## Not your check

- The picture in a real stream, the latency felt, HDR with super resolution. The owner checks
  these on the Mac.
