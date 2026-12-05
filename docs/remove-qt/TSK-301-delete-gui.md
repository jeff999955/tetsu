# Task TSK-301: delete the Qt app and its build

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `remove-qt/delete-gui`, from `plan/qt-and-native-video` |
| Worktree | `../chiaki-ng-wsQ1` |
| Owns (edit only these) | `gui/**`, root `CMakeLists.txt`, `third-party/CMakeLists.txt`, `third-party/cpp-steam-tools`, `.gitmodules`, `scripts/build-macos.sh`, `.github/workflows/**` |
| Must not edit | `lib/`, `test/`, `cli/`, `macos/`, `docs/`, `PLAN.md`, `AGENTS.md`, `README.md` |
| Runs in parallel with | TSK-302, and the tasks of `docs/native-video/` |

## 1. Why: the problem

`ChiakiMac.app` passes the parity check. The Qt app is dead code. It makes each build slower,
and it needs Qt from Homebrew. It also keeps FFmpeg and libplacebo in the build twice.

## 2. What to do

1. Delete `gui/`. Remove `add_subdirectory(gui)` and the options `CHIAKI_ENABLE_GUI`,
   `CHIAKI_GUI_ENABLE_SDL_GAMECONTROLLER` and `CHIAKI_ENABLE_STEAM_SHORTCUT` from root
   `CMakeLists.txt`. Change each `CHIAKI_ENABLE_GUI OR CHIAKI_ENABLE_MACOS_APP` to
   `CHIAKI_ENABLE_MACOS_APP`. Commit.
2. Remove the submodule `third-party/cpp-steam-tools` (`git rm`), its `.gitmodules` entry and
   its line in `third-party/CMakeLists.txt` (DEC-304). Commit.
3. In `scripts/build-macos.sh`: remove the Qt build, `qt@6` from the brew list and the prefix
   path, the Steam option and the `--opengl` hint. Make "lib + cli + macos/" the default.
   Remove `-m`. Keep `-l`, `-n`, `-x`, `-b`. Update `-h`. Commit.
4. Delete `.github/workflows/build-macos-arm.yml` and `build-pr.yaml` (DEC-303). Commit.

## 3. Expected result

- `ls gui` fails. `git submodule status` lists no `cpp-steam-tools`.
- `grep -rn -i -E 'qt|steam|CHIAKI_ENABLE_GUI' CMakeLists.txt third-party/CMakeLists.txt scripts/build-macos.sh`
  prints nothing.
- Fresh build `scripts/build-macos.sh -b build-wsQ1` with `qt@6` **not** in the prefix path
  prints `113 of 113 (100%) tests successful` and `70 of 70` macOS tests.
- `ctest --test-dir build-wsQ1 -R render` passes.
- `scripts/build-macos.sh -x -b build-wsQ1x -n` makes `build-wsQ1x-xcode/chiaki.xcodeproj`.
- `ChiakiMac.app` runs 10 s with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-q1`. The
  log has no error. Delete the test domain after.

Not your check: streaming with the PS5.
