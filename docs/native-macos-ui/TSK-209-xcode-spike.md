# Task TSK-209: Xcode project spike

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
first, in particular decision DEC-210.

| | |
|---|---|
| Branch | `native-ui/xcode-spike`, from `native-ui/integration` |
| Worktree | `../chiaki-ng-wsF3` |
| Owns (edit only these) | `scripts/build-macos.sh`, `macos/CMakeLists.txt`, `macos/Render/CMakeLists.txt`, new files under `macos/Xcode/`, and a new `docs/native-macos-ui/TSK-209-REPORT.md` |
| Must not edit | `lib/`, `gui/`, `test/`, root `CMakeLists.txt` (except to report), any `.swift` or `.c` file, `PLAN.md` |
| Runs in parallel with | TSK-207 and TSK-208 |

## 1. Why: the problem

The owner prefers to develop the app in Xcode, the usual way for Apple apps. The owner also
said: postpone it if it is too much work. So this task measures the cost first. It changes the
default build only if the cost is low.

The hard part: the app links `chiaki-lib`, FFmpeg, libplacebo, SDL2 and speexdsp. CMake builds
or finds all of them today.

## 2. What to do

1. **Try the CMake Xcode generator.** Configure with `cmake -G Xcode` (`-DCHIAKI_ENABLE_GUI=OFF`)
   into `build-wsF3-xcode`. Record:
   - Does `xcodebuild -scheme ChiakiMac` build the app?
   - Does the app run from the Xcode build with
     `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f3`?
   - Does `chiaki-macos-tests` pass from the Xcode build?
   - Do SwiftUI previews work in Xcode? A person must check this. Mark it "not run: needs the owner".
2. **Look at two other ways, on paper only.** Do not install anything.
   - XcodeGen or Tuist: a committed `project.yml`, with libraries from a CMake prebuild.
   - A hand-made `.xcodeproj`, with libraries from a CMake prebuild.
   For each one, list the setup work, the merge-conflict risk and what breaks the agent workflow.
3. **If step 1 works:** add a flag `-x` to `scripts/build-macos.sh` that makes the Xcode project
   in `build-<name>-xcode` and prints how to open it. Keep Ninja as the default build.
4. **If step 1 needs more than small CMake changes:** stop. Commit no build change. Write the report.
5. Write `docs/native-macos-ui/TSK-209-REPORT.md`: what worked, the cost of each way, and a
   recommendation (do it now, or postpone it).

## 3. Expected result

1. `scripts/build-macos.sh -b build-wsF3` still prints `113 of 113 (100%) tests successful`
   and the same macOS test count as before your change.
2. If you added `-x`: `scripts/build-macos.sh -x -b build-wsF3` makes
   `build-wsF3-xcode/chiaki.xcodeproj` (or a similar name), and `xcodebuild` builds `ChiakiMac` from it.
3. `TSK-209-REPORT.md` exists and ends with a one-line recommendation.
4. Do not install Homebrew packages or Ruby gems. If a way needs one, write it in the report only.
