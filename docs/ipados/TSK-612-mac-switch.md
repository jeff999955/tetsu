# Task TSK-612: the Mac switches to GameController and AVAudioEngine; SDL2 leaves

One agent does this whole task. Read `AGENTS.md`, [README.md](README.md) (§5 contract; §7a DEC-606,
DEC-607, DEC-608), [TSK-610-report.md](TSK-610-report.md) and [TSK-611-report.md](TSK-611-report.md) first.

| | |
|---|---|
| Branch | `ipados/mac-switch`, from `plan/ipados` after TSK-610 and TSK-611 are merged |
| Worktree | `../chiaki-ng-wsWZ` |
| Owns (edit only these) | `macos/Sources/Core/Contracts.swift`, `macos/Sources/App/**`, `macos/Sources/Platform/macOS/**` (all files), `macos/Sources/SettingsUI/AudioWifiTab.swift`, `macos/Sources/SettingsUI/SettingsRootView.swift`, `macos/Sources/Input/Input.swift` (comments), `macos/Sources/Session/AudioOutput.swift` and `Microphone.swift` (comments only), `macos/Bridge/CChiaki.h`, `macos/CMakeLists.txt`, `scripts/build-macos.sh`, `scripts/build-sdl2-compat.sh` (delete), `macos/Tests/**` except the runner's `main.swift`, `docs/ipados/README.md` §5 (contract text only), `docs/ipados/CHECKLIST.md` §5, `docs/ipados/TSK-612-report.md` (new) |
| Must not edit | `lib/**`, `macos/RenderMetal/**`, `macos/Sources/Session/AVAudio/**` (TSK-611's code: report a needed change), `macos/Sources/Input/GameController/**` except the D-pad touch change of step 2 (iPad behaviour must not change), the settings key names |
| Runs in parallel with | Nothing |

## 1. Why: the problem

TSK-610 made the Mac controller source (GameController for input; DualSense rumble, triggers and
haptic audio over IOKit HID and Core Audio). TSK-611 made the Mac sound and microphone
(AVAudioEngine with device choice, `AudioDevices`). The app still uses SDL2 because
`Backends` and `AppModel` were not switched. The owner wants SDL2 out of the project (wave 3),
the mapping screen removed (DEC-606), and no Mac feature lost otherwise.

## 2. What to do (one commit per step)

1. **Keep the shared helpers.** Move what TSK-610 uses from the SDL files (TSK-610-report lists the
   symbols, for example `Input.DualSenseEffect`, `Input.hapticRumbleStrength`,
   `Input.scaleHapticRumble`, `Input.rumbleTargets`) into a new file in
   `Platform/macOS/Input/` that stays. No behaviour change.
2. **Switch.** `Backends.makeInput` (macOS): an `Input.Manager` that keeps the keyboard and
   mouse code (`KeyboardMouseEvents.swift`, the stream-view cast to `Input.Manager`, the
   Command+O key monitor) and takes the controllers from TSK-610's factory instead of
   `ControllerManager`. Same merge of controller and keyboard states, same
   `streamMenuRequested`, `setStreaming`, D-pad touch shortcuts, buttons by position.
   TSK-610's factory is `Input.makeMacControllerSource(settings:) -> GameControllerSource`
   (`@MainActor`, macOS only); its sink is `Input.MacControllerFeedback`. Its source runs the
   D-pad touch mode on the controller state only (`DpadTouchFilter.swift`). On the Mac,
   the D-pad touch mode must run once, after the keyboard and controller states are merged,
   as `Input.Manager` does today (keyboard D-pad keys move the touch). Make the source's own
   filter optional (on for the iPad, off when `Input.Manager` wraps it). Known limit,
   accepted: the source uses one controller (the first DualSense, else the first gamepad);
   SDL merged all. Write it in the report.
   `Backends.makeAudioOutput` and `makeMicrophoneCapture` (macOS): TSK-611's `AVAudioOutput` and
   `AVAudioMicrophoneCapture`. `AppModel` calls `Backends.makeInput(settings:)` and no
   longer starts or stops SDL. The DualSense audio device watch uses
   `AudioDevices.shared.outputDevices`.
3. **Settings.** Audio tab: device lists from `AudioDevices.shared`. Controllers tab: the
   connected controllers from GameController; remove the mapping screen and its button
   (DEC-606; `ControllerMappingModel.swift`, `ControllerMappingView.swift`). Keep the D-pad touch,
   buttons-by-position and background-events settings and their keys. The stored
   `controller_mappings.*` keys stay, unread.
4. **Remove SDL.** Delete `SDLRuntime.swift`, `SDLAudioOutput.swift`,
   `SDLMicrophoneCapture.swift`, `ControllerManager.swift`, the SDL part of
   `ControllerFeedback.swift`, `scripts/build-sdl2-compat.sh`; the `SDL.h` include in
   `Bridge/CChiaki.h`; `chiaki-mac-sdl2` and the SDL2 lookup in `macos/CMakeLists.txt`; `sdl2`
   in the Homebrew list of `scripts/build-macos.sh`. Remove or rewrite the tests that use SDL.
   Comments that name SDL as the current backend: update them. Keep the helpers of step 1
   that TSK-610 uses (TSK-610-report §5: `Input.hapticRumbleStrength`, `Input.scaleHapticRumble`,
   `Input.hapticRumbleMinStrength`, `Input.DualSenseEffect`, `Feedback.dualSenseAudioNeedle`,
   `Feedback.retryDelaysMs`, `Feedback.rumblePacketsPerRumble`).
5. **Contract and checklist.** README §5: the macOS backends are now TSK-610's and TSK-611's; SDL is
   gone. CHECKLIST §5: replace 5.6 with "Settings > Controllers lists the DualSense (no
   mapping screen)"; add "5.7 Sound plays on the chosen output device; the microphone works"
   and "5.8 DualSense on USB: haptics felt; on Bluetooth: rumble felt".

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsWZ`: `121 of 121` (takion flaky under load, OPN-606:
  report the line as it is). App tests: `N of N macOS tests passed`; give N, the skips, and
  which tests were removed with SDL and why.
- `otool -L build-wsWZ/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac | grep -i sdl` prints
  nothing. `git grep -n -i 'SDL_\|SDLRuntime\|#include <SDL' -- macos scripts` prints nothing.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsWZ-ios` builds. **No Simulator
  tests (DEC-608).**
- macOS may ask for Input Monitoring at the app's first HID open. Report what the log shows;
  do not answer a prompt.
- Mac app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-WZ` for 5 s: no new error;
  the log names the controller source and no SDL line. Delete the test domain after.

## 4. Rules

- **No GUI automation.** No keystrokes or clicks through System Events, AppleScript or any
  other tool.
- Agents never pair, wake, stream, sign or install on a device. Never read or write the owner's
  settings domain.
- If a step needs a file outside your Owns row, stop and report.

## Not your check

- Streaming on the Mac: keyboard, mouse, controllers, rumble, triggers, haptics, sound,
  microphone. The owner runs CHECKLIST §5.
