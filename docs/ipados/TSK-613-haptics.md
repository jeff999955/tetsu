# Task TSK-613: haptics fixes (stop the iPad error flood; iPad haptics as sound on USB)

One agent does this whole task. Read `AGENTS.md`, [README.md](README.md) (§5 contract CON-605;
§7a DEC-605, DEC-607, DEC-608), [TSK-610-report.md](TSK-610-report.md), [TSK-611-report.md](TSK-611-report.md) and
[TSK-608-haptics.md](TSK-608-haptics.md) (archived: read it for the facts, do not merge its branch).

| | |
|---|---|
| Branch | `ipados/haptics-fix`, from `plan/ipados` at `902012b7` or later |
| Worktree | `/Users/nl/Documents/chiaki-ng-wsHP` |
| Owns (edit only these) | `macos/Sources/Input/GameController/GameControllerFeedback.swift`; `macos/Sources/Session/AVAudio/**` (iOS-only changes: the Mac behaviour must not change); `macos/Sources/Platform/macOS/Input/HapticAudio.swift` (only to move `HapticAudioConverter` out); one new shared file `macos/Sources/Input/HapticAudioConverter.swift`; one new shared file `macos/Sources/Input/HapticAudioBus.swift`; `macos/Tests/Input/GameController/**`, `macos/Tests/Input/MacControllerTests.swift` (converter tests may move), `macos/Tests/Session/AVAudio/**`; `docs/ipados/README.md` §5 (CON-605 text only); `docs/ipados/CHECKLIST.md` §3 (item 3.4 text only); `docs/ipados/TSK-613-report.md` (new) |
| Must not edit | `lib/**`, `macos/RenderMetal/**`, `macos/Sources/Core/Contracts.swift`, `macos/Sources/App/**`, `macos/Sources/AppPad/**`, the other files of `macos/Sources/Platform/**`, the settings key names, the test runner's `main.swift` |
| Runs in parallel with | Nothing |

## 1. Why: the problem

The owner's iPad run (2026-12-05, iPad Pro M4, iPadOS 27, DualSense on USB) logs this line
about once a second for the whole stream:

```
HapticUtils.h:78    _Haptic_Check: -[CHHapticEngine startAndReturnError:]: self.player != nil error -4810
[E] Input: GameController: haptic player failed: The operation couldn't be completed. (com.apple.CoreHaptics error -4810.)
```

- `self.player != nil` is Apple's text, not ours. It is the known iPadOS 27 fault (DEC-605): every
  Core Haptics engine on the DualSense fails. The official PS Remote Play app has no haptics
  either. We cannot fix Core Haptics.
- The flood is ours: `HapticChannel.send()` calls `startPlayer()` on every rumble and
  haptics packet; the 1 s limit then retries for the whole stream.

The same run also logs:

```
Audio session active: play and record, route out [DualSense Wireless Controller] in [DualSense Wireless Controller]
Audio Device 'Auto' opened with 2 channels @ 48000.000000 Hz, buffer size 9600, hardware 4 channels @ 48000.000000 Hz
```

So on USB, iPadOS already sends the stream sound to the DualSense's audio device, and that
device has 4 channels. On the Mac, the real haptics are the PS5's haptic stream played on
channels 3 and 4 of that device (task TSK-610, `HapticAudio.swift`; CHECKLIST 5.8 passed). The
same path can give the iPad real haptics on USB, without Core Haptics.

## 2. What to do (one commit per step)

1. **Stop the flood (both platforms).** In `HapticChannel`: after a start failure, mark the
   channel failed until the next `attach` or `streamStarted`. Do not retry from `send()`.
   Log once per channel per stream, with the error domain and code (for example
   `CoreHaptics -4810`). A `resetHandler` call may try one new start. Keep the Mac behaviour
   for working engines (Xbox, DualShock 4). Unit test: an engine stand-in that always throws
   gives one log line and one start attempt for many `send` calls. If `CHHapticEngine` cannot
   be replaced in a test, put the retry rule in a small pure type and test that.
2. **Probe on the iPad (the owner runs it).** At stream start on iOS, log one line with the
   audio route: the output port type and name, `outputNumberOfChannels`,
   `maximumOutputNumberOfChannels`, and the channel count of the output node's hardware
   format. Behind the environment variable `CHIAKI_HAPTIC_AUDIO_PROBE=1`, also play 0.5 s of
   a quiet 150 Hz tone (amplitude at most 0.1) on channels 3 and 4 only, once per stream.
   The owner sets the variable in the Xcode scheme, runs it, says if the controller
   vibrated, and pastes the lines.
3. **Haptics as sound on iOS.** Only when the route out is the DualSense (port name contains
   "Wireless Controller") and the hardware has 4 or more output channels:
   - Ask the session for 4 output channels (`setPreferredOutputNumberOfChannels`) and give the
     output a 4-channel format. Stream sound on channels 1 and 2, haptics on 3 and 4.
   - Move `HapticAudioConverter` (pure, tested) from `Platform/macOS/Input/HapticAudio.swift`
     to `Input/HapticAudioConverter.swift`, unchanged, so iOS can use it.
   - `Input/HapticAudioBus.swift`: a small lock-protected ring (at most 10 ms queued, the newest
     wins, as on the Mac) that `GameControllerFeedback.haptics(_:)` writes on iOS and the iOS
     `AVAudioOutput` reads for channels 3 and 4. It must never block the lib/ thread or the
     audio thread.
   - Rules: the volume setting does not scale the haptics; the haptic override setting does.
     At volume 0 the stream sound is silent but the haptics still play. Rumble from the PS5
     (`rumble(left:right:)`) while haptic sound runs: map it to a low tone on channels 3 and 4
     (as `Input.hapticRumbleStrength` does the other way) only if it is small and safe; else
     leave rumble out and write why in the report.
   - While haptic sound runs, do not start Core Haptics. On every other route, Core Haptics
     with the rule of step 1.
   - If the route changes during a stream (cable out), fall back to 2 channels and log once.
   - The Mac code path must not change: `#if os(iOS)` around the new output code.
4. **Contract and checklist.** README §5 CON-605: the haptic sound path on iOS (who writes the bus,
   who reads it). CHECKLIST 3.4: "USB: haptics felt (haptic sound on channels 3 and 4).
   Bluetooth: none (iPadOS 27, DEC-605)."

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsHP`: `121 of 121` (takion flaky under load, OPN-606:
  report the line as it is). App tests (`build-wsHP/macos/chiaki-macos-tests
  macos/Tests/Fixtures`): `N of N macOS tests passed`, N = 122 plus your new tests; skipped =
  9 plus any new.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsHP-ios` builds. **No Simulator (DEC-608).**
- `git grep -n "startPlayer()" macos/Sources/Input/GameController/GameControllerFeedback.swift`:
  no call from `send`.
- Mac app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-HP` for 5 s: no new error.
  Delete the test domain after.
- `TSK-613-report.md`: the commits, the counts, the new CON-605 text, the probe lines the owner must
  look for, and what you could not check.

## 4. Rules

- **No GUI automation.** Agents never pair, wake, stream, sign or install on a device. Never
  read or write the owner's settings domain.
- Do not play loud sound: tests use silence or volume 0.
- If a step needs a file outside your Owns row, stop and report.

## Not your check

- The iPad probe (step 2) and haptics felt in a game (step 3, CHECKLIST 3.4): the owner runs
  them through Xcode on the iPad.
- Mac haptics (CHECKLIST 5.8) after the merge: the owner.
