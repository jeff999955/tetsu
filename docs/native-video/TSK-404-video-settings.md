# Task TSK-404: video settings screen

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/video-settings`, from `plan/qt-and-native-video` after TSK-401 |
| Worktree | `../chiaki-ng-wsU` |
| Owns (edit only these) | `macos/Sources/SettingsUI/**`, `macos/Tests/SettingsUI/**` |
| Must not edit | `macos/Sources/Core/**` (TSK-401 wrote the keys) |
| Runs in parallel with | TSK-402, TSK-403 |

## 1. Why: the problem

The owner needs to choose the pipeline and set the Metal settings that DEC-408 keeps.

## 2. What to do

1. Video tab: add the pipeline choice (CON-405). Show the placebo screens only for `placebo`. Commit.
2. Add one "Metal renderer" screen with the DEC-408 settings. Commit.

## 3. Expected result

- SettingsUI tests: each control writes its `SettingsStore` property. Report the count.
- The app starts on a test domain. Screenshots are not possible; describe the screen in the
  report.

Not your check: the look of the screen (the owner checks it).
