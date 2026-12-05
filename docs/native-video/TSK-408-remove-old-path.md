# Task TSK-408: remove the old path

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/remove-old`, from `plan/qt-and-native-video` after TSK-406 and TSK-407 are merged and CHECKLIST passes |
| Worktree | `../chiaki-ng-wsX` |
| Owns (edit only these) | `macos/Render/**`, `lib/src/ffmpegdecoder.c`, `lib/include/chiaki/ffmpegdecoder.h`, `lib/src/pidecoder.c`, `lib/include/chiaki/pidecoder.h`, `lib/CMakeLists.txt`, `test/ffmpegdecoder.c`, `test/CMakeLists.txt`, `test/main.c`, root `CMakeLists.txt`, `cmake/FindFFMPEG.cmake`, `scripts/build-macos.sh`, `macos/CMakeLists.txt`, `macos/Bridge/**`, `macos/Sources/Session/VideoPath.swift`, `macos/Sources/Session/StreamSession.swift`, `macos/Sources/Session/MetalStreamView.swift`, `macos/Sources/Session/StreamRootView.swift`, `macos/Sources/Session/StreamOverlays.swift`, `macos/Sources/App/AppModel.swift`, `macos/Sources/Core/**`, `macos/Sources/SettingsUI/**`, `macos/Tests/**`, `docs/ARCHITECTURE.md` |
| Runs in parallel with | Nothing |

## 1. Why: the problem

After the owner accepts the Metal path, the old one is dead code with four large libraries.

## 2. What to do

1. Remove the switch (CON-405): `VideoPath.swift` uses `native` only. Commit.
2. Delete `macos/Render/` (libplacebo, Vulkan, the GLSL shaders), the placebo settings
   properties and screens (`PlaceboSettingsView.swift`, `PlaceboColorMappingView.swift`, the
   "Placebo" button in `StreamOverlays.swift`, `initializePlaceboDefaultsIfNeeded` in
   `AppModel.swift`). DEC-409: keys stay in `UserDefaults`. Also remove the Hardware Decoder row and
   the `useZeroCopy` property (task TSK-406 kept them for TSK-408). Keep `macos/RenderMetal/include/chiaki_render_common.h`
   if the Metal renderer uses it. Commit.
3. Delete `ffmpegdecoder`, `pidecoder`, `test/ffmpegdecoder.c`, `FindFFMPEG.cmake`, the
   FFmpeg and libplacebo checks in root CMake, and `ffmpeg libplacebo little-cms2` from the
   brew list. Commit.
4. Update `docs/ARCHITECTURE.md`. Commit.

## 3. Expected result

- `grep -rn -i -E 'ffmpeg|placebo|vulkan|moltenvk|avcodec' CMakeLists.txt lib macos scripts cmake`
  prints nothing.
- Fresh build: `N of N (100%) tests successful`, N = 124 minus the tests of `test/ffmpegdecoder.c` (about 7) plus TSK-407's tests. State the exact numbers.
- macOS tests: `N of N macOS tests passed`, N = 104 minus the placebo tests you delete. List the deleted tests.
- `otool -L ChiakiMac.app/Contents/MacOS/ChiakiMac` shows no libav*, libplacebo, vulkan or
  MoltenVK.
- `ctest -R render` passes (the Metal test only).

Not your check: the owner streams once more.
