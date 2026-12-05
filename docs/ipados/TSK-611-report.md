# Task TSK-611 report: Mac sound and microphone on AVAudioEngine, with device choice

Branch `ipados/mac-audio`, from `plan/ipados`. Worktree `/Users/nl/Documents/chiaki-ng-wsWA`.

## 1. What changed

| Step | Change |
|---|---|
| 1 | New `/Users/nl/Documents/chiaki-ng-wsWA/macos/Sources/Platform/macOS/Session/AudioDevices.swift`. It lists the Core Audio output and input device names. It maps a name to an `AudioDeviceID`. |
| 2 | `AVAudioOutput` sets the named device on macOS. It moves to the default device if the named device goes away. |
| 3 | `AVAudioMicrophoneCapture` does the same for the input device. |
| 4 | Five new Mac tests in `/Users/nl/Documents/chiaki-ng-wsWA/macos/Tests/Session/AVAudio/AudioDevicesTests.swift`. |

`Backends` is unchanged. The Mac app still uses SDL until task TSK-612.

## 2. The AudioDevices type, for task TSK-612

`AudioDevices` is a top-level `public final class`, `@Observable @MainActor`, in module
`ChiakiMacCore` (macOS only).

| Member | Replaces | Use |
|---|---|---|
| `static let shared` | `SDLRuntime.shared` (for audio) | The one instance. The first use starts the Core Audio listeners. |
| `private(set) var outputDevices: [String]` | `SDLRuntime.audioOutputDevices` | Output names. Observable. |
| `private(set) var inputDevices: [String]` | `SDLRuntime.audioInputDevices` | Input names. Observable. |
| `func refresh()` | `SDLRuntime.refreshAudioDevices()` | Reads the lists again. It assigns a list only when it changed. |
| `var devicesChanged: (() -> Void)?` | `SDLRuntime.audioDevicesChanged` | Called on the main actor after a list or a default device changed. |
| `nonisolated static func resolve(_ name: String, input: Bool) -> Selection` | (new) | Any thread. Empty, "Auto" or unknown name: the default device. Unknown name: one log line per name. |
| `nonisolated static func deviceID(named: String, input: Bool) -> AudioDeviceID` | (new) | `resolve(...).id`. |
| `struct Selection` (`id`, `name`, `isDefault`) | (new) | `name` is "Auto" for the default device. |

Internal helpers: `device(named:input:)`, `defaultDevice(input:)`, `isAlive(_:)`,
`names(input:)`, and `final class AliveWatch` (watches one device for the backends).

Notes for TSK-612:
- Touch `AudioDevices.shared` once at app start, so that the lists update from the start.
- `Input.Manager` watches `sdl.audioOutputDevices` with `withObservationTracking` (DualSense
  audio). Watch `AudioDevices.shared.outputDevices` the same way.
- The lists update on `kAudioHardwarePropertyDevices`, `kAudioHardwarePropertyDefaultOutputDevice`
  and `kAudioHardwarePropertyDefaultInputDevice`.

## 3. Device names

The names are the SDL2 names: the Core Audio name without trailing spaces, only devices with
channels in that direction. A one-off program compared both lists on this Mac. They are the
same:

```
out|LG ULTRAGEAR+|
out|DualSense Wireless Controller|
out|MacBook Pro Speakers|
in|そらのわお ver.2 Microphone|
in|Live Gamer Ultra 2.1-Audio|
in|DualSense Wireless Controller|
in|MacBook Pro Microphone|
```

## 4. Behaviour on macOS

- The backends set `kAudioOutputUnitProperty_CurrentDevice` only for a named device. The
  default device is not set: the engine then follows the system default, as SDL did.
- The device is set before the engine reads the format of the node.
- If setting the named device fails, or the engine does not start on it, the backend uses
  the default device.
- If the named device goes away during a stream, the backend makes a new engine on the
  default device and logs one line. The sound out keeps its ring. The microphone keeps its
  `capture` closure and runs only if not muted.
- Not changed: the buffer size meaning, volume 0 to 128, nothing written and no echo at
  volume 0, microphone blocks of `bufferSize/4` frames of S16 interleaved PCM, the
  microphone starts paused.
- `/Users/nl/Documents/chiaki-ng-wsWA/macos/Info.plist.in` line 33 has `NSMicrophoneUsageDescription`. The built
  `ChiakiMac.app` has it too.
- iOS is not changed: all new code is under `#if os(macOS)`.

## 5. Checks

| Check | Result |
|---|---|
| `cd /Users/nl/Documents/chiaki-ng-wsWA && scripts/build-macos.sh -b build-wsWA` | `121 of 121 (100%) tests successful, 0 (0%) test skipped.` |
| Mac app tests | `113 of 113 macOS tests passed`, `8 tests skipped on macOS` |
| `cd /Users/nl/Documents/chiaki-ng-wsWA && scripts/build-ipados.sh -s -b build-wsWA-sim -u chiaki-wsWA` | `116 of 116 (100%) tests successful, 5 (4%) test skipped.` |
| iPadOS app tests | `102 of 102 iPadOS tests passed`, `19 tests skipped on iPadOS` |
| `cd /Users/nl/Documents/chiaki-ng-wsWA && scripts/build-ipados.sh -b build-wsWA-ios` | `==> Built (unsigned): /Users/nl/Documents/chiaki-ng-wsWA/build-wsWA-ios/macos/Release-iphoneos/ChiakiPad.app` |
| `cd /Users/nl/Documents/chiaki-ng-wsWA && CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-WA build-wsWA/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac`, stopped after 5 s | 4 info lines. 0 lines match "error". |

## 6. Differences from the task file

- The runner `/Users/nl/Documents/chiaki-ng-wsWA/macos/Tests/Runner/main.swift` is not in the Owns row. The new tests are in
  `AVAudioTests.all` (`+ macDeviceTests`).
- Mac: 108 + 5 = 113 tests. All five ran: none skipped. The test runner already has
  microphone permission, so the microphone test opened the default microphone for less
  than 3 s. It did not show a prompt.
- iPadOS: the five tests skip there (macOS only). N stays 102. The log has 19 `skip` lines; 5 of them are the new tests.
- `AVAudioTests` did not abort in the Simulator.
- The Core Audio lookup moved from `AVAudioOutput` to `AudioDevices`.
  `AVAudioOutput.deviceID(named:input:)` and `selectDevice(named:input:on:)` are gone.
  `AVAudioOutput.setDevice(_:on:)` is new. All are internal.
- The Mac app check does not run the new code: `Backends` still uses SDL.
- The fallback after a device loss is in the code, but no test runs it: a test cannot unplug a device.
- The app did not write the test domain: `defaults delete com.chiaki.ChiakiMac.test-WA`
  printed `Domain ... not found`.

## 7. Not checked

- Sound and microphone in a real stream, and a device that goes away during a stream. The
  owner checks them after TSK-612.
