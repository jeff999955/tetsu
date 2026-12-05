# Task TSK-302: documents

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `remove-qt/docs`, from `plan/qt-and-native-video` |
| Worktree | `../chiaki-ng-wsQ2` |
| Owns (edit only these) | `README.md`, `AGENTS.md`, `docs/ARCHITECTURE.md`, `.github/copilot-instructions.md` |
| Must not edit | everything else, also `PLAN.md` and the record folders under `docs/` |
| Runs in parallel with | TSK-301 |

## 1. Why: the problem

The documents describe `gui/` as a live part. After TSK-301 they are wrong.

## 2. What to do

1. `AGENTS.md`: remove the GUI rows from §4 (the `chiaki.app` run line, "QML warnings").
   Make `ChiakiMac.app` the app to run, always with a test settings domain. Fix §5 ("`gui/` is
   the Qt 6 app"). Commit.
2. `docs/ARCHITECTURE.md`: remove the `gui/` sections. Describe `macos/` as the only app.
   Keep one line: "The Qt app was deleted on <date>; see git history." Commit.
3. `README.md` and `.github/copilot-instructions.md`: remove Qt build and run instructions.
   Commit.
4. Write in ASD-STE100 (AGENTS §6).

## 3. Expected result

- `grep -n -i -E '\bqt\b|qml|gui/' AGENTS.md README.md docs/ARCHITECTURE.md .github/copilot-instructions.md`
  prints only the history lines that you name in your report.
- No other file changed: `git diff --name-only plan/qt-and-native-video...HEAD`.
