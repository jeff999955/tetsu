# Task TSK-207: carry out the owner's decisions

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
first, in particular "Owner decisions" (DEC-201–DEC-215).

| | |
|---|---|
| Branch | `native-ui/decision-fixes`, from `native-ui/integration` |
| Worktree | `../chiaki-ng-wsF1` |
| Owns (edit only these) | `macos/Sources/App/AppModel.swift`, `macos/Sources/Input/**`, `macos/Tests/Input/**`, `macos/Sources/Session/**`, `macos/Tests/Session/**`, `macos/Sources/Hosts/**`, `macos/Tests/Hosts/**`, `macos/Sources/SettingsUI/VideoTab.swift`, `macos/Sources/SettingsUI/StreamTab.swift`, `macos/Sources/SettingsUI/GeneralTab.swift`, `docs/native-macos-ui/README.md`, `docs/native-macos-ui/PARITY.md` |
| Must not edit | `lib/`, `gui/`, `test/`, `macos/Sources/Core/**`, `macos/Render/**`, CMake files, `PLAN.md` |
| Runs in parallel with | TSK-209 |

## 1. Why: the problem

The owner decided 15 open points after wave 1. Five of them need code or document changes.
Two are bugs or gaps that make the app act differently from what the owner wants.

## 2. What to do

One commit per step. Build with `scripts/build-macos.sh -m -n -b build-wsF1`.

**Step 1. Stop the controller output on quit (DEC-203).**
1. In `AppModel.shutdown()`, call `input.setStreaming(false, isPS5: false)` before `sdl.stop()`.

**Step 2. The controller never controls the app UI (DEC-204).** The owner's words: "no menu
movement; literally all goes to PS5".
1. Check that no controller event moves focus or presses a control in the host list,
   the settings window, dialogs or the stream menu.
2. While the stream menu is open, send controller input to the PlayStation as usual. Do not
   send idle input in its place.
3. Remove the controller button combo that opens the stream menu. The stream menu opens only
   from the keyboard shortcut (Command+O / Control+O).
   - In Input, remove the combo detection and its call to `streamMenuRequested`. Keep
     `streamMenuRequested` for the key shortcut.
   - In `GeneralTab.swift`, remove the "Stream Menu" toggle and the 4 combo pickers. Keep the
     `SettingsStore` properties: Core is not yours, and the Qt import still copies the keys.
4. Add tests in `macos/Tests/Input/`: point 2, and the combo buttons go to the PlayStation
   and open no menu.

**Step 3. Drop the parity items of DEC-214.**
1. `windowType`: remove the window mode picker and the custom resolution fields from
   `VideoTab.swift`. The stream starts in a normal window. Remove the use of
   `settings.windowType` in Hosts (`Hosts.windowFlags`). Keep the `SettingsStore` property:
   Core is not yours, and the Qt import still copies the key.
2. OpenGL fallback: remove the renderer backend picker from `VideoTab.swift` and the
   `rendererBackend != .opengl` condition from `StreamTab.swift`.
3. Steam shortcut: remove the unused `hostsRemindDialog` and `Hosts.Remind` from
   `macos/Sources/Hosts/Dialogs.swift`.
4. Command-line options: nothing to remove. They were never ported.

**Step 4. Update the documents (DEC-206 and the accepted differences).**
1. In this README, make contract CON-201–CON-208 match the code:
   - the factory signatures `makeStreamSession(settings:input:)` and `makeInput(settings:sdl:)`;
   - the extra `ChiakiRenderParams` fields and the extra settings that TSK-201 added;
   - `Session.current`, the NSAlert quit dialog and the `setStreaming` calls that TSK-203 added;
   - the `CChiakiRender` module map in `macos/Bridge/`.
2. In `PARITY.md`:
   - 2.11: keyboard navigation only (DEC-204).
   - 3.7: no queue depth and no pending frame age (DEC-208).
   - 5.1 and 5.2: no LED colour, player index, motion reset or intensity byte (DEC-201).
   - 3.8: mute from the stream menu only, no mic button (DEC-202).
   - 6.5: plist export only (DEC-207).
   - 7.1–7.4: "Dropped (DEC-214)".
   - Add a line for the VideoToolbox copy (DEC-209).

## 3. Expected result

1. `scripts/build-macos.sh -b build-wsF1` prints `113 of 113 (100%) tests successful` and
   `N of N macOS tests passed`, with N = 60 plus your new tests.
2. `grep -rn "windowType\|rendererBackend\|hostsRemindDialog" macos/Sources --exclude-dir=Core`
   prints nothing.
3. `git diff --stat native-ui/integration -- lib gui test cmake macos/Sources/Core macos/Render`
   prints nothing.
4. The app starts with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f1`, and its log
   has no errors. Delete the test domain after the run.

Not your check: a real controller and stream. The owner checks them.
