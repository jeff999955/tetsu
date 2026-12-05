# Task TSK-613 report: haptics fixes (stop the iPad error flood; iPad haptics as sound on USB)

Branch `ipados/haptics-fix`, from `plan/ipados` at `a22bb730`. Written 2026-12-05.
Worktree: `/Users/nl/Documents/chiaki-ng-wsHP`.

## 1. What changed

| Step | Change | Files |
|---|---|---|
| 1 | A failed Core Haptics channel stays off. `send()` never starts the player. One log line per channel per stream, with the error domain and code. | `macos/Sources/Input/GameController/GameControllerFeedback.swift` |
| 2 | iOS: one `Audio route:` line at each output engine start. With `CHIAKI_HAPTIC_AUDIO_PROBE=1`: a 0.5 s tone on channels 3 and 4. | `macos/Sources/Session/AVAudio/AVAudioOutput.swift`, new `macos/Sources/Session/AVAudio/HapticSound.swift` |
| 3 | iOS: the haptics as sound on channels 3 and 4 when the route is the DualSense on USB. | new `macos/Sources/Input/HapticAudioBus.swift`, new `macos/Sources/Input/HapticAudioConverter.swift`, `AVAudioOutput.swift`, `GameControllerFeedback.swift`, `macos/Sources/Platform/macOS/Input/HapticAudio.swift` (converter moved out) |
| 4 | Contract CON-605 and CHECKLIST 3.4. | `docs/ipados/README.md`, `docs/ipados/CHECKLIST.md` |

### 1.1 Start rule (step 1)

- `Input.HapticStartGate` (pure) holds the rule. `start(on:)` starts the player one time.
- The stopped handler starts a working engine again. This keeps the Mac behaviour for Xbox and DualShock 4.
- A failed channel does not start again. The reset handler gives one new start per channel.
- New channels come with each `attach` and `streamStarted`. So the rule resets per stream.
- The log line: `GameController: haptic player failed (CoreHaptics -4810), haptics off for this controller until the next stream: …`.
- `HapticChannel` uses the engine through a small protocol (`HapticEngineControl`). The test uses a stand-in engine that always throws.

### 1.2 Haptic sound on iOS (step 3)

- Rule: an output port name contains "Wireless Controller", `maximumOutputNumberOfChannels` is 4 or more, the hardware format has 4 or more channels, and the stream runs at 48 kHz.
- The output asks for 4 channels (`setPreferredOutputNumberOfChannels(4)`). It uses a 4-channel format with a discrete layout on both links. So the mixer does not up-mix.
- Channels 1 and 2: the stream sound, scaled by the volume. Channels 3 and 4: the bus, not scaled by the volume.
- `GameControllerFeedback.haptics(_:)` writes the bus with the haptic override as the scale.
- At volume 0 the stream sound is silent. The haptics still play: `isSilence` is set only when both are empty.
- Rumble: a 100 Hz tone on channels 3 (left motor) and 4 (right motor). Amplitude: level × 0.5 of full scale. It is cleared at stream stop and when the bus becomes inactive.
- While the bus is active, `GameControllerFeedback` makes no Core Haptics engine. On every other route, Core Haptics runs with the step 1 rule.
- Route change with other output ports: the output makes a new engine with 2 or 4 channels and logs one line.
- The bus: a preallocated ring of 100 ms. The writer converts outside the lock. A full ring drops its oldest frames.
- The reader never waits: `withLockIfAvailable`. A busy lock gives one silent render.
- After each read, at most 10 ms (480 frames) stay queued. The newest frames win.

## 2. New CON-605 text (README §5)

> - **Haptic sound on iOS (task TSK-613).** When the route out is the DualSense on USB (port name
>   contains "Wireless Controller", 4 or more channels, 48 kHz), `Session.AVAudioOutput`
>   opens 4 channels: the stream sound on 1 and 2, the haptics on 3 and 4. It marks
>   `Input.HapticAudioBus.shared` active, and inactive on close or on a route change.
>   Writer: `Input.GameControllerFeedback.haptics(_:)` (lib/ thread) converts with
>   `Input.HapticAudioConverter` (now in `Input/`) and writes the bus; its `rumble` writes a
>   capped tone level. Reader: the output's render block (audio thread). The haptic
>   override scales the haptics; the volume does not. While the bus is active, no Core
>   Haptics engine runs. On every other route, Core Haptics; a channel that fails to start
>   logs once and stays off until the next `attach` or `streamStarted`. The Mac does not
>   use the bus.

CHECKLIST 3.4 is now: "Rumble and haptics. USB: haptics felt (haptic sound on channels 3 and 4).
Bluetooth: none (iPadOS 27, DEC-605)."

## 3. Owner steps on the iPad

Both steps use the same build. The haptic sound (step 3) is on in every build. The variable
only adds the probe tone.

### 3.1 Probe (step 2)

1. Build and run ChiakiPad from Xcode with the branch `ipados/haptics-fix`.
2. In the Xcode scheme, set the environment variable `CHIAKI_HAPTIC_AUDIO_PROBE` to `1`.
3. Connect the DualSense with the USB cable.
4. Start a stream. Do not touch the controller.
5. Say if the controller vibrated for about 0.5 s at the stream start.
6. Paste the lines below from the Xcode console.

Expected lines (the numbers can differ):

```text
Audio route: out [USBAudio 'DualSense Wireless Controller'], outputNumberOfChannels 4, maximumOutputNumberOfChannels 4, ioBufferDuration 21 ms, hardware 4 channels @ 48000.0 Hz, haptic sound on (channels 3 and 4)
Haptic audio probe: 0.5 s tone, 150 Hz, amplitude 0.1, on channels 3 and 4
Audio Device 'Auto' opened with 2 channels @ 48000.000000 Hz, buffer size 9600, hardware 4 channels @ 48000.000000 Hz
[I] Input: GameController: haptic sound on the DualSense's channels 3 and 4; Core Haptics off
```

- `Audio Device 'Auto' opened with 2 channels` is the stream format. It stays 2. The output itself has 4.
- Look at `ioBufferDuration`. If it is much more than 10 ms, the haptics can stutter (see §6).

Lines that tell a fault:

```text
Haptic audio probe: no tone: the route has no DualSense with 4 channels at 48 kHz
Haptic sound: 4 output channels refused: <error>
Audio route: … haptic sound off
```

### 3.2 Haptics in a game (step 3, CHECKLIST 3.4)

1. Remove `CHIAKI_HAPTIC_AUDIO_PROBE` from the scheme (or set it to `0`).
2. Connect the DualSense with the USB cable. Start a stream.
3. Play a game with haptics (for example Astro's Playroom). Say if the haptics feel right.
4. Set the stream volume to 0. Say if the haptics still play.
5. Play a PS4 game with rumble, if you have one. Say if the rumble tone feels right.
6. Pull the USB cable during the stream. Say if the sound goes on from the iPad.

Lines to look for:

```text
[I] Input: GameController: haptic sound on the DualSense's channels 3 and 4; Core Haptics off
Haptic sound off: the route changed to [<port names>], the output falls back to 2 channels
[I] Input: GameController: haptic sound stopped; Core Haptics on
[E] Input: GameController: haptic player failed (CoreHaptics -4810), haptics off for this controller until the next stream: …
```

- The `haptic player failed` line can come one time per handle (left, right) per stream. It must not repeat every second.
- Apple prints `_Haptic_Check: … error -4810` one time for each start attempt. We cannot remove that line.
- Report any `Audio queue exceeded latency threshold` or `Audio output ring overflow` line.

## 4. Deviations and open points

- **Queue limit.** The task file says "at most 10 ms queued, as on the Mac". The Mac queue is 60 ms (`HapticAudioQueue.defaultLimit`, coordinator decision in TSK-610-report.md §2). I used 10 ms from the task file, as the backlog kept after each read (`HapticAudioBus.latencyFrames = 480`). The ring holds 100 ms before the writer drops old frames. If the iPad's IO buffer is long, the owner's `ioBufferDuration` value shows it.
- **Rumble.** I mapped it to a tone, because it is small and capped. 100 Hz, at most 0.5 of full scale, cleared at stream stop and at deactivation. Not felt on a device.
- **Core Haptics before the bus.** `streamStarted` runs before the audio output opens. So on the iPad, Core Haptics tries one start per handle at stream start. This gives Apple's `_Haptic_Check` line and our one `haptic player failed` line per handle, one time. Then the bus becomes active and the channels stop.
- **Core Haptics at stream end.** If the output closes before `streamStopped`, the bus becomes inactive while the stream is still active. Then `GameControllerFeedback` makes new channels once. On the iPad this can give one more start attempt and one more log line at stream end. I did not find the order on a device.
- **Background.** A working engine that the system stops (for example in the background) starts again from its stopped handler. If that start fails, the channel stays off until the next stream. Before, `send` retried every second.
- **New internal symbols.** `Input.HapticStartGate`, `Input.HapticEngineControl`, `Input.HapticPlayerControl`, `Input.CoreHapticsEngine`, `Input.CoreHapticsPlayer`, `Input.HapticAudioBus`, `Session.HapticSoundRoute`, `Session.HapticProbeTone`, and `Stream.renderHaptics`, `Stream.probeTone`, `Stream.hapticBus`. All are internal (not public). The task file allows the new files. `HapticChannel.init(engine:)` with a `CHHapticEngine` still works.
- **Shared pure code.** The route rule, the tone and the bus build on the Mac too, so the Mac tests reach them. The Mac output never calls them: all output wiring is `#if os(iOS)`.
- **New file in `Session/AVAudio/`.** `HapticSound.swift`. It is inside the Owns row (`macos/Sources/Session/AVAudio/**`).
- **Converter tests.** The converter tests stay in `macos/Tests/Input/MacControllerTests.swift`, unchanged (still skipped on iOS).
- **CHECKLIST line 10.** It still says "all lines pass except 3.4 (blocked, DEC-605)". I own only the 3.4 item text, so I did not change it. The coordinator updates it.
- **iPad build log.** `scripts/build-ipados.sh` prints `error: the following command failed with exit code 0 but produced no further output` after the munit warnings. The script exits 0 and prints `Built (unsigned)`. I did not compare it with a build of `plan/ipados`.

## 5. What I could not check

- The iPad probe (§3.1) and the haptics in a game (§3.2): they need the owner, the iPad and the PS5.
- If iPadOS accepts 4 output channels and maps the discrete layout to the DualSense's channels 3 and 4.
- The route change (cable out) on a device.
- The Mac haptics after the merge (CHECKLIST 5.8): the Mac path is not changed, but the owner checks it.

## 6. Report (AGENTS.md §7)

### 6.1 Commits

```text
$ git log --oneline plan/ipados..HEAD
42185ca6 HP step 3 fix: do not wait for the main queue in the haptic bus observer
f99dabd3 HP report: changes, checks, owner probe lines, deviations
6fc1cf34 HP step 4: contract C5 (haptic sound path on iOS) and CHECKLIST 3.4
42c9f028 HP step 3: iOS haptics as sound on the DualSense's channels 3 and 4 (USB)
45a21fa1 HP step 2: iOS audio route probe and the 4-channel output for the probe tone
7cd80826 HP step 1: stop the Core Haptics start flood (both platforms)
```

The fix commit after the report: the haptic bus observer had `queue: .main`, so a post under
the output's engine lock could wait for the main queue while the main queue waited for that
lock. The observer now has no queue and uses `DispatchQueue.main.async`. The commit of this
report update follows them.

### 6.2 Checks (task file §3)

| Check | Result |
|---|---|
| `scripts/build-macos.sh -b build-wsHP` (before the change, same worktree) | `121 of 121 (100%) tests successful, 0 (0%) test skipped.` `122 of 122 macOS tests passed` `9 tests skipped on macOS` |
| `scripts/build-macos.sh -b build-wsHP` (after the fix commit) | `121 of 121 (100%) tests successful, 0 (0%) test skipped.` `131 of 131 macOS tests passed` `9 tests skipped on macOS` (122 + 9 new tests; skipped 9 + 0) |
| `scripts/build-ipados.sh -b build-wsHP-ios` (after the fix commit) | `==> Built (unsigned): /Users/nl/Documents/chiaki-ng-wsHP/build-wsHP-ios/macos/Release-iphoneos/ChiakiPad.app` |
| Simulator | Not run (DEC-608). |
| `git grep -n "startPlayer()" macos/Sources/Input/GameController/GameControllerFeedback.swift` | `617: startPlayer()` (in `start(on:)`), `644: startPlayer()` (in `engineStopped()`). No call from `send`. |
| ChiakiMac.app, 5 s, `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-HP` | Log: `[chiaki] [I] Discovery Service detected new host with id 68286C564B5A`, `[ChiakiMac] Discovered PS5 (ready)`. No error. The domain was not created (`defaults delete`: `Domain 'com.chiaki.ChiakiMac.test-HP' not found`). |

New tests (all `ok`):

```text
ok    Input: GameController: haptic start rule (gate)
ok    Input: GameController: failing haptic engine, one start and one log
ok    Input: GameController: working haptic engine restarts after a stop
ok    Input: GameController: haptic audio bus, channels 3 and 4, inactive drops
ok    Input: GameController: haptic audio bus, 10 ms backlog and full ring, newest wins
ok    Input: GameController: haptic audio bus, rumble tone capped and stopped
ok    Input: GameController: haptic sound render, bus on channels 3 and 4 only
ok    Session: AVAudio haptic sound: route rule (DualSense, 4 channels, 48 kHz)
ok    Session: AVAudio haptic sound: probe tone, quiet, 0.5 s, channels 3 and 4
```

The failing-engine test: 500 `send` calls give 1 start attempt and 1 log line that contains
`CoreHaptics -4810`. No test plays a sound.


## Result on the iPad (owner test, 2026-12-05): failed, given up

Device: iPad Pro 11-inch M4, iPadOS 27.2, DualSense on USB. Owner decision: give up, log
the failure.

### What was tried

| Try | Result |
|---|---|
| Core Haptics through GameController (TSK-608, TSK-613 step 1) | Every engine start fails: NSCocoaErrorDomain 4097 (`gamecontrollerd.haptics`), then CoreHaptics -4810 / -4811. On USB and Bluetooth. The official PS Remote Play app has no haptics either. |
| Haptic sound through the mixer (TSK-613 step 3) | Route accepted: `outputNumberOfChannels 4`, `hardware 4 channels @ 48000`. Not felt. |
| Haptic sound without the mixer, identity channel map, probe 1.5 s at 0.5 (TSK-613 step 5) | Not felt. The log proves the signal is written: `ch3/ch4 peak 0.500/0.500` (probe), `0.791/0.826` with 20976 to 42336 bus frames per 2 s (game haptics). Channel map `[0, 1, 2, 3]`. Output node input `4 ch, 48000.0 Hz, layout tag 0x00930004`. Route channels: `DualSense Wireless Controller 1` to `4`, label unknown (4294967295). `outputVolume 0.75`. |

Conclusion: iPadOS 27.2 takes 4 output channels on the DualSense but does not pass channels
3 and 4 to the haptic actuators, or the controller ignores them.

### Not tested (left open)

- **Mode theory.** The DualSense output report selects "compatible vibration" or haptics from
  audio. On the Mac the app sends the PS5's own report and the haptic sound works. On the
  iPad, `gamecontrollerd` talks to the controller; in the test the app still made Core
  Haptics engines at stream start and set trigger effects. If that puts the controller in
  rumble mode, it ignores channels 3 and 4. Test: (1) on the Mac, send a report with the
  compatible-vibration flag during haptic sound and see if it stops; (2) on the iPad, with
  `CHIAKI_HAPTIC_AUDIO=1`, make no Core Haptics engine and no trigger effects, then probe.
- **DriverKit** HID driver on the iPad: needs an Apple-granted entitlement and takes the
  controller from GameController. Not planned.

### State of the code

- The haptic sound is off unless `CHIAKI_HAPTIC_AUDIO=1` (`55847573`). The iPad sound has 2
  channels again. The probe (`CHIAKI_HAPTIC_AUDIO_PROBE=1`) and the evidence lines work only
  when it is on.
- The Core Haptics flood fix (step 1) stays: one failure line per handle per stream.
- To retest on a later iPadOS: set `CHIAKI_HAPTIC_AUDIO=1` and `CHIAKI_HAPTIC_AUDIO_PROBE=1`
  in the Xcode scheme, DualSense on USB, start a stream, feel for a tone every 10 s.
