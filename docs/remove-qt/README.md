# Remove Qt: plan index

Written 2026-12-04. Owner decision: PLAN §4 "macOS frontend" and PLAN Step 4b.
PARITY.md of `docs/native-macos-ui/` passes. `ChiakiMac.app` replaces the Qt app.
This plan deletes `gui/` and every Qt part of the build.

Status: **done** on `plan/qt-and-native-video` (2026-12-04). The owner's decisions are in §7.


## Branches (owner decision, 2026-12-04)

- Both plans (`docs/remove-qt/`, `docs/native-video/`) use **one** base branch:
  `plan/qt-and-native-video`. There is no separate integration branch.
- Each task agent makes its own worktree and branch from it:
  ```sh
  git worktree add ../chiaki-ng-ws<ID> -b <task branch> plan/qt-and-native-video
  cd ../chiaki-ng-ws<ID> && git submodule update --init --recursive
  ```
- The coordinator merges each task branch into `plan/qt-and-native-video`. One PR goes from it
  to `apple-fork` at the end, so the owner reviews the whole work together.

## 1. Rules of this plan

1. One task = one agent = one file. Read `AGENTS.md` and `docs/PROCESS.md` first.
2. One wave. TSK-301, TSK-302 and TSK-303 run in parallel. They share no file.
3. No task edits `lib/` or `test/`. Only TSK-303 edits `macos/`, and only the four files of its
   Owns row. Plan `docs/native-video/` works in `macos/` at the same time.
4. The test counts do not change.

## 2. What stays and what goes

| Part | Status |
|---|---|
| `gui/` (Qt app, QML, the Qt libplacebo renderer) | **Deleted.** |
| Root CMake options `CHIAKI_ENABLE_GUI`, `CHIAKI_ENABLE_STEAM_SHORTCUT`, `CHIAKI_GUI_ENABLE_SDL_GAMECONTROLLER` | **Deleted.** |
| Submodule `third-party/cpp-steam-tools` | **Deleted.** Only the Qt app used it. |
| `qt@6` in the Homebrew list and in `CMAKE_PREFIX_PATH` | **Deleted.** |
| `scripts/build-macos.sh` | Builds `lib/`, `cli/`, `macos/` and the tests. `-m` goes (it is the default now). `-l` and `-x` stay. |
| `.github/workflows/*` | Open decision DEC-303. |
| `SettingsStore.importFromQt()` in `macos/` | Stays, **renamed** (DEC-302, task TSK-303): `importLegacySettings()`. It reads plist files and needs no Qt. |
| Qt key names in `UserDefaults` (`settings.bitrate_local_ps5`) | Stay. A rename gives no gain. |
| Comments in `macos/` that name `gui/` files | Stay for now. They name the origin of the code. Plan `docs/native-video/` rewrites most of them. |
| `docs/BASELINE.md`, `docs/remove-remote-play/`, `docs/native-macos-ui/` | Stay. They are records. |

## 3. The tasks

| Wave | Task | File | Branch | Owns |
|---|---|---|---|---|
| 1 | **TSK-301: delete the Qt app and its build** | [TSK-301-delete-gui.md](TSK-301-delete-gui.md) | `remove-qt/delete-gui` | `gui/**`, root `CMakeLists.txt`, `third-party/CMakeLists.txt`, `third-party/cpp-steam-tools`, `.gitmodules`, `scripts/build-macos.sh`, `.github/workflows/**` |
| 1 | **TSK-302: documents** | [TSK-302-docs.md](TSK-302-docs.md) | `remove-qt/docs` | `README.md`, `AGENTS.md`, `docs/ARCHITECTURE.md`, `.github/copilot-instructions.md` |
| 1 | **TSK-303: rename the settings import** | [TSK-303-rename-import.md](TSK-303-rename-import.md) | `remove-qt/rename-import` | `macos/Sources/Core/QtSettingsImport.swift` (renamed), `macos/Sources/Core/SettingsStore.swift`, `macos/Sources/App/AppModel.swift`, `macos/Tests/Core/CoreTests.swift` |

## 4. Layout after the plan

```
lib/  cli/  test/  macos/  cmake/  scripts/  third-party/ (nanopb, jerasure, gf-complete)
```

## 5. Interface contract

- TSK-301 and TSK-302 change no public symbol in `lib/` or `macos/`.
- TSK-303 renames these symbols and nothing else:
  - `importFromQt(from:)` → `importLegacySettings(from:)`;
  - `importedFromQt` → `importedLegacySettings`;
  - `QtSettingsSource` → `LegacySettingsSource`, `QtValue` → `LegacyValue`;
  - file `QtSettingsImport.swift` → `LegacySettingsImport.swift`.
- TSK-303 keeps the stored key `imported_from_qt` and the source domains `com.chiaki.Chiaki` and
  `com.chiaki.pl_render_params`. A new key would run the import again and overwrite the
  owner's current settings.
- Root `CMakeLists.txt` keeps `CHIAKI_ENABLE_MACOS_APP`, `CHIAKI_ENABLE_CLI`,
  `CHIAKI_ENABLE_TESTS` and `CHIAKI_ENABLE_FFMPEG_DECODER` with their current defaults.
  Plan `docs/native-video/` removes the FFmpeg and libplacebo parts later (its task TSK-408).
- The libplacebo and SDL2 checks change from `CHIAKI_ENABLE_GUI OR CHIAKI_ENABLE_MACOS_APP`
  to `CHIAKI_ENABLE_MACOS_APP`. Nothing else changes in them.

## 6. Merge order and integration checks

1. Merge TSK-301, TSK-302 and TSK-303 in any order into `plan/qt-and-native-video`.
2. Fresh build on a Mac **without Qt in the prefix path**: `scripts/build-macos.sh -b build-noqt`.
3. Expect `113 of 113 (100%) tests successful` and `70 of 70` macOS tests.
4. `ctest` in the build folder: `chiaki-render-test` passes.
5. `ChiakiMac.app` starts on a test settings domain and finds the PS5.
6. Native-video task TSK-408 starts only after TSK-301 is merged, because TSK-408 edits the same root files.

## 7. Owner decisions (2026-12-04)

These are settled. Do not reopen them.

| # | Question | Owner's choice |
|---|---|---|
| DEC-301 | Delete `gui/` although PARITY 4.3 (mic) was never tested? | Yes. Git history keeps the Qt mic code. |
| DEC-302 | Keep `importFromQt()`? | Keep it, but rename it (task TSK-303). |
| DEC-303 | The two upstream workflows | Delete both. |
| DEC-304 | The `cpp-steam-tools` submodule | Delete it. |

## 8. Checks that only the owner can do

Result 2026-12-04: the owner streamed with `build-plan-q` (TSK-301, TSK-302 and TSK-303 merged). Host list,
stream, video, sound and controller work. Unit tests 113 of 113, macOS tests 70 of 70.

- Stream once with `ChiakiMac.app` from the new build.
- Remove Qt from the Mac (`brew uninstall qt@6`) if the owner wants. The build no longer needs it.

## IDs

The items of this plan have `XXX-NNN` IDs (`docs/PROCESS.md` §2a). Commits before 2026-12-05
use the old IDs.

| ID | Old ID | Meaning |
|---|---|---|
| TSK-301 | Q1 | delete the Qt app and its build |
| TSK-302 | Q2 | documents |
| TSK-303 | Q3 | rename the settings import |
| DEC-301 | QD1 | Delete `gui/` although PARITY 4.3 (mic) was never tested? |
| DEC-302 | QD2 | Keep `importFromQt()`? |
| DEC-303 | QD3 | The two upstream workflows |
| DEC-304 | QD4 | The `cpp-steam-tools` submodule |
