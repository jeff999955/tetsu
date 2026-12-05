# Task TSK-611: Mac sound and microphone on AVAudioEngine, with device choice

One agent does this whole task. Read `AGENTS.md`, [README.md](README.md) (§5 is the
contract) and [TSK-605-avaudio.md](TSK-605-avaudio.md) first.

| | |
|---|---|
| Branch | `ipados/mac-audio`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsWA` |
| Owns (edit only these) | `macos/Sources/Session/AVAudio/**` (shared with the iPad: the iPad behaviour must not change), one new file `macos/Sources/Platform/macOS/Session/AudioDevices.swift`, `macos/Tests/Session/AVAudio/**`, `docs/ipados/TSK-611-report.md` (new) |
| Must not edit | `macos/Sources/Core/Contracts.swift`, `macos/Sources/App/**`, `macos/Sources/SettingsUI/**`, the SDL files (`Platform/macOS/Session/SDL*.swift`, `Platform/macOS/Core/SDLRuntime.swift`), `macos/Sources/Session/*.swift` outside `AVAudio/`, `macos/Sources/Input/**`, `macos/CMakeLists.txt`, `lib/**`, the test runner |
| Runs in parallel with | TSK-610 (Mac controllers). TSK-612 starts after both are merged. |

## 1. Why: the problem

The Mac plays the stream's sound and records the microphone through SDL2
(`Session.SDLAudioOutput`, `Session.SDLMicrophoneCapture`). The iPad uses AVAudioEngine (task
TSK-605: `Session.AVAudioOutput`, `Session.AVAudioMicrophoneCapture`). Wave 3 removes SDL from the
Mac. The Mac has what the iPad does not: the owner can pick the output and input device by
name in Settings > Audio (`settings.audio_out_device`, `settings.audio_in_device`; the empty
name is the system default). SDL on macOS lists Core Audio device names, so the stored names
are Core Audio names.

## 2. What to do (one commit per step)

1. **Device list.** `AudioDevices.swift` (macOS only): an `@Observable @MainActor` list of
   the Core Audio output and input device names, updated on
   `kAudioHardwarePropertyDevices` and default-device changes, and a lookup from a name to an
   `AudioDeviceID` (empty or unknown name: the default device; unknown name: log once). It
   replaces `SDLRuntime.audioOutputDevices`, `audioInputDevices` and `refreshAudioDevices()`
   for task TSK-612. Name the type and its members in your report.
2. **Output on macOS.** Make `AVAudioOutput` honour `deviceName` on macOS: set the output
   unit's current device (`kAudioOutputUnitProperty_CurrentDevice`) before the engine starts.
   On macOS there is no `AVAudioSession`: keep `AudioSessionLink` a no-op there. Keep the
   SDL behaviour that the session depends on: the same buffer size meaning, volume 0 to 128,
   nothing written at volume 0. If the chosen device goes away during a stream, fall back to
   the default device and log once.
3. **Microphone on macOS.** The same for `AVAudioMicrophoneCapture` and the input device.
   macOS asks for microphone permission the first time: the app already has
   `NSMicrophoneUsageDescription` (check `macos/Info.plist*`, report if missing; do not edit
   it). Same frame format and block size as the SDL capture (`bufferSize/4` frames, S16
   interleaved), starts paused.
4. **Tests.** Mac tests: the device list is not empty on this Mac, name lookup (default,
   unknown), output opens on the default device and on a named device at volume 0, the
   microphone opens and delivers blocks of the right size (skip with `TestSkipped` if the
   permission is denied; never show a prompt from a test you cannot answer: check
   `AVCaptureDevice.authorizationStatus(for: .audio)` first).

Do not change `Backends`: the Mac app still uses SDL until TSK-612.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsWA`: `121 of 121` (takion flaky under load, OPN-606:
  report the line as it is). App tests: `N of N macOS tests passed`, N = 108 plus your new
  tests, 8 skipped plus yours.
- Simulator: `scripts/build-ipados.sh -s -b build-wsWA-sim -u chiaki-wsWA` (create and delete
  the Simulator): `116 of 116`, 5 skipped; `N of N iPadOS tests passed`, N = 102 plus your
  iOS tests. `AVAudioTests` may abort in the Simulator (known fault): report it.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsWA-ios` builds.
- Mac app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-WA` for 5 s: no new error.
  Delete the test domain after.

## 4. Rules

- **No GUI automation.** No keystrokes or clicks through System Events, AppleScript or any
  other tool.
- Do not play loud sound: tests use volume 0 or silence.
- If a step needs a file outside your Owns row, stop and report.

## Not your check

- Sound and microphone in a real stream: the owner checks them after TSK-612.
