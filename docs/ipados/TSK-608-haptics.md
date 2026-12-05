# Task TSK-608: DualSense rumble and haptics do not work on the iPad

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) (§5 is the
contract) first.

| | |
|---|---|
| Branch | `ipados/haptics`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsF2` |
| Owns (edit only these) | `macos/Sources/Input/GameController/**`, `macos/Tests/Input/GameController/GameControllerTests.swift` |
| Must not edit | `macos/Sources/Session/**` (also `Session/AVAudio/`), `Contracts.swift`, `macos/Sources/Platform/**`, `lib/**` |
| Runs in parallel with | Nothing |

## 1. Why: the problem

The owner streamed on the iPad Pro M4 with a DualSense (2026-12-05). The owner felt no rumble
and no haptics in a game (CHECKLIST 3.4). The app's stderr, captured with
`xcrun devicectl device process launch --console`, shows this at stream start, two times (one
per handle), and no later haptic line:

```
[chiaki] [I] Session request successful
[E] Input: GameController: haptic player failed: Couldn't communicate with a helper application.
[chiaki] [I] Starting ctrl
[E] Input: GameController: haptic player failed: Couldn't communicate with a helper application.
```

"Couldn't communicate with a helper application" is the text of an XPC connection error
(most likely `NSCocoaErrorDomain` 4097, `NSXPCConnectionInterrupted`). The code is in
`GameControllerFeedback.swift`: `makeChannels()` makes one `CHHapticEngine` per handle with
`GCDeviceHaptics.createEngine(withLocality:)`; `HapticChannel.startPlayer()` starts the
engine and a looping continuous player.

## 2. Likely causes (check them, do not trust them)

1. **Audio session change at the same time.** At stream start, `Session/AVAudio/
   AudioSessionLink.swift` calls `setCategory(.playAndRecord, …)` and `setActive(true)`.
   Core Haptics uses the audio session. A category change while the engine starts can
   break the engine's XPC connection.
2. **No retry after the first failure.** `startPlayer()` retries only from `send(_:)` and
   only once a second. If `send` is not called (no feedback events reach the channel), or
   if a retry fails without a log, the channel stays dead. The log shows no second attempt.
3. **Engine options.** `playsHapticsOnly = true` and `isAutoShutdownEnabled = false` on a
   controller engine: check that GameController's engines accept them.
4. **No events.** Check that rumble (`CHIAKI_EVENT_RUMBLE`) and haptic packets reach
   `Input.GameControllerFeedback` during a stream at all.

## 3. What to do

1. **Diagnostics** (one commit). Log, once per event kind, with the error's domain and code:
   engine creation per locality, each `startPlayer` attempt and result, `stoppedHandler`
   reason, `resetHandler`, and the first rumble and the first haptics packet that reach the
   feedback sink. Keep the per-packet path free of logs.
2. **Fix** (one commit). Make the haptic channel recover by itself:
   - retry a failed start with a timer (for example after 0.5 s, 1 s, 2 s, then every 2 s
     while the stream runs), not only from `send`;
   - restart after `stoppedHandler` (all reasons but an app-requested stop) and after
     `resetHandler`;
   - if cause 1 holds, delay the first start until the audio session is set, or retry
     after an audio session route or interruption notification. You may observe
     `AVAudioSession` notifications. You must not edit `Session/`.
   - change the engine options only if cause 3 holds.
   If the fix needs a file outside your Owns row, stop and report.
3. **Tests** (one commit). Unit tests for the retry schedule and the restart rules, with a
   fake engine or a fake clock. The real engine cannot run in the Simulator or on the Mac
   without a controller.

## 4. Expected result

- Mac: `scripts/build-macos.sh -b build-wsF2`. `chiaki-unit` is flaky on this Mac now (two
  takion tests, handover OPN-606): report its line as it is. Run
  `build-wsF2/macos/chiaki-macos-tests macos/Tests/Fixtures`: `N of N macOS tests passed`,
  N = 103 plus your new tests, `7 tests skipped on macOS`.
- Simulator: `scripts/build-ipados.sh -s -b build-wsF2-sim -u chiaki-wsF2` (create the
  Simulator, delete it at the end): `116 of 116`, 5 skipped; `N of N iPadOS tests passed`,
  N = 100 plus your new tests, `10 tests skipped on iPadOS`.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsF2-ios` builds.
- The report says which likely cause the code supports, and which log lines the owner's
  next run will show for each cause.

## Not your check

- Rumble and haptics felt on the iPad. The coordinator captures the iPad log while the owner
  streams.
