# Task V0: skeleton and contract

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/skeleton`, from `plan/qt-and-native-video` |
| Worktree | `../chiaki-ng-wsV0` |
| Owns (edit only these) | the V0 row of README §4 |
| Must not edit | `gui/`, root `CMakeLists.txt`, `scripts/`, `macos/Render/src/**`, `macos/Sources/SettingsUI/**`, `macos/Sources/Core/SettingsStore.swift`, `macos/Sources/Core/QtSettingsImport.swift`, `macos/Tests/Core/CoreTests.swift`, `macos/Sources/App/**` (remove-qt task Q3 owns them) |
| Runs in parallel with | Nothing in this plan. Plan `docs/remove-qt/` may run at the same time. |

## 1. Why: the problem

D, M and U run in parallel. They meet at the frame type, the decoder and renderer headers,
`VideoPath.swift` and `SettingsStore`. One task writes these first, with stubs, so each wave 1
task builds alone.

## 2. What to do

1. Write `videoframe.h` and `videoframe.c` (C1) and `vtdecoder.h` (C2). Link VideoToolbox,
   CoreMedia and CoreVideo in `lib/CMakeLists.txt`. Glob `lib/src/vt_*.c` there, so D adds
   files without a CMake edit. Commit.
2. Write `chiaki_render_common.h` and `chiaki_metal_render.h` (C3) with `ChiakiMtlRenderParams`
   from the owner's VD8 answer. Make `chiaki_render.h` include the common header. Commit.
3. Add the Metal settings and `videoPipeline` (C5, C6) in a `SettingsStore` extension in the
   new file `SettingsStore+Metal.swift`, with a `metalRenderParams()` function. Add the tests
   for the defaults in the new file `macos/Tests/Core/MetalSettingsTests.swift`, and register
   the suite in `macos/Tests/Runner/main.swift`. Commit.
4. Write the stubs: `lib/src/vtdecoder.c` (init returns `CHIAKI_ERR_UNKNOWN`), `test/vtdecoder.c`
   (an empty suite in `test/main.c`), `macos/RenderMetal/src/render_stub.c` (create returns
   NULL). Add `CChiakiMetalRender` to `macos/CMakeLists.txt` and the module map. Its
   `macos/RenderMetal/CMakeLists.txt` globs `src/*.c`, `src/*.m` and `shaders/*.metal`, and adds
   `chiaki-metal-render-test` from `tests/`. Commit.
5. In `VideoPath.swift`: choose the pipeline (C5), write the adapter (C4), and fall back to
   `placebo` with a log line if the Metal renderer or the VT decoder returns an error.
   Add Session tests for the choice and the fallback. Commit.

## 3. Expected result

- Fresh build `scripts/build-macos.sh -b build-wsV0`: `113 of 113 (100%) tests successful`.
  macOS tests: 70 (the base) plus your new tests, all pass. Report the number. (Result: 85.)
- `ctest -R render` passes (the old renderer test).
- With `CHIAKI_MAC_VIDEO_PIPELINE=native` and a test settings domain, the app starts. The log
  says that it falls back to `placebo`. No crash. Delete the test domain after.
- `nm` on `libchiaki.a` shows `chiaki_vt_decoder_init` and `chiaki_video_frame_release`.

Not your check: streaming.
