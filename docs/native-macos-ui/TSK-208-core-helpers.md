# Task TSK-208: move the shared helpers into Core (refactor PR)

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
first, in particular decision DEC-205.

| | |
|---|---|
| Branch | `native-ui/core-helpers`, from `native-ui/integration` **after TSK-207 is merged** |
| Worktree | `../chiaki-ng-wsF2` |
| Owns (edit only these) | `macos/Sources/Core/**`, `macos/Tests/Core/**`, `macos/Sources/SettingsUI/**`, `macos/Tests/SettingsUI/**`, `macos/Sources/Input/**`, `macos/Tests/Input/**`, `macos/Sources/Session/**`, `macos/Tests/Session/**`, `docs/native-macos-ui/README.md` (contract section only) |
| Must not edit | `lib/`, `gui/`, `test/`, `macos/Render/**`, CMake files, `PLAN.md` |
| Runs in parallel with | TSK-209 |

This is a refactor. The app must act the same before and after it. It becomes its own PR.

## 1. Why: the problem

Wave 1 put three values in SettingsUI that other areas also need:
- The **key-name table**: Qt key-sequence text such as "Esc", "PgUp", "Ins", "Ctrl" (Command),
  "Meta" (Control). TSK-206 writes these names. TSK-204 reads them. Two copies can drift, and then a key
  map from Settings fails in the stream.
- The **log folder** `~/Library/Application Support/ChiakiMac/log`. TSK-206 shows it. TSK-203 writes the logs.
- The **decoder list**, computed through FFmpeg as `QmlSettings::availableDecoders` does.
  TSK-206 shows it. TSK-203 chooses the decoder.

## 2. What to do

One commit per step. Build with `scripts/build-macos.sh -m -n -b build-wsF2`.

1. Move the key-name table into `Sources/Core/KeyNames.swift`. TSK-206 and TSK-204 both use it. Delete
   the copies in SettingsUI and Input.
2. Add `SettingsStore.logDirectory` (computed, not stored). TSK-206 shows it. TSK-203 writes the log there.
3. Move the decoder list into Core as `availableDecoders`. TSK-206 shows it. TSK-203 uses it.
4. Add Core tests: each key name round-trips, the log folder path, and the decoder list holds
   `videotoolbox`.
5. Update contract CON-203 and CON-205 in the README for the three new Core names.

## 3. Expected result

1. `scripts/build-macos.sh -b build-wsF2` prints `113 of 113 (100%) tests successful` and
   `N of N macOS tests passed`, with N = the TSK-207 count plus your new tests.
2. Exactly one key-name table exists:
   `grep -rln "PgUp" macos/Sources` prints only `macos/Sources/Core/KeyNames.swift`.
3. `git diff --stat native-ui/integration -- lib gui test cmake macos/Render` prints nothing.
4. The app starts with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f2`. Settings →
   Keys, Settings → Video (decoder) and Settings → General (log folder) show the same values
   as before. Delete the test domain after the run.
