# Task X: remove the old path

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/remove-old`, from `native-video/integration` after CHECKLIST passes and `apple-fork` (with remove-qt) is merged in |
| Worktree | `../chiaki-ng-wsX` |
| Owns (edit only these) | `macos/Render/**`, `lib/src/ffmpegdecoder.c`, `lib/include/chiaki/ffmpegdecoder.h`, `lib/src/pidecoder.c`, `lib/include/chiaki/pidecoder.h`, `lib/CMakeLists.txt`, `test/ffmpegdecoder.c`, `test/CMakeLists.txt`, `test/main.c`, root `CMakeLists.txt`, `cmake/FindFFMPEG.cmake`, `scripts/build-macos.sh`, `macos/CMakeLists.txt`, `macos/Bridge/**`, `macos/Sources/Session/VideoPath.swift`, `macos/Sources/Core/**`, `macos/Sources/SettingsUI/**`, `macos/Tests/**`, `docs/ARCHITECTURE.md` |
| Runs in parallel with | Nothing |

## 1. Why: the problem

After the owner accepts the Metal path, the old one is dead code with four large libraries.

## 2. What to do

1. Remove the switch (C5): `VideoPath.swift` uses `native` only. Commit.
2. Delete `macos/Render/` (libplacebo, Vulkan, the GLSL shaders), the placebo settings
   properties and screens (VD9: keys stay in `UserDefaults`). Commit.
3. Delete `ffmpegdecoder`, `pidecoder`, `test/ffmpegdecoder.c`, `FindFFMPEG.cmake`, the
   FFmpeg and libplacebo checks in root CMake, and `ffmpeg libplacebo little-cms2` from the
   brew list. Commit.
4. Update `docs/ARCHITECTURE.md`. Commit.

## 3. Expected result

- `grep -rn -i -E 'ffmpeg|placebo|vulkan|moltenvk|avcodec' CMakeLists.txt lib macos scripts cmake`
  prints nothing.
- Fresh build: `N of N (100%) tests successful`, N = 113 − 7 + D's tests.
- `otool -L ChiakiMac.app/Contents/MacOS/ChiakiMac` shows no libav*, libplacebo, vulkan or
  MoltenVK.
- `ctest -R render` passes (the Metal test only).

Not your check: the owner streams once more.
