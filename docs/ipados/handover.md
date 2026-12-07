# Handover: iPadOS app (PLAN Step 5)

Date: 2026-12-05. Branch: `plan/ipados` (pushed). Owner decision DEC-611: merge into `apple-fork`. Task branches start from it; the
coordinator merges back. One PR to `apple-fork` at the end.

## 1. State

| Task | State |
|---|---|
| TSK-601 (spike) | Done, merged. Owner accepted: 1920x1080 HEVC, about 60 fps, lost 0, on iPad Pro 11-inch M4. |
| TSK-602 (skeleton) | Done, merged. |
| Empty wave 2 test suites | Done (`7d002cd8`). |
| **TSK-603, TSK-604, TSK-605, TSK-606** (wave 2) | Done, merged (2026-12-04): TSK-604 `0e5b30b0`, TSK-603 `92bb4966`, TSK-605 `6520c93b`, TSK-606 `7e07a874`. Every file set was in its Owns row. |
| TSK-607 (Game Mode keys) | Done, merged `447e6dae`. Simulator `116 of 116`, `100 of 100 iPadOS`. Owner checks Game Mode On. |
| TSK-608 (haptics) | **Archived, not merged** (owner, 2026-12-05). Branch `ipados/haptics` (`deee09ef`), worktree `../chiaki-ng-wsF2`. Every Core Haptics start on the DualSense fails with NSCocoaErrorDomain 4097 (then -4810). The owner found the cause in iPadOS 27: the official PS Remote Play app has no haptics either. The branch has retry, new engine after a failure, one Default engine at controller attach, and diagnostics. Logs: scratchpad `ipad-F2-console{,-2,-3}.log`. Take it up when an iPadOS update fixes haptics. |
| TSK-501, TSK-502 (Mac super resolution) | **Merged** `0b18be37` (owner, 2026-12-05). Upscaler choice "VideoToolbox Super Resolution": VideoToolbox low-latency super resolution at whole-number factors only. 540p and 360p use 2x (about 2.5 ms a frame; owner: much sharper than MetalFX). 720p (1.5x, blurrier than MetalFX), 1080p and HDR use MetalFX. The full scaler (174 ms a frame at 1080p) is not used; its measurement test runs only with `CHIAKI_SR_MEASURE_FULL_SCALER=1`. iPad (owner, 2026-12-05, H265 at 540p): works and looks good; with H265 HDR (10-bit) it falls back to MetalFX, and the settings note says so (`28f5c96f`). Details: `docs/super-resolution/README.md`. Counts after the merge: Mac 121 of 121, 107 of 107 macOS tests passed (8 skipped); Simulator 116 of 116, 101 of 101 iPadOS tests passed (14 skipped); device build passes. TSK-610 merged `e3097703`: Mac 121 of 121, 123 of 123 macOS tests passed (9 skipped: 8 + the probe); device build passes. Bluetooth HID unmeasured (fallback to GameController). TSK-612 merged `654d9c05`, root CMake SDL2 lookup removed after it: fresh build `build-wz-fresh` configures without SDL2; Mac 121 of 121, 122 of 122 macOS tests passed (9 skipped; 2 SDL mapping tests removed, 1 D-pad test added); `otool -L` shows no SDL; device build passes. Owner test: CHECKLIST §5. Known limit: one controller at a time. |
| TSK-614 (Mac frame interpolation) | **Archived, not merged** (owner, 2026-12-05). Branch `macos/frame-interpolation` (`f57b8073`), worktree `../chiaki-ng-wsFI`. Metal Renderer Settings > Motion > Frame Interpolation: Off, Apple (VideoToolbox `VTLowLatencyFrameInterpolation`) or Image-based (Metal compute shaders, bilateral motion search). A middle frame between two stream frames: 60 fps shows as 120 fps; adds half a frame of latency plus the compute time. Metal: 2.0 ms GPU at 1080p in the test, 4.2 to 4.5 ms in the owner's HDR stream. VideoToolbox: about 10 ms at 1080p (up to 24 ms), 8-bit 420v only, 1280x720 to 1920x1080; on the synthetic test frames not better than Metal. The first version crashed the stream: a trailing `bool` in `ChiakiMtlRenderParams` gave tail padding that SwiftUI misread; fixed with an `int32_t` field and a layout test. To take it up: merge `plan/ipados` into it first (TSK-501 changes the same renderer files). Details: the branch's `docs/frame-interpolation/`. |
| TSK-609 (hide iPad-less settings, DEC-604) | Done, merged `018701e1`. Mac `121 of 121` (takion passed on an idle Mac), `103 of 103 macOS tests passed`; Simulator `116 of 116`, `100 of 100 iPadOS`. Owner checks the Video tab on the iPad. |
| Owner test | **Passed** (2026-12-05): every CHECKLIST line but 3.4 (iPadOS 27) and 3.6 (not built, OPN-601). Xcode project `build-ipados/chiaki.xcodeproj` (team `QWCUV5PRFR`), scheme `ChiakiPad`. Checklist `CHECKLIST.md`. |
| Wave 3 (Mac switch, SDL2 out) | Split (2026-12-05): TSK-610 and TSK-611 in parallel, then TSK-612, then TSK-613 (haptics). Owner decisions DEC-606 (mapping screen goes) and DEC-607 (raw HID and Core Audio, no SDL).  TSK-611 merged `6b9f8254`: Mac 121 of 121, 113 of 113 macOS tests passed (8 skipped); device build passes. |

Counts at `7e07a874` (all four merged). Coordinator builds: `build-ipad-mac`, `build-ipad-sim` with Simulator `chiaki-int`, `build-ipad-ios`.
- Mac app tests: `103 of 103 macOS tests passed`, `7 tests skipped on macOS` (TSK-603 2, TSK-606 5: iOS only).
- Simulator: `chiaki-unit` `116 of 116` (5 skipped); app tests `100 of 100 iPadOS tests passed`
  (10 skipped).
- Unsigned device build: passes.
- **Deviation: all four merges went in with the Mac oracle at `119 of 121`, not `121 of 121`.**
  `takion/video_burst_late_packet` and `takion/video_drop_counters` fail. No branch changed
  `lib/` or `test/`. The wsK binary, which gave 121 earlier today, fails now too. At load 4,
  five runs of `chiaki-unit /chiaki/takion` gave 5 of 7 once and 6 of 7 four times: the
  failure is flaky. Both tests need about 200 to 512 loopback sends within the 16 ms
  reorder timeout. A Python loop measured 65 to 100 us per loopback `sendto`, with no quiet
  baseline to compare. The kernel drop counter did not grow. Likely environmental (the Mac
  is in use: a call, a network extension), **not proven**. Open point OPN-606.
- Merged Mac app (`build-ipad-mac`, test domain `test-int`, 6 s): no crash. Only discovery
  send errors and the app's "Allow ChiakiMac in … Local Network" message: the unsigned app
  from this new build folder has no Local Network permission. Agent TSK-605 saw the same.

## 1a. Open points from wave 2

Decided 2026-12-05 (README §7a): OPN-601 → DEC-602, OPN-602 → DEC-603, OPN-604 → DEC-604. OPN-603 (HDR) passed the owner's
check 2.2. Still open: OPN-605 (contract record), OPN-606 (Mac takion flakiness), OPN-607, OPN-609 (Mac Command+O after a window switch), OPN-610 (Mac key map lost after a restart).

- OPN-601. CHECKLIST 3.6 expects a controller combination for the stream menu. The Mac app has none
  (native-macos-ui DEC-204). The iPad opens the menu with a two-finger tap. Drop 3.6, or add one?
- OPN-602. Light bar: the PS5 sends `CHIAKI_EVENT_LED_COLOR`; `StreamSession` drops it, because
  `ControllerFeedbackSink` has no method for it. Fix = contract change + `StreamSession` edit.
- OPN-603. HDR on iOS (TSK-603): the output kind stays frame-only, as on the Mac. iOS only logs the
  screen's EDR headroom (`chiaki_mtl_output_describe`). Confirm.
- OPN-604. No effect on iOS: vsync, hide cursor, double-click full screen, start full screen. The
  stream view always fills the screen.
- OPN-605. Done (2026-12-05, README §5 CON-605 updated). Was: contract drift to record in CON-605: TSK-605's microphone blocks are `bufferSize/4` frames (as SDL);
  at volume 0 the output writes nothing and calls no `echo` (as SDL). TSK-606's iOS helpers
  `PadLifecycle.swift`, `ProfileFiles.swift` live in `Platform/iOS/Hosts/`. TSK-606 uses
  `UIRequiresFullScreen` (deprecated) to get landscape.
  The macOS stream view casts `input` to `Input.Manager`, not to `KeyboardMouseEventHandling`:
  in the app the protocol cast failed at run time, so no key or mouse event reached Input
  from task TSK-602 to 287b5347 (Command+O and keyboard input broken; owner confirmed the fix
  2026-12-05). Cause of the failed cast not found.
- OPN-606. The two Mac takion tests are flaky on this Mac now. The owner reruns
  `build-ipad-mac/test/chiaki-unit /chiaki/takion` once with Discord closed and the
  Tailscale extension off. If they still fail: a small task makes them independent of send
  speed.
- OPN-607. iPadOS logs a UIKit fault at start: "`UIRequiresFullScreen` will soon be ignored. Support
  for all orientations will soon be required". TSK-606 needs that key for landscape only.
- OPN-608. Done (2026-12-05): the ChiakiSpike target and `ipados/spike/` are removed; only the
  ChiakiPad scheme is left. Task TSK-601's result stays in CHECKLIST 0.1 and TSK-601-report.md.
- OPN-609. Mac, after TSK-612 (owner, 2026-12-05): Command+O does not open the stream menu after the
  owner switches to another window and back. It works before the switch. Not investigated:
  the owner said "note it down and move on". Next step: temporary stderr lines (not
  `AppLog`, which writes only to the system log) in the key monitor of `MetalStreamView`, in
  `Input.Manager.requestStreamMenu` and on the window key and app active notifications. Ask
  how the owner switches (Command+Tab, click, Dock).
  Closed (DEC-609): the owner thinks it is a Bluetooth keyboard glitch.
- OPN-610. **Closed 2026-12-07, not reproduced** (release-fixes TSK-902: 4 restart tests pass on the old code; the owner's retest with the 1.0.0 build passes. Likely an earlier run on another settings domain). Was: Mac, after TSK-612 (owner, 2026-12-05, CHECKLIST 5.5): a key changed in Settings > Keys
  is lost after the app restarts. Not investigated ("note it and solve it later"). Not known
  if TSK-612 caused it. Start at `SettingsStore.keyMapping` (`Core/SettingsStore.swift`): it reads
  `defaults.persistentDomain(forName: suiteName)` but writes with `defaults.set`, and
  `KeysTab.KeyNames.set`. Test with a test settings domain, never the owner's.
  Deferred (DEC-610): not part of the Step 5 merge.
- OPN-611. iPad, sound (owner log, 2026-12-05, DualSense on USB, route out = DualSense): repeated
  "Audio queue exceeded latency threshold, clearing queued audio" and "Audio output ring
  overflow, dropping new audio"; also an AVAudioSession warning that activation runs on the
  main thread. Not in task TSK-613. Possible cause: the DualSense's audio clock. Ask the owner
  if the sound cracks.
- TSK-613 merged 2026-12-05 (merge after `0c611873`): Core Haptics flood stopped (one line per
  handle per stream); iPad USB haptics as sound on channels 3 and 4; rumble as a 100 Hz tone.
  Checks: `121 of 121`, `131 of 131 macOS tests passed` (9 skipped), device build passes.
  Owner test open: probe with `CHIAKI_HAPTIC_AUDIO_PROBE=1`, then CHECKLIST 3.4. Watch: the
  bus queue is 10 ms (Mac: 60 ms): stutter means raise it.
- TSK-613 owner result (2026-12-05): iPadOS accepts the 4-channel DualSense route, but the
  owner felt nothing (probe tone and game). The owner concludes that iPadOS does not let an
  app control the DualSense's haptic channels. Step 5 (mixer bypass, channel map, peak log,
  stronger probe) was stopped unbuilt and unmerged on `ipados/haptics-fix` (`a745603b`).
  iPad haptics stay blocked (DEC-605). Step 1 (no error flood) is kept.
  Step 5 was then merged for one more try (owner): the log proves the app writes the haptics
  to channels 3 and 4 (peaks 0.5 to 0.8, channel map [0,1,2,3], no mixer) and the owner
  still felt nothing. iPadOS 27.2 does not pass them to the actuators. The haptic sound is now
  off unless `CHIAKI_HAPTIC_AUDIO=1` (retest on a later iPadOS).
  **Given up** (owner, 2026-12-05). Full record: TSK-613-report.md "Result on the iPad".
- Owner risks to watch: no GameController keys (`GCSupportedGameControllers`) in `Info.plist` (check 3.1);
  no audio prebuffer (crackle on Wi-Fi jitter); sound and mic are two engines in one session;
  motion axes copied from SDL's GameController driver, not checked on hardware; trigger effects
  Bow, Galloping, Machine are not mapped (trigger off, one log line).

## 2. How to resume a wave 2 task (any agent)

Give the agent: its worktree, its task file (`docs/ipados/<ID>-*.md`), `AGENTS.md`, README §5,
the counts above, and the rules in §5 below. The task file is self-contained.

## 3. Coordinator steps after wave 2

1. For each report: `git diff --name-only plan/ipados...<branch>` must stay in the Owns row.
2. Merge with `--no-ff` into `plan/ipados`, one at a time. After each: `scripts/build-macos.sh`
   and `scripts/build-ipados.sh -s -u <sim>`. Record the counts.
3. Signed build for the owner: `CHIAKI_IOS_TEAM=QWCUV5PRFR scripts/build-ipados.sh -x -b build-ipados`,
   open `build-ipados/chiaki.xcodeproj`, scheme `ChiakiPad`, Run on the iPad.
4. The owner works through `CHECKLIST.md`. Plan feedback tasks, then wave 3.

## 4. Owner facts

- Free Apple ID team `QWCUV5PRFR`. iPad `never_loses_pad`, `00008132-001810CA3EC1801C`
  (already registered with the team). A new iPad needs one device build with
  `-destination id=…` (or Run in Xcode); TSK-606 adds `-d` to the script.
- PS5 at `192.168.50.63`.
- The exported profile `.plist` holds the PS5 keys. Never commit it; delete it after use.

## 5. Rules to keep

- Never read or write `com.chiaki.ChiakiMac`, `com.chiaki.Chiaki` or an exported profile.
- Agents never pair, wake, sign in, stream, sign or install on a device.
- Commit without asking. Ask the owner before a push.
- Leftover worktree from the last plan: `../chiaki-ng-wsY` (merged, PR 14). Its removal was
  refused once; ask the owner before removing it.
