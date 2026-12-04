# Remove Qt: plan index

Written 2026-12-04. Owner decision: PLAN §4 "macOS frontend" and PLAN Step 4b.
PARITY.md of `docs/native-macos-ui/` passes. `ChiakiMac.app` replaces the Qt app.
This plan deletes `gui/` and every Qt part of the build.

Status: **draft**. The owner answers the open decisions (§7) before the work starts.

## 1. Rules of this plan

1. One task = one agent = one file. Read `AGENTS.md` and `docs/PROCESS.md` first.
2. One wave. Q1 and Q2 run in parallel. They share no file.
3. No task edits `lib/`, `test/` or `macos/`. Plan `docs/native-video/` works there at the
   same time.
4. The test counts do not change.

## 2. What stays and what goes

| Part | Status |
|---|---|
| `gui/` (Qt app, QML, the Qt libplacebo renderer) | **Deleted.** |
| Root CMake options `CHIAKI_ENABLE_GUI`, `CHIAKI_ENABLE_STEAM_SHORTCUT`, `CHIAKI_GUI_ENABLE_SDL_GAMECONTROLLER` | **Deleted.** |
| Submodule `third-party/cpp-steam-tools` | **Deleted.** Only the Qt app used it. |
| `qt@6` in the Homebrew list and in `CMAKE_PREFIX_PATH` | **Deleted.** |
| `scripts/build-macos.sh` | Builds `lib/`, `cli/`, `macos/` and the tests. `-m` goes (it is the default now). `-l` and `-x` stay. |
| `.github/workflows/*` | Open decision QD3. |
| `SettingsStore.importFromQt()` in `macos/` | Stays (open decision QD2). It reads plist files and needs no Qt. |
| Qt key names in `UserDefaults` (`settings.bitrate_local_ps5`) | Stay. A rename gives no gain. |
| Comments in `macos/` that name `gui/` files | Stay for now. They name the origin of the code. Plan `docs/native-video/` rewrites most of them. |
| `docs/BASELINE.md`, `docs/remove-remote-play/`, `docs/native-macos-ui/` | Stay. They are records. |

## 3. The tasks

| Wave | Task | File | Branch | Owns |
|---|---|---|---|---|
| 1 | **Q1: delete the Qt app and its build** | [Q1-delete-gui.md](Q1-delete-gui.md) | `remove-qt/delete-gui` | `gui/**`, root `CMakeLists.txt`, `third-party/CMakeLists.txt`, `third-party/cpp-steam-tools`, `.gitmodules`, `scripts/build-macos.sh`, `.github/workflows/**` |
| 1 | **Q2: documents** | [Q2-docs.md](Q2-docs.md) | `remove-qt/docs` | `README.md`, `AGENTS.md`, `docs/ARCHITECTURE.md`, `.github/copilot-instructions.md` |

## 4. Layout after the plan

```
lib/  cli/  test/  macos/  cmake/  scripts/  third-party/ (nanopb, jerasure, gf-complete)
```

## 5. Interface contract

- Q1 changes no public symbol in `lib/` or `macos/`.
- Root `CMakeLists.txt` keeps `CHIAKI_ENABLE_MACOS_APP`, `CHIAKI_ENABLE_CLI`,
  `CHIAKI_ENABLE_TESTS` and `CHIAKI_ENABLE_FFMPEG_DECODER` with their current defaults.
  Plan `docs/native-video/` removes the FFmpeg and libplacebo parts later (its task X).
- The libplacebo and SDL2 checks change from `CHIAKI_ENABLE_GUI OR CHIAKI_ENABLE_MACOS_APP`
  to `CHIAKI_ENABLE_MACOS_APP`. Nothing else changes in them.

## 6. Merge order and integration checks

1. Merge Q1 and Q2 in any order into `remove-qt/integration`.
2. Fresh build on a Mac **without Qt in the prefix path**: `scripts/build-macos.sh -b build-noqt`.
3. Expect `113 of 113 (100%) tests successful` and `66 of 66` macOS tests.
4. `ctest` in the build folder: `chiaki-render-test` passes.
5. `ChiakiMac.app` starts on a test settings domain and finds the PS5.
6. Merge order with the other plan: see `docs/native-video/README.md` §6. This plan goes
   first into `apple-fork`, because native-video task X edits the same root files.

## 7. Open decisions (the owner answers)

| # | Question | Recommendation |
|---|---|---|
| QD1 | PARITY 4.3 (microphone) was never tested. Delete `gui/` without that test? | Yes. Git history keeps the Qt mic code. |
| QD2 | Keep `importFromQt()` in `ChiakiMac.app`? | Keep. It has no Qt dependency. It helps if the settings are ever reset. |
| QD3 | The two upstream workflows in `.github/workflows/` build the Qt app. | Delete both. The fork is private and has no CI runner use. |
| QD4 | Delete the `cpp-steam-tools` submodule too? | Yes. Only the Qt Steam shortcut used it. |

## 8. Checks that only the owner can do

- Stream once with `ChiakiMac.app` from the new build.
- Remove Qt from the Mac (`brew uninstall qt@6`) if the owner wants. The build no longer needs it.
