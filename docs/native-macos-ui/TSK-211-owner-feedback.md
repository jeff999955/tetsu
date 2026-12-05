# Task TSK-211: fix the owner's first test findings

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
first, in particular decisions DEC-204, DEC-216 and DEC-217.

| | |
|---|---|
| Branch | `native-ui/owner-feedback`, from `native-ui/integration` |
| Worktree | `../chiaki-ng-wsF5` |
| Owns (edit only these) | `macos/Sources/Session/**`, `macos/Tests/Session/**`, `macos/Sources/Hosts/**`, `macos/Tests/Hosts/**` |
| Must not edit | `lib/`, `gui/`, `test/`, `macos/Sources/Core/**`, `macos/Sources/App/**`, `macos/Render/**`, CMake files, `docs/**`, `PLAN.md` |
| Runs in parallel with | Nothing. |

## 1. Why: the problem

The owner tested ChiakiMac with the PS5 and found four problems.

1. **Manual host address loses its last character.** The owner typed `192.168.50.63` in
   "Add Manual Console". The host list shows `192.168.50.6`. The stream screen says
   "Connecting to 192.168.50.6". The address stays wrong after pairing.
2. **The stream menu does not fit the window.** In a window about 900 pt wide, the menu bar
   is wider than the window. The preset picker is cut off at the right ("Custo…"). The close
   button shows as a small "…" box. A grey area covers most of the window.
3. **The cursor is hidden while the stream menu is open.** The stream view hides the cursor
   (setting `hideCursor`). The owner cannot click any control in the menu.
4. **The menu's × button disconnects.** The owner expects × to close the menu.

## 2. Likely causes (check them, do not trust them)

1. `Hosts/ManualHostView.swift`: the "Add" button's action uses `trimmed`, a value that
   `body` computed at its last run. The button has `.keyboardShortcut(.defaultAction)`.
   When the owner types the last digit and presses Return at once, SwiftUI can run the
   action before `body` runs again, so the action gets the old text. Marked text from an
   input method (the owner's macOS uses Chinese) can also stay uncommitted at that moment.
2. `Session/StreamOverlays.swift` `StreamMenuView`: one `HStack` with two segmented pickers
   that have `.fixedSize()`. The app window can be 640 pt wide (`RootView` minWidth).
3. `Session/MetalStreamView.swift` `resetCursorRects()`: it uses only `hideCursor`. It does
   not know that the menu is open.
4. `Session/StreamOverlays.swift`: the × button calls `disconnect`. The Qt app does the
   same (`StreamView.qml` closeButton calls `Chiaki.window.close()`). The owner decided to
   change it (DEC-216).

## 3. What to do

One commit per step. Build with `scripts/build-macos.sh -m -n -b build-wsF5`.

**Step 1. Keep the whole manual host address.**
1. Reproduce the cause first, if you can. Write down what you found.
2. In the "Add" action, read the current `@State` text, not a value from the last `body` run.
3. Make sure that Return also commits text that an input method has not committed yet.
   If SwiftUI cannot do this, send the action to the next run-loop turn.
4. Add a test in `macos/Tests/Hosts/`: the added manual host keeps the full address,
   for example `192.168.50.63`.

**Step 2. Make the stream menu fit the window (down to 640 pt wide).**
1. No control may be cut off or leave the window. Use `ViewThatFits`, two rows, or menu-style
   pickers when the window is narrow.
2. The menu covers only its own bar at the bottom. It does not grey out the video above it.
3. Keep every control of the menu.

**Step 3. Show the cursor while the stream menu is open (DEC-217).**
1. While `session.menuOpen` is true, show the normal cursor, also if `hideCursor` is on.
2. When the menu closes, hide the cursor again if `hideCursor` is on.
3. Mouse clicks on the menu work the same as before.

**Step 4. The × button closes the menu (DEC-216).**
1. × sets `session.menuOpen = false`. Its help text is "Close Menu".
2. Add a "Disconnect" button to the menu, next to "Sleep". It calls `requestDisconnect`, so
   the stop dialog works as before.
3. Escape still closes the menu. Command+O / Control+O still opens and closes it.

## 4. Expected result

1. `scripts/build-macos.sh -b build-wsF5` prints `113 of 113 (100%) tests successful` and
   `N of N macOS tests passed`, with N = 66 plus your new tests.
2. `git diff --name-only native-ui/integration...HEAD` lists only files in the "Owns" row.
3. The app starts with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f5`, and its log
   has no errors. Delete the test domain after the run.
4. State the cause you found for TSK-211 step 1, and how you checked it.

Not your check: the stream menu, the cursor and the × button in a real stream, and typing an
address with an input method. The owner checks them.
