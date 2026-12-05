# Task TSK-204: controllers, keyboard and mouse

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
(the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `native-ui/input`, from `apple-fork` after TSK-201 is merged |
| Worktree | `../chiaki-ng-wsI` |
| Owns (edit only these) | `macos/Sources/Input/**`, `macos/Tests/Input/**` (includes TSK-201's stubs) |
| Must not edit | everything else; in particular `gui/`, `lib/`, `macos/Sources/Core/**`, `macos/Sources/Session/**` |
| Runs in parallel with | TSK-202, TSK-203, TSK-205, TSK-206 |

## 1. Why: the problem

The owner plays with a controller. The Qt app reads it through SDL2
(`gui/src/controllermanager.cpp`, 984 lines). It also maps the keyboard and mouse to
controller input, and sends rumble, trigger effects and haptics back
(`streamsession.cpp:580-1000`, `:1426-1550`, `:1789`).

This task writes all input for the new app behind the protocols of contract CON-205. It keeps
SDL2 (open decision 2). It also writes the controller mapping screen.

## 2. What to do

One commit per step. Build after each step with `scripts/build-macos.sh -m -n -b build-wsI`.

**Step 1. Controller manager** (`ControllerManager.swift`).
1. Port `ControllerManager`: device add and remove events, open with `SDL_GameControllerOpen` (`controllermanager.cpp:384`). Register your event handler with `SDLRuntime`. Do not init, quit or pump SDL (contract CON-207).
2. Turn on the accelerometer and gyro (`:387-389`).
3. Read buttons, sticks, triggers, touchpad and motion into `ChiakiControllerState`.
4. Respect `allowJoystickBackgroundEvents` and `buttonsByPosition`.

**Step 2. Feedback** (`ControllerFeedback.swift`). Implement `ControllerFeedbackSink`.
1. Rumble with `SDL_GameControllerRumble` (`:848`, `:918`). Apply `rumbleHapticsIntensity`.
2. Trigger effects with `SDL_GameControllerSendEffect` (`:836`, `:884`, `:906`).
3. DualSense haptics: `haptics(_:)` is `nonisolated` and runs on a `lib/` thread (contract CON-205). Guard its state with a lock. Open the controller's USB audio device with SDL and play the samples (`streamsession.cpp:1426-1550`, `:1789`). Keep the retry (`WaitHaptics`, `RetryHaptics`, `:909-940`).
4. Respect `hapticOverride`. Use rumble when haptics are not available.
5. Send the DualSense feedback state (`SendFeedbackState`, `:988`; `DpadSendFeedbackState`, `:940`).

**Step 3. Keyboard and mouse** (`KeyboardMouse.swift`). Implement `handle(_:in:)`.
1. Port `HandleKeyboardEvent` (`:627`) with the key map from `SettingsStore` (Settings "Keys" tab).
2. Port mouse press, release and move (`:580-626`) and `mouseTouchEnabled` (mouse as touchpad).
3. Port the touch handling (`HandleTouchEvent`, `:683`).
4. Port the D-pad touch mode (`HandleDpadTouchEvent`, `:748`; `dpadTouchIncrement`, the four shortcuts).
5. Port the stream menu shortcuts (`streamMenuShortcut1` to `4`). Call `streamMenuRequested`.
6. Respect `keyboardEnabled`. Return `true` only for events you use.

**Step 4. Combine the sources.** Merge all controllers, the keyboard and the mouse into one
`ChiakiControllerState`, as `UpdateGamepads` does (`:839`). Call `onStateChanged` on each change.

**Step 5. Controller mapping** (`ControllerMappingView.swift`, `ControllerMappingModel.swift`).
1. Port the mapping flow of `QmlBackend`: begin, select button, update button, reset, apply, quit (`qmlbackend.h:155-162`).
2. Port `ControllerMappingDialog.qml` (350 lines) to SwiftUI.
3. Store the SDL mapping strings in `SettingsStore` (controller mappings) and apply them with `SDL_GameControllerAddMapping`.
4. Port the analog stick mapping option (`enableAnalogStickMapping`).
5. Replace TSK-201's stub `ControllerMappingView` with the real view. Keep its name and its `init()` (contract CON-205). TSK-206 shows it from the "Controllers" tab.

**Step 6. Controller list for the settings.** Replace TSK-201's stub `ConnectedControllersView`. It shows
the connected controllers: name, type, battery if SDL gives it. Keep its name and `init()`.

**Step 7. Tests** (`macos/Tests/Input/`). Fill `InputTests.all`.
1. The key map: each default key gives the right button.
2. The D-pad touch mode: touch positions give the right D-pad buttons.
3. Merging: two sources pressed together give the union. Sticks take the larger value.
4. Rumble intensity scaling.
5. Mapping strings: save, load and apply round trip.

## 3. Expected result

Run each check yourself. Report the actual output lines.

1. `scripts/build-macos.sh -b build-wsI` succeeds. It prints `113 of 113 (100%) tests successful` and the macOS test line with TSK-201's count. State the count as TSK-201's count plus your new tests.
2. Run the app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<task>` (contract CON-203). Delete that domain after the check. The app starts. Connect a controller if one is available. The log shows the controller name. If no controller is available, say so.
3. `git diff --stat apple-fork -- . ':!macos/Sources/Input' ':!macos/Tests/Input'` is empty.

Not your checks: rumble, triggers and haptics in a real stream. They need the owner and
the PS5. The integration step does them.
