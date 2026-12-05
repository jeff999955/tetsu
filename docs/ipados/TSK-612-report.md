# Task TSK-612 report: the Mac switches to GameController and AVAudioEngine; SDL2 leaves

Branch `ipados/mac-switch`, from `plan/ipados` (TSK-610 and TSK-611 merged). Worktree
`/Users/nl/Documents/chiaki-ng-wsWZ`. Written 2026-12-05. macOS 27.2, Apple Silicon.

## 1. What changed

| Step | Change |
|---|---|
| 1 | New `macos/Sources/Platform/macOS/Input/DualSenseEffect.swift`. It holds `Input.DualSenseEffect`, `Input.hapticRumbleMinStrength`, `Input.scaleHapticRumble`, `Input.hapticRumbleStrength` and the constants `Input.Feedback.dualSenseAudioNeedle`, `.retryDelaysMs`, `.rumblePacketsPerRumble`. No behaviour change. |
| 2 | `Backends.makeInput` (macOS) makes `Input.Manager(settings:controllers:)`. The Manager wraps `Input.makeMacControllerSource(settings:runsDpadTouch: false)`. It keeps the keyboard, mouse and trackpad code, Command+O and the cast in the stream view. It runs the D-pad touch mode once, after the merge, with `Input.DpadTouchFilter`. `makeAudioOutput` and `makeMicrophoneCapture` make TSK-611's AVAudio backends on both platforms. `AppModel` calls `Backends.makeInput` and touches `AudioDevices.shared` at start. The haptics device watch reads `AudioDevices.shared.outputDevices`. |
| 3 | The Audio/Wifi tab reads `AudioDevices.shared`. The Controllers tab lists the GameController controllers. The mapping screen is gone (DEC-606). |
| 4 | The SDL files, the `SDL.h` include, `chiaki-mac-sdl2`, the libSDL2 lookup, `sdl2` in the Homebrew list and `scripts/build-sdl2-compat.sh` are gone. |
| 5 | README §5 contract text and CHECKLIST §5 (5.6 new text, 5.7 and 5.8 added). This report. |

### 1.1 The one change in `Input/GameController/`

`Input.GameControllerSource` has a new macOS-only property `runsDpadTouch` (default `true`).
`makeMacControllerSource` has a new parameter `runsDpadTouch: Bool = true`. When it is
false, the source does not configure or apply its `DpadTouchFilter`. The iPad has no filter
(it is under `#if os(macOS)`), so the iPad does not change.

### 1.2 The DualSense audio device watch

One watch only. The sink `Input.MacControllerFeedback` keeps its `AudioOutputWatcher`. The
watcher now observes `AudioDevices.shared.outputDevices` with `withObservationTracking`. It
no longer adds its own Core Audio listener. `Input.Manager` has no watch.

## 2. Known limits

- **One controller.** The source uses one controller: the first DualSense, else the first
  extended gamepad. SDL merged all controllers. The Controllers tab marks the controller
  that the stream uses, and shows a note when more than one is connected.
- **Mapping screen gone (DEC-606).** The stored `controller_mappings.*` keys stay, unread. Remap in
  System Settings > Game Controllers.
- **Handheld rule gone.** `Input.rumbleTargets` took the SDL controller type. TSK-610's sink drives
  one controller and does not use it, so it went with the SDL sink.

## 3. Checks

| Check | Result |
|---|---|
| `cd /Users/nl/Documents/chiaki-ng-wsWZ && scripts/build-macos.sh -b build-wsWZ` | `121 of 121 (100%) tests successful, 0 (0%) test skipped.` `122 of 122 macOS tests passed`, `9 tests skipped on macOS`. Takion passed. |
| Before TSK-612 (same command, started at `62b3091c`) | `121 of 121`; `123 of 123 macOS tests passed`, `9 tests skipped on macOS`. The step 1 edit landed while this build ran. Step 1 changes no test: its own build also gave `123 of 123`. |
| `otool -L build-wsWZ/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac \| grep -i sdl` | No output (grep exit 1). |
| `git grep -n -i 'SDL_\|SDLRuntime\|#include <SDL' -- macos scripts` | 13 lines. All are comments or test names that cite SDL sources. No code. See §3.2. |
| `cd /Users/nl/Documents/chiaki-ng-wsWZ && scripts/build-ipados.sh -b build-wsWZ-ios` | `==> Built (unsigned): /Users/nl/Documents/chiaki-ng-wsWZ/build-wsWZ-ios/macos/Release-iphoneos/ChiakiPad.app` |
| Simulator | Not run (DEC-608). |
| ChiakiMac.app, 5 s, `com.chiaki.ChiakiMac.test-WZ` | See §3.3. No error in the app log. No SDL line. `defaults delete com.chiaki.ChiakiMac.test-WZ` printed `Error: Domain 'com.chiaki.ChiakiMac.test-WZ' not found.` |

### 3.1 Test count: 123 to 122

| Test | Change | Why |
|---|---|---|
| `mapping: parse, store and build` | Removed | It tested the SDL mapping string parser. The mapping screen went (DEC-606). |
| `mapping: save, load and apply round trip` | Removed | It gave a mapping to SDL (`SDL_GameControllerAddMapping`). The mapping screen went (DEC-606). |
| `Mac input: one D-pad touch mode after the merge; keyboard D-pad keys move the touch` | New | It checks that the Manager runs the D-pad touch mode on the merged state. It uses a fake controller source: no real controller gets a report. |
| `D-pad touch shortcuts`, the two DEC-204 tests | Changed | They use `Input.DpadTouchFilter` and a fake controller source in place of SDL. |

The 9 skips are the same as before TSK-612 (super resolution measure, 2 iOS stream tests,
the controller probe, 5 iPad tests).

### 3.2 The remaining `git grep` lines

| File | Lines | Why it stays |
|---|---|---|
| `macos/Sources/Input/GameController/GameControllerSource.swift` | 6, 132, 140, 151, 346 | Cites `SDL_mfijoystick.m` (the mapping rules). Not TSK-612's file. |
| `macos/Sources/Platform/macOS/Input/DualSenseHID.swift` | 5, 60 | Cites `SDL_hidapi_ps5.c` and `SDL_crc32` (the framing and its zlib licence note). |
| `macos/Sources/Session/AVAudio/AVAudioRing.swift` | 98 | Cites `SDL_MixAudioFormat`. TSK-611's file. |
| `macos/Sources/Session/StreamSession.swift` | 205 | Cites `SDL_MIX_MAXVOLUME` (the 0 to 128 range). Not TSK-612's file. |
| `macos/Tests/Input/GameController/GameControllerTests.swift` | 129 | Cites `SDL_mfijoystick.m`. |
| `macos/Tests/Input/MacControllerTests.swift` | 460, 472 | Cite `SDL_crc32` and `SDL_hidapi_ps5.c`. |
| `macos/Tests/Session/AVAudio/AVAudioTests.swift` | 12 | Test name cites `SDL_MixAudioFormat`. |

### 3.3 App log (5 s, test domain)

```text
[I] Input: DualSense HID: USB, product 0x0ce6, firmware 0x0630
[I] Input: GameController: using "DualSense Wireless Controller" (DualSense)
[chiaki] [I] Discovery Service detected new host with id 68286C564B5A
[ChiakiMac] Discovered PS5 (ready)
```

The unified log has E-level lines from system frameworks, not from app code:
`com.apple.appintents` "Unable to get remoteObjectProxy ... com.apple.linkd.autoShortcut"
(AppIntents registration of an unsigned app), and `com.apple.CFBundle:plugin`
"AddInstanceForFactory: No factory registered for id ..." (the Core Audio HAL plug-in load).

Input Monitoring: the unified log shows only `kTCCServiceListenEvent` with `preflight=yes`
for `ChiakiMac`, and `kTCCServiceMicrophone` with `preflight=yes`. No prompt was shown and
no access was denied. TCC charges the terminal (Ghostty) as the responsible process. A start
from Finder can still ask for Input Monitoring at the first HID open. The owner checks this.

The sink opens the DualSense HID device when the app starts, not when a stream starts (TSK-610's
`attach`). It sends no report until a stream runs.

## 4. Differences from the task file

- **Root CMake still needs SDL2.** `/Users/nl/Documents/chiaki-ng-wsWZ/CMakeLists.txt` line
  154 calls `find_package(SDL2 MODULE REQUIRED)` for the macOS app, and
  `/Users/nl/Documents/chiaki-ng-wsWZ/cmake/FindSDL2.cmake` stays. Both are outside TSK-612's
  files. Nothing links SDL now, but a Mac without Homebrew `sdl2` cannot configure. Remove
  the `find_package` block (and the "SDL2 in macos/" word in the comment at line 80) in a
  follow-up.
- **`git grep` is not empty.** 13 comment lines cite SDL sources (§3.2). No code uses SDL.
- **`Input.rumbleTargets` removed.** The task file names it as a helper to keep. It takes the
  SDL controller type, and TSK-610-report §5 does not list it.
- **Step 2 temporary state.** The step 2 commit shows "not available" in the Controllers tab.
  Step 3 replaces it.
- **No clean rebuild.** The final build is incremental in `build-wsWZ` (the `-c` clean option
  was not allowed in this session). CMake configured again: `macos/CMakeLists.txt` changed and
  the sources are globbed with `CONFIGURE_DEPENDS`.

## 5. Not checked (owner, CHECKLIST §5)

Streaming on the Mac: keyboard, mouse, controllers, rumble, triggers, haptics, sound,
microphone, and the Input Monitoring prompt from a Finder start.
