# Task TSK-604: GameController input and feedback

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) (§5 is the
contract) first.

| | |
|---|---|
| Branch | `ipados/gamecontroller`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsG` |
| Owns (edit only these) | `macos/Sources/Input/GameController/**`, `macos/Tests/Input/GameController/GameControllerTests.swift` |
| Must not edit | `macos/Sources/Core/Contracts.swift` (the protocols), `macos/Sources/Platform/**`, other shared Swift, `lib/**` |
| Runs in parallel with | TSK-603, TSK-605, TSK-606 |

## 1. Why: the problem

On iOS, `Backends.makeInput(settings:)` returns `Input.GameControllerSource`, a stub. SDL
cannot be used on iOS. The owner plays with a DualSense only (PLAN §4). Wave 3 will use
the same code on the Mac, so it must build and behave the same on both platforms.

## 2. What to do

Make one commit per step. The code must build on macOS and iOS (README CON-604).

1. **Controller state.** `Input.GameControllerSource` (`ControllerStateSource`):
   - track `GCController` connect and disconnect; use the first DualSense (or the first
     extended gamepad if none);
   - map every button, both sticks, both triggers (analog), the D-pad, Options, Create,
     the PS button and the touchpad click to `ChiakiControllerState`, as SDL does today
     (`Platform/macOS/Input/ControllerManager.swift` is the reference);
   - touchpad: both fingers (`GCDualSenseGamepad.touchpadPrimary`/`Secondary`) to the
     touch fields, scaled to `Input.controllerTouchpadMaxX/Y`;
   - motion: `GCMotion` gravity, user acceleration and rotation rate to the gyro and accel
     fields, in the units and axes `lib/` expects (compare with the SDL path);
   - send a new state on every change through `onStateChanged`, on the main actor;
   - the stream menu: the same button combination as the Mac app opens it
     (`streamMenuRequested`); see `Platform/macOS/Input/InputManager.swift`.
2. **Feedback.** `Input.GameControllerFeedback` (`ControllerFeedbackSink`):
   - `rumble(left:right:)`: two continuous Core Haptics players on the controller's
     handles (`GCController.haptics`, localities `.leftHandle` and `.rightHandle`);
   - `haptics(_:)`: the PS5's haptic PCM (interleaved stereo S16, 3 kHz, see
     `StreamSession.swift`) becomes an intensity envelope per channel, played on the same
     handles. Called on a lib/ thread: copy and hand off, never block;
   - `triggerEffects(_:)`: map the PS5 effect bytes to `GCDualSenseAdaptiveTrigger`
     (off, feedback, weapon, vibration; the slope and multi-position modes if the bytes
     say so). Unknown effects turn the trigger off and log once per effect kind;
   - light bar: the colour the PS5 sends, if `lib/` reports it (check
     `ChiakiControllerState` and the session callbacks; if it is not reported, log the
     gap and skip).
3. **Tests.** In `GameControllerTests.swift`: the state mapping from a fake input snapshot
   (buttons, sticks, triggers, touch scaling, motion axes); the trigger effect parsing for
   each mode and an unknown mode; the haptic PCM to envelope function. No real controller.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsG`: `121 of 121`, `N of N macOS tests passed`
  (85 + your tests; state N). The Mac app still uses SDL (no behaviour change).
- Simulator: `scripts/build-ipados.sh -s -b build-wsG-sim -u <your simulator>`:
  app tests `N of N iPadOS tests passed` (state N and skips).
- Device (unsigned): `scripts/build-ipados.sh -b build-wsG-ios` builds.
- In your report: the PS5 trigger effect kinds you map, and the ones you do not.

Not your check: a real DualSense on the iPad (the owner).
