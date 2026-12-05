# Task TSK-502: super resolution for 1080p streams (full VideoToolbox scaler)

One agent does this whole task. Read `AGENTS.md`, [TSK-501-vt-super-resolution.md](TSK-501-vt-super-resolution.md)
and the TSK-501 branch's `docs/super-resolution/README.md` first.

| | |
|---|---|
| Branch | `macos/super-resolution` (continue it; task TSK-501's 4 commits are on it) |
| Worktree | `../chiaki-ng-wsSR` |
| Owns (edit only these) | Same as task TSK-501 |
| Must not edit | Same as task TSK-501 |
| Runs in parallel with | Nothing |

## 1. Why: the problem

Task TSK-501 added `VTLowLatencySuperResolutionScaler`. On this Mac (M5 Max, macOS 27.2.1) it takes
at most 1280 pixels per side, widths and heights in multiples of 16, and only `420v` (8-bit).
So only a 720p stream gets super resolution. Most PS5 streams are 1080p.

`VTSuperResolutionScalerConfiguration` (`VTFrameProcessor_SuperResolutionScaler.h`) takes video
up to 1920x1080 on macOS, with an integer scale factor, a quality prioritization, an optional
precomputed optical flow and a revision. It may need a model download
(`configurationModelStatus`, `downloadConfigurationModelWithCompletionHandler:`). Its speed for
live video is not known.

## 2. What to do (one commit per step)

1. **Measure first** (a test in `macos/Tests/Stream/SuperResolutionTests.swift`): for
   1920x1080 `420v` input, factor 2 (and every supported factor), input type video, each
   quality prioritization, `usePrecomputedFlow` false: the supported pixel formats (check
   10-bit), the model status, the session start time, and the median, min and max time of
   60 frames. If the model must be downloaded, download it in the test (the system does this;
   it is not a device action). Skip with `TestSkipped` when not supported, and in the
   Simulator. Also measure 1280x720 with the full scaler, to compare with the low-latency one.
2. **Decide with the numbers** and write them in the commit message:
   - If the median time at 1080p is **10 ms or less** and the maximum is **16 ms or less**
     (one 60 fps frame) for some quality level: add the full scaler to the renderer as a
     second stage engine. Rule: the low-latency scaler where it supports the source; the full
     scaler for larger sources (1080p). Same rules as TSK-501: at most one frame in flight, the
     newest wins, MetalFX fallback with one log line, never drop a frame, timing in the stats
     line, the start line names which scaler runs.
   - If it is slower: do not add it to the renderer. Keep the measurement test. Write the
     numbers in the README.
   - The full scaler uses the previous frames (temporal). Reset it at a size change, at a
     stream start, and after a failed frame. Check in the header how it wants the previous
     frame (`previousFrame`, `previousOutputFrame` or similar), and feed it.
3. **540p and other sizes** (only if step 2 added nothing, or after it): task TSK-501 found that
   sizes that are not multiples of 16 fail. Copy such a frame into a buffer padded to a
   multiple of 16 (replicate the edge), run the scaler, and crop the output to the scaled
   size. Measure the extra time. Add it only if the total stays within the limits above.
4. **README**: update `docs/super-resolution/README.md` with the numbers, the scaler used per
   stream size, and what the owner must check.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsSR`: `121 of 121` (two takion tests flaky under
  load, handover OPN-606: report the line as it is); app tests `N of N macOS tests passed`, N =
  106 plus your new tests, `7 tests skipped on macOS`; `ctest -R render` passes.
- The measurement test prints the table of step 1.
- Mac app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-SR` for 5 s: no new error.
  Delete the test domain's values after.
- Simulator: `scripts/build-ipados.sh -s -b build-wsSR-sim -u chiaki-wsSR` builds, and
  `chiaki-unit` gives `116 of 116`. The app test runner may abort in `AVAudioTests` (a
  Simulator audio fault on this Mac, seen on the base too): report it, do not chase it.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsSR-ios` builds.

## 4. Rules

- **No GUI automation.** Do not send keystrokes or clicks with System Events, AppleScript or
  any other tool. Task TSK-501 sent a keystroke to the owner's terminal by mistake.
- The owner is asleep. Choose the closest safe option when a rule here does not fit the real
  API, and state it in the report.

## Not your check

- The picture and the latency felt in a real stream. The owner checks these.
