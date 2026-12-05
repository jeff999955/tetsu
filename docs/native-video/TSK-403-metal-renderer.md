# Task TSK-403: Metal renderer core

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/metal-renderer`, from `plan/qt-and-native-video` after TSK-401 |
| Worktree | `../chiaki-ng-wsM` |
| Owns (edit only these) | `macos/RenderMetal/src/**`, `macos/RenderMetal/shaders/**`, `macos/RenderMetal/tests/**` |
| Must not edit | `macos/RenderMetal/include/**` (contract), `macos/RenderMetal/CMakeLists.txt`, `macos/Render/` |
| Runs in parallel with | TSK-402, TSK-404 |

TSK-401's `CMakeLists.txt` globs `src/*.c`, `src/*.m` and `shaders/*.metal`, so TSK-403 adds files freely.

## 1. Why: the problem

libplacebo needs Vulkan, and Vulkan needs MoltenVK. Metal draws the frame directly, and
`CVMetalTextureCache` maps the decoder's buffer with no copy (DEC-209).

## 2. What to do

1. Map `CVPixelBuffer` planes to Metal textures with `CVMetalTextureCache`. Convert YUV to
   RGB in a shader: BT.709 and BT.2020 matrices, limited and full range, 8 and 10 bit. Commit.
2. Draw to the `CAMetalLayer`. Do the render modes (normal, zoom, stretch) and `zoom_factor`.
   Own render thread and lock (CON-403). `vsync_enabled` sets `displaySyncEnabled`. Commit.
3. HDR (DEC-406): for PQ frames use `rgba16Float`, the `itur_2100_PQ` colour space,
   `wantsExtendedDynamicRangeContent` and `CAEDRMetadata.hdr10` from `ChiakiVideoColor`. Commit.
4. Scaling (DEC-407): MetalFX spatial upscaler; MPS Lanczos as the second choice and for
   downscaling; bilinear. Commit.
5. Stats (`ChiakiRenderStats`). Commit.

## 3. Expected result

- `chiaki-metal-render-test` (CTest) renders offscreen: SDR NV12 and HDR P010 test frames,
  each mode, each scaler. It checks known pixel values (colour bars) within a tolerance.
- `ctest -R render` passes both render tests.
- `otool -L ChiakiMac` shows Metal, MetalFX, MetalPerformanceShaders, CoreVideo.
- The app starts with `CHIAKI_MAC_VIDEO_PIPELINE=ffmpeg-metal` on a test domain. No error.

Not your check: the picture of a real stream.
