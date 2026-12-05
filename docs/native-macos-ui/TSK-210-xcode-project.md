# Task TSK-210: make an Xcode project with `-x`

One agent does this whole task. Read `AGENTS.md` (repo root), [README.md](README.md)
(decision DEC-210) and [TSK-209-REPORT.md](TSK-209-REPORT.md) first, in particular TSK-209-REPORT §5.

| | |
|---|---|
| Branch | `native-ui/xcode-project`, from `native-ui/integration` |
| Worktree | `../chiaki-ng-wsF4` |
| Owns (edit only these) | root `CMakeLists.txt` (the Swift generator guard only), `macos/CMakeLists.txt`, `scripts/build-macos.sh` |
| Must not edit | `lib/`, `gui/`, `test/`, any `.swift` or `.c` file, `macos/Render/**`, `docs/**` (the coordinator updates README CON-201), `PLAN.md` |
| Runs in parallel with | TSK-208 |

## 1. Why: the problem

The owner prefers to develop the app in Xcode (DEC-210). The TSK-209 spike showed that the CMake Xcode
generator builds and runs the app. The cost is about 30 lines in three files. TSK-209 did not own
the root `CMakeLists.txt`, so it committed no build change.

Two problems stop the Xcode build today:
- The root `CMakeLists.txt` stops with FATAL_ERROR if the generator is not Ninja.
- The shader copy writes to `macos/ChiakiMac.app`. Xcode builds the app in
  `macos/<Config>/ChiakiMac.app`. So the Xcode app has no shaders.

## 2. What to do

One commit per step. Use the diffs in TSK-209-REPORT §5 as the start point.

**Step 1. Allow the Xcode generator.**
1. In the root `CMakeLists.txt`, change the guard from `"^Ninja"` to `"^(Ninja|Xcode)"`.
2. Update the comment and the error text to name Xcode. Change nothing else in this file.

**Step 2. Put the shaders into the Xcode app.**
1. In `macos/CMakeLists.txt`, with the Xcode generator, add the shaders as sources with
   `MACOSX_PACKAGE_LOCATION "Resources/shaders"` (TSK-209-REPORT §5.2).
2. Keep the Ninja copy rules unchanged.

**Step 3. Add `-x` to `scripts/build-macos.sh`.**
1. `-x` configures with `-G Xcode -DCMAKE_XCODE_GENERATE_SCHEME=ON` into `<build dir>-xcode`.
2. `-x` builds lib/ and the macOS app only, without Qt.
3. `-x` skips the Ninja build. It does not run `xcodebuild` itself.
4. At the end, print how to open the project and how to build it with `xcodebuild`.
5. Add `-x` to the usage text at the top of the script and to `-h`.
6. Keep Ninja as the default. Without `-x`, the script acts as before.

## 3. Expected result

1. `scripts/build-macos.sh -b build-wsF4` prints `113 of 113 (100%) tests successful` and
   `62 of 62 macOS tests passed`.
2. `scripts/build-macos.sh -x -b build-wsF4` makes `build-wsF4-xcode/chiaki.xcodeproj`.
3. `xcodebuild -project build-wsF4-xcode/chiaki.xcodeproj -scheme ChiakiMac -configuration Release build`
   prints `** BUILD SUCCEEDED **`.
4. `ls build-wsF4-xcode/macos/Release/ChiakiMac.app/Contents/Resources/shaders` lists 3 `.glsl` files.
5. `chiaki-macos-tests` from the Xcode build prints `62 of 62 macOS tests passed`.
6. The Xcode app starts with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f4`, and its
   log has no errors. Delete the test domain after the run.
7. `git diff --name-only native-ui/integration` lists only the three owned files.

Not your check: SwiftUI previews in Xcode. The owner checks them.
