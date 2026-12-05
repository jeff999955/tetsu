# Task TSK-602: skeleton and contract

One agent does this whole task. Read `AGENTS.md`, [README.md](README.md) and
[TSK-601-report.md](TSK-601-report.md) first.

| | |
|---|---|
| Branch | `ipados/skeleton`, from `plan/ipados` after TSK-601 is merged |
| Worktree | `../chiaki-ng-wsK` |
| Owns (edit only these) | `macos/CMakeLists.txt`, `macos/Bridge/**`, `macos/Sources/Core/Contracts.swift`, the files TSK-602 moves into `macos/Sources/Platform/**`, new stubs in `macos/Sources/Platform/iOS/**`, `macos/Sources/AppPad/**` (new), `macos/Sources/Input/GameController/**` (stubs only), `macos/Sources/Session/AVAudio/**` (stubs only), `#if os(macOS)` lines in shared files, `macos/Tests/Runner/**`, `ipados/Info.plist.in` (new), `scripts/build-ipados.sh`, `test/vtdecoder.c` (the Simulator skip in step 5 only), root `CMakeLists.txt`, `docs/ipados/README.md` §5 (the contract only) |
| Must not edit | `lib/**`, `macos/RenderMetal/src/**`, the behaviour of the macOS app |
| Runs in parallel with | Nothing |

## 1. Why: the problem

Four tasks (TSK-603, TSK-604, TSK-605, TSK-606) will run in parallel. They need folders, build targets, protocols and
stubs that exist and compile on both platforms. Without them, each task would edit the same
build files and shared code.

## 2. What to do

Make one commit per step.

1. **Platform split (CON-604).** Move each Swift file that cannot compile on iOS (AppKit, NSView,
   NSEvent, SDL) to `Sources/Platform/macOS/`. Where only a few lines differ, use
   `#if os(macOS)`. `macos/CMakeLists.txt` globs `Platform/macOS` only on macOS and
   `Platform/iOS` only on iOS. The Mac app must behave as before.
2. **Protocols (CON-605).**
   - Split `ControllerStateSource`: the `NSEvent` member goes to a macOS-only protocol.
   - Add the audio output and microphone protocols with the shape of today's
     `AudioOutput` and `Microphone`. The SDL classes conform to them.
   - Add one factory per backend: it returns SDL on macOS and the new backend on iOS.
3. **Stubs.** In `Input/GameController/`, `Session/AVAudio/`, `Platform/iOS/` and `AppPad/`:
   one stub per protocol. Each logs "not implemented" and does nothing. `AppPad/` has the
   `@main` of `ChiakiPad.app`, showing the existing hosts view.
4. **iPad app target.** `ChiakiPad.app` per CON-603, built by `macos/CMakeLists.txt` on iOS, with
   the Metal shaders as resources. `scripts/build-ipados.sh` builds it (device and Simulator).
5. **Tests on iOS (CON-609).** First: TSK-601 found that 5 `vtdecoder` tests fail in the Simulator
   (`hdr10_metadata`, `loss_h264`, `loss_hevc10`, `lost_frame_hevc10`, `pps_change`): the
   Simulator has only software codecs. Skip exactly these 5 when `TARGET_OS_SIMULATOR`, with a
   comment. The owner's device test checks the hardware decoder. Then: Build `chiaki-macos-tests` for the Simulator and run it with
   `xcrun simctl`. Tests that need macOS-only code are skipped on iOS by `#if os(macOS)`;
   list them.
6. **Contract.** Write the real names (protocols, factories, targets, folders) into §5 of
   `docs/ipados/README.md`. Wave 2 codes against it.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsK`: `121 of 121 (100%) tests successful`,
  `85 of 85 macOS tests passed` (or more, if you add protocol tests; state the number).
- Mac app run with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-K` for 5 s: no new error.
- iOS Simulator: `scripts/build-ipados.sh -s -b build-wsK-sim` builds `ChiakiPad.app` and
  `ChiakiSpike.app`. `chiaki-unit` prints `116 of 116` (5 Simulator skips). The app tests print
  `N of N iPadOS tests passed`; state N and the skipped tests.
- iOS device (unsigned): `scripts/build-ipados.sh -b build-wsK-ios` builds `ChiakiPad.app`.
- `ChiakiPad.app` starts in the Simulator and shows the hosts view. The log has only the
  "not implemented" lines of the stubs.

Not your check: the owner streams on the Mac once after the merge (nothing should change).
