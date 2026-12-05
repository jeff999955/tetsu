# Task TSK-610: Mac controllers on GameController, DualSense output over raw HID

One agent does this whole task. Read `AGENTS.md`, [README.md](README.md) (§5 is the
contract, §7a DEC-606 and DEC-607 are the owner's decisions for wave 3) and [TSK-604-gamecontroller.md](TSK-604-gamecontroller.md)
first.

| | |
|---|---|
| Branch | `ipados/mac-controllers`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsWI` |
| Owns (edit only these) | `macos/Sources/Input/GameController/**` (shared with the iPad: the iPad behaviour must not change), new files `macos/Sources/Platform/macOS/Input/DualSenseHID*.swift` and `macos/Sources/Platform/macOS/Input/HapticAudio*.swift`, `macos/Tests/Input/GameController/**`, one new test file `macos/Tests/Input/MacControllerTests.swift`, `docs/ipados/TSK-610-report.md` (new) |
| Must not edit | `macos/Sources/Core/Contracts.swift`, `macos/Sources/App/**`, the other files of `macos/Sources/Platform/macOS/**` (SDL stays until task TSK-612), `macos/Sources/Session/**`, `macos/CMakeLists.txt`, `lib/**`, the test runner |
| Runs in parallel with | TSK-611 (Mac sound). TSK-612 starts after both are merged. |

## 1. Why: the problem

The Mac reads controllers through SDL2 and sends DualSense output through SDL: full rumble,
raw adaptive-trigger bytes (`Input.DualSenseEffect`, 47 bytes) and real haptics (the PS5's
haptic audio played on channels 3 and 4 of the DualSense's USB audio device). The iPad uses
GameController (task TSK-604). The owner wants SDL out of the project (wave 3) without a worse Mac:

- DEC-606: the controller mapping screen goes (task TSK-612 removes it). No custom mapping.
- DEC-607: if GameController's output is not as good as today's, the Mac sends the same DualSense
  reports through IOKit HID and plays the haptic audio through Core Audio. No SDL.

GameController's rumble and haptics use Core Haptics. On iPadOS 27 every Core Haptics engine
on the DualSense fails (NSCocoaErrorDomain 4097, then CoreHaptics -4810; DEC-605). macOS 27 is not
tested. `GCDualSenseAdaptiveTrigger` has fixed modes; the PS5 sends raw effect bytes (RSK-603).

## 2. What to do (one commit per step)

1. **Probe, measure first.** Add a test in `MacControllerTests.swift` that runs only with
   `CHIAKI_CONTROLLER_PROBE=1` (else `TestSkipped`). With a DualSense connected, it prints:
   - GameController: the controller's name, product category, whether `haptics` exists, and
     for each locality: `createEngine`, `start()`, a 0.3 s continuous player; the result or
     the error domain and code.
   - IOKit HID: whether `IOHIDManager` finds the DualSense (vendor 0x054C, products 0x0CE6 and
     0x0DF2) while GameController has it, whether `IOHIDDeviceOpen` (not seized) succeeds,
     the transport (USB or Bluetooth), and the result of one `IOHIDDeviceSetReport` that sets
     rumble to 0 (USB: report 0x02; Bluetooth: report 0x31 with sequence, tag and CRC32 as in
     SDL's `SDL_hidapi_ps5.c`, zlib licence: credit it in a comment). Any macOS permission
     prompt or TCC error.
   - Core Audio: every output device with its name, UID, channel count and sample rates;
     which one is the DualSense ("Wireless Controller").

   Run it. If no DualSense is connected to this Mac, stop after the commit and report: the
   coordinator asks the owner to connect it by USB, then by Bluetooth, and to run the probe.
   Agents never pair a controller. Write the results in `TSK-610-report.md`.
2. **Decide with the probe** (write the decision and the numbers in the commit message):
   - Rumble and triggers of a DualSense: IOKit HID reports (DEC-607), if step 1 shows that
     `SetReport` works on USB and Bluetooth. Else GameController (Core Haptics rumble,
     `GCDualSenseAdaptiveTrigger`), and say what is lost.
   - Haptics of a DualSense on USB: the haptic audio to the DualSense's Core Audio device
     (channels 3 and 4, as `Input.Feedback.haptics` does today with SDL). On Bluetooth: the
     haptics-to-rumble fallback (`Input.hapticRumbleStrength`), as today.
   - Other controllers (Xbox, DualShock 4, ...): GameController rumble through Core Haptics;
     if the engine fails, log once and go on without rumble.
3. **Mac feedback sink.** Implement it in the new files: `DualSenseHID*.swift` (find the
   device that matches a `GCController`, open, send the 47-byte effect with the right
   framing, close at disconnect), `HapticAudio*.swift` (find the DualSense audio device by
   name, play 4-channel 48 kHz audio with channels 3 and 4 from the PS5's stereo haptics,
   resample if needed, at most 10 ms queued, the newest wins). Keep the same rules as today:
   the "Rumble haptics intensity" and haptic override settings, the retry delays when the
   audio device is missing, the handheld rule. It must implement `ControllerFeedbackSink`.
4. **Mac controller source.** Make `Input/GameController/` build and work on macOS: the
   GameController source is the Mac's controller source after TSK-612. Add what the Mac needs and
   the iPad does not have, behind `#if os(macOS)`: `GCController.shouldMonitorBackgroundEvents`
   from `settings.allowJoystickBackgroundEvents`, the buttons-by-position setting, and the
   D-pad touch shortcuts if the macOS source has them today. Do not wire it into the app
   (`Backends` stays on SDL until TSK-612). Provide one `@MainActor` factory that TSK-612 will call,
   for example `Input.makeMacControllerSource(settings:) -> GameControllerSource` with the
   Mac feedback sink. Name it in your report.
5. **Tests.** Unit tests without a controller: report framing (USB 0x02 and Bluetooth 0x31
   with CRC32; compare with SDL's bytes for one rumble and one trigger effect), the device
   match, the channel remix and the queue limit of the haptic audio, the fallback rules.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsWI`: `121 of 121` (two takion tests are flaky under
  load, handover OPN-606: report the line as it is). App tests
  (`build-wsWI/macos/chiaki-macos-tests macos/Tests/Fixtures`): `N of N macOS tests passed`,
  N = 108 plus your new tests; skipped = 8 plus the probe.
- The probe output in `TSK-610-report.md` (or the report that no DualSense was connected).
- Simulator: `scripts/build-ipados.sh -s -b build-wsWI-sim -u chiaki-wsWI` (create and delete
  the Simulator): `116 of 116`, 5 skipped; `N of N iPadOS tests passed`, N = 102 plus your
  tests that run on iOS. `AVAudioTests` may abort in the Simulator (known fault): report it.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsWI-ios` builds.
- The Mac app still uses SDL (no change for the owner yet): start it with
  `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-WI` for 5 s, no new error. Delete the
  test domain after.

## 4. Rules

- **No GUI automation.** No keystrokes or clicks through System Events, AppleScript or any
  other tool.
- Agents never pair, wake, stream, sign or install on a device. Connecting a controller is
  the owner's action.
- If a step needs a file outside your Owns row, stop and report.

## Not your check

- Rumble, triggers and haptics felt in a game: the owner checks them after TSK-612 (CHECKLIST §5).
