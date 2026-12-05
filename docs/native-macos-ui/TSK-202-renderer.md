# Task TSK-202: the libplacebo renderer as a Qt-free C module

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
(the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `native-ui/renderer`, from `apple-fork` after TSK-201 is merged |
| Worktree | `../chiaki-ng-wsR` |
| Owns (edit only these) | `macos/Render/**` (includes TSK-201's header and stub) |
| Must not edit | everything else; in particular `gui/`, `lib/`, `macos/CMakeLists.txt`, `macos/Sources/**` |
| Runs in parallel with | TSK-203, TSK-204, TSK-205, TSK-206 |

## 1. Why: the problem

The owner keeps libplacebo for video on macOS (PLAN §4 "Video"). Today the renderer
lives in `gui/src/qmlmainwindow.cpp` (7,764 lines). It is tied to Qt: `QQuickWindow`,
Qt's Vulkan instance, QML overlay sync and `QSettings`.

The SwiftUI app needs the same picture, the same frame pacing and the same settings,
without Qt. The Qt app must keep working until parity. So this task **copies** the
renderer into `macos/Render/` and removes the Qt parts from the copy. It does not move it.

## 2. What to do

One commit per step. Build after each step with `scripts/build-macos.sh -m -n -b build-wsR`.

**Step 1. Copy the shaders.** Copy `gui/res/shaders/FSR.glsl`, `FSRCNNX_x2_8-0-4-1.glsl` and
`FSRCNNX_x2_16-0-4-1.glsl` to `macos/Render/shaders/`. Do not change them.

**Step 2. Make the Vulkan set-up without Qt** (`src/vulkan.c`).
1. Create the Vulkan instance with `pl_vk_inst_create`. Use the extensions that the Qt app logs: `VK_KHR_surface`, `VK_EXT_metal_surface`, `VK_KHR_portability_enumeration`, `VK_EXT_swapchain_colorspace`, `VK_KHR_get_surface_capabilities2`, `VK_EXT_surface_maintenance1`.
2. Create the surface from the `CAMetalLayer` with `vkCreateMetalSurfaceEXT`.
3. Create the device with `pl_vulkan_create`. Use the device extensions from `QmlMainWindow::init` (`qmlmainwindow.cpp:4830`).
4. Create the swapchain with `pl_vulkan_create_swapchain`, as `createSwapchain` does (`:5889`).

**Step 3. Port frame intake** (`src/frames.c`). Copy `map_frame`, `unmap_frame`, `discard_frame`
(`:2202-2272`) and the frame part of `presentFrame` (`:3001`). Keep the zero-copy path for
VideoToolbox frames (`useZeroCopy`, `directFrameMapping`).

**Step 4. Port the pacing and the render loop** (`src/render.c`).
1. Copy the `pl_queue` logic: `resetPlaceboQueue` (`:3441`), the queue depth and pending-frame tracking, and the frame mixer choice (`frame_mixer_config`, `:2931-2981`).
2. Copy the refresh-paced buffering and the deferred present (`shouldUseRefreshPacedBuffering`, `:1133`, and the deferred present code).
3. Copy `render` (`:6407`), `beginFrame` and `endFrame` (`:6219-6316`) without the Qt Quick parts.
4. Run the loop on one render thread. Wake it with a condition variable when a frame arrives. Drive the timing with the swapchain's present timing. If you need a display link, use `CADisplayLink` from `NSView.displayLink(target:selector:)`. `CVDisplayLink` is deprecated.
5. Leave out: the QML overlay sync (`armQuickNeedSync`, the `logQuick*` functions), the OpenGL path and `handleVulkanRendererFallback` (open decision 5).

**Step 5. Port the settings** (`src/params.c`). Copy `updatePlacebo` (`:5846`). Build
`pl_render_params` from `ChiakiRenderParams`. Load the FSR and FSRCNNX hooks from
`shader_dir` (`:5304-5306`), and choose them as `select_spatial_hook` does (`:2452`).
Keep the video presets and the HDR colour-space handling (`pl_color_space_nominal_luma_ex`,
the `display_target_*` fields).

**Step 6. Port the statistics** into `ChiakiRenderStats`. Keep only the values that the Qt
stream overlay shows. Leave out the verbose telemetry logs (`log*Stats`, `:611-2122`).

**Step 7. Implement the API.** Implement every function of contract CON-204 in `src/api.c`. Delete
`render_stub.c`. The API must not change. If it must change, stop and report.

**Step 8. Write an offscreen test** (`macos/Render/tests/`).
1. Add a small C test, `tests/render_offscreen_test.c`. Build it from `macos/Render/CMakeLists.txt` (you own it). Add it to CTest as `chiaki-render-test`.
2. Make a 1920×1080 NV12 test frame with known colour bars.
3. Render it to an offscreen `pl_tex` at 1280×720 with the default params.
4. Read back the pixels. Check the centre of three bars within ±4 per channel.
5. Repeat with `CHIAKI_RENDER_MODE_STRETCH`, and with debanding on.

## 3. Expected result

Run each check yourself. Report the actual output lines.

1. `scripts/build-macos.sh -b build-wsR` succeeds. It prints `113 of 113 (100%) tests successful` and the macOS test line with TSK-201's count.
2. The offscreen test passes. Report its output.
3. `grep -rniE "\bQ[A-Z][a-zA-Z]+|qt" macos/Render/src` finds nothing.
4. `grep -n "render_stub" -r macos/Render` finds nothing.
5. `nm` on `libCChiakiRender.a` shows each function of contract CON-204.
6. `git diff --stat apple-fork -- . ':!macos/Render'` is empty.

Not your check: the picture in a real stream. The integration step and the owner check it.
