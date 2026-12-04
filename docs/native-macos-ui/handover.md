# Handover: native SwiftUI macOS app (Step 4a)

Updated 2026-12-04, after wave 2. A new session starts here.
Read `AGENTS.md`, `PLAN.md` and [README.md](README.md) first.

## 1. Where the work is

| Item | State |
|---|---|
| Plan | [README.md](README.md). Contract C1–C8, owner decisions D1–D15, wave 2 tasks. |
| Wave 0 (W0) and wave 1 (R, S, I, H, U) | Done. Merged into `native-ui/integration`. |
| Wave 2 (F1, F2, F3, F4) | Done. Merged into `native-ui/integration`. |
| F5 (owner's first test findings, D16, D17) | Done. Merged. The owner retested it with the PS5. |
| PARITY.md | Every line passes. 4.3 (mic) is not tested: the owner does not use the mic. |
| PR | #9, `native-ui/integration` → `apple-fork`. Pushed at `7964be9e`. Open. The owner reviews and merges it. |
| `apple-fork` | Unchanged by this work until PR #9 is merged. |

The owner chose to carry F2 in PR #9. There is no separate F2 PR (this replaces D5's "separate PR").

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
- `66 of 66 macOS tests passed` (60 after wave 1, F1 +2, F2 +4)
- `chiaki-render-test` passed. Run it with `ctest`; the script does not.

The app ran 12 s on a test settings domain in each task. It found the PS5. No errors.

F4 check: `scripts/build-macos.sh -x -b <name>` makes `<name>-xcode/chiaki.xcodeproj`.
`xcodebuild -scheme ChiakiMac` builds the app with its 3 shaders. The 62 macOS tests passed
from the Xcode build (before F2).

## 3. Next steps, in order

1. The owner reviews and merges PR #9.
2. The owner tests with the PS5 and works through [PARITY.md](PARITY.md). Also:
   - a real controller: no controller event moves through the app UI (D4);
   - the Keys, Video and General tabs after F2;
   - a SwiftUI preview in Xcode (F4). The views have no `#Preview` blocks yet.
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
- **D3:** the controller output stops on quit (F1).
- **D4:** all controller input goes to the PS5, also while the stream menu is open. Only
  Command+O / Control+O opens the menu. The "Stream Menu" setting row is gone (F1).
- **D5:** `KeyNames`, `SettingsStore.logDirectory` and `SettingsStore.availableDecoders` are in Core (F2).
- **D10:** `scripts/build-macos.sh -x` makes an Xcode project. Ninja stays the default (F3, F4).
- **D14:** the window mode, OpenGL and Steam items are gone (F1).

Accepted differences from the Qt app: D1 (no LED, player index, motion reset, intensity),
D2 (no mic button), D7 (plist export only), D8 (two stats rows missing), D9 (VideoToolbox copy).

Behaviour changes from F2: an unknown decoder name (for example "cuda" from the Qt import)
falls back to VideoToolbox, as in the Qt app. Key code 52 can now be captured as "Enter".

## 7. Known leftovers

- **Modifier-key bug (from before F2):** the Keys tab can map a button to Ctrl, Meta, Shift,
  Alt or CapsLock. Input reads only key presses, not modifier changes, so such a mapping never
  works in a stream. The owner decides: a new task or a PARITY line.
- The Swift decoder list does not check at run time that each decoder works. The Qt app does
  (`hwDecoderRuntimeAvailable`).
- A future Session log writer must use `SettingsStore.logDirectory`. Session writes no log files yet.
- The Xcode build prints about 170 compiler warnings, nearly all in `third-party/` and `lib/`.
- Empty test `.plist` files in `~/Library/Preferences` (`com.chiaki.ChiakiMac.test-*`,
  `.unit-tests*`). Agents cannot run `rm`. The owner deletes them.
- A crash report from R's throwaway test window in `~/Library/Logs/DiagnosticReports`
  (`win-*.ips`). The renderer did not cause it.
- PARITY.md 4.3 (the mic) still says "Owner decides if this line counts".
- Review pages (claude.ai artifacts) exist for the plan and the decisions. Their edits stay in
  the owner's browser until copied.
