# Task TSK-605: AVAudioEngine sound and microphone

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) (§5 is the
contract) first.

| | |
|---|---|
| Branch | `ipados/avaudio`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsA` |
| Owns (edit only these) | `macos/Sources/Session/AVAudio/**`, `macos/Tests/Session/AVAudio/AVAudioTests.swift` |
| Must not edit | `macos/Sources/Core/Contracts.swift`, `macos/Sources/Session/Microphone.swift`, `StreamSession.swift`, `macos/Sources/Platform/**`, `lib/**` |
| Runs in parallel with | TSK-603, TSK-604, TSK-606 |

## 1. Why: the problem

On iOS, `Backends.makeAudioOutput` and `makeMicrophoneCapture` return stubs: the stream has
no sound and no microphone. SDL is macOS only. Wave 3 uses the same code on the Mac.

## 2. What to do

Make one commit per step. The code must build on macOS and iOS (README CON-604).

1. **Sound output.** `Session.AVAudioOutput` (`AudioOutputBackend`):
   - `AVAudioEngine` with an `AVAudioSourceNode` that reads from a lock-free ring
     (`Session.ByteRing` is shared and may be used); `push` writes into it on the opus
     thread and never blocks; an empty ring plays silence;
   - the ring size follows `bufferSize` (bytes), as the SDL output does;
   - `setVolume` (0 to 128) scales the samples; `push` calls `echo` with the scaled bytes
     (the microphone's echo cancellation needs them, README CON-605);
   - `deviceName` is ignored on iOS ("Auto" only); on macOS, "Auto" or empty means the
     default device.
2. **Audio session (iOS only).** One small helper in `AVAudio/`:
   - category `.playAndRecord` with `.allowBluetoothHFP`, `.allowBluetoothA2DP` and
     `.defaultToSpeaker`, mode `.default`; active while a stream runs;
   - handle interruptions (a call, Siri) and route changes: pause and resume the engine;
   - ask for microphone permission only when the microphone opens.
3. **Microphone.** `Session.AVAudioMicrophoneCapture` (`MicrophoneCaptureBackend`):
   - the engine's input node, converted to S16 interleaved at the requested rate and
     channels with `AVAudioConverter`;
   - `open` starts paused; `setMuted(false)` delivers PCM through `capture` on the
     backend's thread in blocks of `bufferSize` frames; `close` stops and drops `capture`;
   - if permission is denied: `open` returns false and logs one line.
4. **Tests.** In `AVAudioTests.swift`: the ring write and read with volume scaling; the echo
   bytes equal the played bytes; the S16 conversion of a known float buffer; open and close
   without a device in the Simulator do not crash (skip a test with `TestSkipped` if the
   Simulator has no audio device, and say so).

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsA`: `121 of 121`, `N of N macOS tests passed`
  (85 + your tests; state N). The Mac app still uses SDL (no behaviour change).
- Simulator: `scripts/build-ipados.sh -s -b build-wsA-sim -u <your simulator>`:
  app tests `N of N iPadOS tests passed` (state N and skips).
- Device (unsigned): `scripts/build-ipados.sh -b build-wsA-ios` builds.

Not your check: sound and the microphone on the iPad (the owner).
