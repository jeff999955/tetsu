# Task F2: move the shared helpers into Core (refactor PR)

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
first, in particular decision D5.

| | |
|---|---|
| Branch | `native-ui/core-helpers`, from `native-ui/integration` **after F1 is merged** |
| Worktree | `../chiaki-ng-wsF2` |
| Owns (edit only these) | `macos/Sources/Core/**`, `macos/Tests/Core/**`, `macos/Sources/SettingsUI/**`, `macos/Tests/SettingsUI/**`, `macos/Sources/Input/**`, `macos/Tests/Input/**`, `macos/Sources/Session/**`, `macos/Tests/Session/**`, `docs/native-macos-ui/README.md` (contract section only) |
| Must not edit | `lib/`, `gui/`, `test/`, `macos/Render/**`, CMake files, `PLAN.md` |
| Runs in parallel with | F3 |

This is a refactor. The app must act the same before and after it. It becomes its own PR.

## 1. Why: the problem

Wave 1 put three values in SettingsUI that other areas also need:
- The **key-name table**: Qt key-sequence text such as "Esc", "PgUp", "Ins", "Ctrl" (Command),
  "Meta" (Control). U writes these names. I reads them. Two copies can drift, and then a key
  map from Settings fails in the stream.
- The **log folder** `~/Library/Application Support/ChiakiMac/log`. U shows it. S writes the logs.
- The **decoder list**, computed through FFmpeg as `QmlSettings::availableDecoders` does.
  U shows it. S chooses the decoder.

## 2. What to do

One commit per step. Build with `scripts/build-macos.sh -m -n -b build-wsF2`.

1. Move the key-name table into `Sources/Core/KeyNames.swift`. U and I both use it. Delete
   the copies in SettingsUI and Input.
2. Add `SettingsStore.logDirectory` (computed, not stored). U shows it. S writes the log there.
3. Move the decoder list into Core as `availableDecoders`. U shows it. S uses it.
4. Add Core tests: each key name round-trips, the log folder path, and the decoder list holds
   `videotoolbox`.
5. Update contract C3 and C5 in the README for the three new Core names.

## 3. Expected result

1. `scripts/build-macos.sh -b build-wsF2` prints `113 of 113 (100%) tests successful` and
   `N of N macOS tests passed`, with N = the F1 count plus your new tests.
2. Exactly one key-name table exists:
   `grep -rln "PgUp" macos/Sources` prints only `macos/Sources/Core/KeyNames.swift`.
3. `git diff --stat native-ui/integration -- lib gui test cmake macos/Render` prints nothing.
4. The app starts with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f2`. Settings →
   Keys, Settings → Video (decoder) and Settings → General (log folder) show the same values
   as before. Delete the test domain after the run.
