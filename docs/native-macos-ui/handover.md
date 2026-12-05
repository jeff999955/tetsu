# Handover: native SwiftUI macOS app (Step 4a)

Updated 2026-12-04, after wave 2. A new session starts here.
Read `AGENTS.md`, `PLAN.md` and [README.md](README.md) first.

## 1. Where the work is

| Item | State |
|---|---|
| Plan | [README.md](README.md). Contract CON-201–CON-208, owner decisions DEC-201–DEC-215, wave 2 tasks. |
| Wave 0 (TSK-201) and wave 1 (TSK-202, TSK-203, TSK-204, TSK-205, TSK-206) | Done. Merged into `native-ui/integration`. |
| Wave 2 (TSK-207, TSK-208, TSK-209, TSK-210) | Done. Merged into `native-ui/integration`. |
| TSK-211 (owner's first test findings, DEC-216, DEC-217) | Done. Merged. The owner retested it with the PS5. |
| PARITY.md | Every line passes. 4.3 (mic) is not tested: the owner does not use the mic. |
| PR | #9, `native-ui/integration` → `apple-fork`. Pushed at `7964be9e`. Open. The owner reviews and merges it. |
| `apple-fork` | Unchanged by this work until PR #9 is merged. |

The owner chose to carry TSK-208 in PR #9. There is no separate TSK-208 PR (this replaces DEC-205's "separate PR").

Local branches: `plan/native-macos-ui`, `native-ui/integration`, and one branch per task
(`native-ui/skeleton`, `renderer`, `session`, `input`, `hosts`, `settings-ui`,
`decision-fixes`, `core-helpers`, `xcode-spike`, `xcode-project`). All task branches are merged
into `native-ui/integration`. Delete them after PR #9 is merged.

Worktrees: only `../chiaki-ng-native-int` (`native-ui/integration`) is left for this plan.
Merge and integration builds happen there. The task worktrees are removed.
Older worktrees from the remote-play removal stay in `.claude/worktrees/`. They are clean.
Their branches were merged as squashed PRs (#5, #7), so git does not show them as merged.

## 2. Test results at the last commit (`7964be9e`)

Fresh full build `scripts/build-macos.sh -b build-native-int-f2`:
- `113 of 113 (100%) tests successful`
- `66 of 66 macOS tests passed` (60 after wave 1, TSK-207 +2, TSK-208 +4)
- `chiaki-render-test` passed. Run it with `ctest`; the script does not.

The app ran 12 s on a test settings domain in each task. It found the PS5. No errors.

TSK-210 check: `scripts/build-macos.sh -x -b <name>` makes `<name>-xcode/chiaki.xcodeproj`.
`xcodebuild -scheme ChiakiMac` builds the app with its 3 shaders. The 62 macOS tests passed
from the Xcode build (before TSK-208).

## 3. Next steps, in order

1. The owner reviews and merges PR #9.
2. The owner tests with the PS5 and works through [PARITY.md](PARITY.md). Also:
   - a real controller: no controller event moves through the app UI (DEC-204);
   - the Keys, Video and General tabs after TSK-208;
   - a SwiftUI preview in Xcode (TSK-210). The views have no `#Preview` blocks yet.
3. The owner decides about the modifier-key bug (§7). It becomes a task or a PARITY line.
4. Each "Missing" line in PARITY.md becomes a new task. Base: `apple-fork` after PR #9.
5. After the owner accepts PARITY.md: a later plan deletes `gui/` and Qt.

## 4. How the coordinating session works

Follow `docs/PROCESS.md`: Phase 4 (run a wave), §6 (the agent brief) and §7 (data rules).

## 5. Rules that protect the owner's data

- Never run `ChiakiMac` without `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<name>`.
  Delete the test domain after the run.
- Never read values from, or write to, `com.chiaki.Chiaki*`. These hold the pairing keys and
  the PSN account ID. Fixtures use invented values only.
- Do not start the Qt app from an agent. It writes to `com.chiaki.Chiaki*`.
- Never pair, wake, sign in to PSN or stream from an agent. The owner does these.

## 6. Owner decisions to remember

All are in README "Owner decisions". What wave 2 did with them:
- **DEC-203:** the controller output stops on quit (TSK-207).
- **DEC-204:** all controller input goes to the PS5, also while the stream menu is open. Only
  Command+O / Control+O opens the menu. The "Stream Menu" setting row is gone (TSK-207).
- **DEC-205:** `KeyNames`, `SettingsStore.logDirectory` and `SettingsStore.availableDecoders` are in Core (TSK-208).
- **DEC-210:** `scripts/build-macos.sh -x` makes an Xcode project. Ninja stays the default (TSK-209, TSK-210).
- **DEC-214:** the window mode, OpenGL and Steam items are gone (TSK-207).

Accepted differences from the Qt app: DEC-201 (no LED, player index, motion reset, intensity),
DEC-202 (no mic button), DEC-207 (plist export only), DEC-208 (two stats rows missing), DEC-209 (VideoToolbox copy).

Behaviour changes from TSK-208: an unknown decoder name (for example "cuda" from the Qt import)
falls back to VideoToolbox, as in the Qt app. Key code 52 can now be captured as "Enter".

## 7. Known leftovers

- **Modifier-key bug (from before TSK-208):** the Keys tab can map a button to Ctrl, Meta, Shift,
  Alt or CapsLock. Input reads only key presses, not modifier changes, so such a mapping never
  works in a stream. The owner decides: a new task or a PARITY line.
- The Swift decoder list does not check at run time that each decoder works. The Qt app does
  (`hwDecoderRuntimeAvailable`).
- A future Session log writer must use `SettingsStore.logDirectory`. Session writes no log files yet.
- The Xcode build prints about 170 compiler warnings, nearly all in `third-party/` and `lib/`.
- Empty test `.plist` files in `~/Library/Preferences` (`com.chiaki.ChiakiMac.test-*`,
  `.unit-tests*`). Agents cannot run `rm`. The owner deletes them.
- A crash report from TSK-202's throwaway test window in `~/Library/Logs/DiagnosticReports`
  (`win-*.ips`). The renderer did not cause it.
- PARITY.md 4.3 (the mic) still says "Owner decides if this line counts".
- Review pages (claude.ai artifacts) exist for the plan and the decisions. Their edits stay in
  the owner's browser until copied.
