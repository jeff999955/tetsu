# Task TSK-303: rename the settings import

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `remove-qt/rename-import`, from `plan/qt-and-native-video` |
| Worktree | `../chiaki-ng-wsQ3` |
| Owns (edit only these) | `macos/Sources/Core/QtSettingsImport.swift` (renamed to `LegacySettingsImport.swift`), `macos/Sources/Core/SettingsStore.swift`, `macos/Sources/App/AppModel.swift`, `macos/Tests/Core/CoreTests.swift` |
| Must not edit | every other file, also the fixtures and `macos/Sources/Core/SettingsStore+*.swift` |
| Runs in parallel with | TSK-301, TSK-302, and the tasks of `docs/native-video/` |

## 1. Why: the problem

After TSK-301 there is no Qt app. The names `importFromQt` and `QtValue` describe an app that is
gone. The owner keeps the import (DEC-302) but wants it renamed.

## 2. What to do

1. `git mv` the file to `LegacySettingsImport.swift`. Rename the symbols as README §5 lists.
   Update the callers in `SettingsStore.swift` and `AppModel.swift`. Commit.
2. Rename the tests and their messages in `CoreTests.swift`. Commit.
3. Change doc comments that say "the Qt app" to "the old app (`com.chiaki.Chiaki`)". Commit.

Keep the stored key `imported_from_qt` and the two source domain names. Do not change them.

## 3. Expected result

- `grep -rn -E 'importFromQt|importedFromQt|QtValue|QtSettingsSource' macos` prints nothing.
- `grep -rn 'imported_from_qt' macos/Sources` still finds the key.
- Fresh build `scripts/build-macos.sh -m -b build-wsQ3`: `113 of 113 (100%) tests successful` and
  `70 of 70` macOS tests (the same count: renamed, not new).
- The app starts on a test settings domain. No error. Delete the domain after.

Not your check: the import on the owner's real domain.
