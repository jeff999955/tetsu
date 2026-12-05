# Native video: VideoToolbox and Metal, plan index

Written 2026-12-04. Owner decision: PLAN §4 "Video" and PLAN Step 4c.
`ChiakiMac.app` decodes with FFmpeg (VideoToolbox hwaccel) and renders with libplacebo on
Vulkan through MoltenVK. This plan replaces both with Apple frameworks: a direct
VideoToolbox decoder and a Metal renderer.

Status: **reviewed** (2026-12-04). The owner accepted every recommendation in §8.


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

## 1. Why one plan for the owner's items 2, 3 and 4

- **Items 3 and 4 are one change.** Vulkan and MoltenVK are in the build only because
  libplacebo needs them. libplacebo has no Metal backend. "Vulkan to Metal" means "libplacebo
  to Metal". Task M (Metal renderer) and task P (post-processing) do both.
- **Item 2 shares files with them.** Decoder and renderer meet at one frame type,
  `chiaki_render.h`, `VideoPath.swift` and `SettingsStore`. Wave 0 writes these once. Then the
  decoder and the renderer run in parallel.
- **The renderer does not wait for the decoder.** FFmpeg's VideoToolbox frames already hold a
  `CVPixelBuffer` (`AVFrame.data[3]`, format `AV_PIX_FMT_VIDEOTOOLBOX`). Wave 0 wraps it in the
  new frame type. So M is built and tested against today's decoder.

## 2. Rules of this plan

1. One task = one agent = one file. Read `AGENTS.md` and `docs/PROCESS.md` first.
2. **The new path grows beside the old one.** Nothing old is deleted before wave 3. A
   setting chooses the path (C5). The owner compares both on the same PS5.
3. `lib/` stays plain C. VideoToolbox, CoreMedia and CoreVideo are C APIs.
4. Wave 3 (task X) runs only after remove-qt task Q1 is merged into
   `plan/qt-and-native-video`, because X edits the same root build files.

## 3. What stays, what is new, what goes

| Part | Now | After wave 2 | After wave 3 |
|---|---|---|---|
| Decoder | FFmpeg + VT hwaccel (`lib/src/ffmpegdecoder.c`) | Both. VT decoder `lib/src/vtdecoder.c` is new. | VT decoder only. |
| Renderer | libplacebo + Vulkan + MoltenVK (`macos/Render/`) | Both. Metal renderer `macos/RenderMetal/` is new. | Metal only. |
| Frame copy D9 (VT frame to a software frame) | Yes | No copy on the Metal path (`CVMetalTextureCache`). | Gone. |
| Placebo settings (about 70 values) | All | Old path only. Metal path has its own short list (VD8). | Gone, or left unused (VD9). |
| `pidecoder.c` (Raspberry Pi) | Built, unused | Built, unused | Deleted. |
| Homebrew `ffmpeg`, `libplacebo`, `little-cms2`, `vulkan-*`, `molten-vk` | Needed | Needed | Not needed. |

## 4. The tasks

| Wave | Task | File | Branch | Owns |
|---|---|---|---|---|
| 0 | **V0: skeleton and contract** | [TSK-401-skeleton.md](TSK-401-skeleton.md) | `native-video/skeleton` | `lib/include/chiaki/videoframe.h`, `lib/include/chiaki/vtdecoder.h`, `lib/src/videoframe.c`, `lib/CMakeLists.txt`, `test/CMakeLists.txt`, `test/main.c`, `macos/CMakeLists.txt`, `macos/Bridge/**`, `macos/RenderMetal/CMakeLists.txt`, `macos/RenderMetal/include/**`, `macos/Render/include/chiaki_render.h`, `macos/Sources/Session/VideoPath.swift`, new `macos/Sources/Core/SettingsStore+Metal.swift`, new `macos/Tests/Core/MetalSettingsTests.swift`, `macos/Tests/Runner/main.swift`, `macos/Tests/Session/**`, and the stubs in V0 step 4. Added by the owner (2026-12-04): the pipeline wiring in `macos/Sources/Session/StreamSession.swift`, `MetalStreamView.swift`, `StreamRootView.swift` and `ConnectConfig.swift` |
| 1 | **D: VideoToolbox decoder** | [TSK-402-vt-decoder.md](TSK-402-vt-decoder.md) | `native-video/vt-decoder` | `lib/src/vtdecoder.c`, `lib/src/vt_*.c`, `test/vtdecoder.c` |
| 1 | **M: Metal renderer core** | [TSK-403-metal-renderer.md](TSK-403-metal-renderer.md) | `native-video/metal-renderer` | `macos/RenderMetal/src/**`, `macos/RenderMetal/shaders/**`, `macos/RenderMetal/tests/**` |
| 1 | **U: video settings screen** | [TSK-404-video-settings.md](TSK-404-video-settings.md) | `native-video/video-settings` | `macos/Sources/SettingsUI/**`, `macos/Tests/SettingsUI/**` |
| 2 | **P: post-processing** | [TSK-405-post-processing.md](TSK-405-post-processing.md) | `native-video/post-processing` | `macos/RenderMetal/src/**`, `macos/RenderMetal/shaders/**`, `macos/RenderMetal/tests/**` |
| 2 | **F: owner feedback** | written after the owner's A/B test | `native-video/owner-feedback` | per the findings |
| 3 | **X: remove the old path** | [TSK-408-remove-old-path.md](TSK-408-remove-old-path.md) | `native-video/remove-old` | see the task file |
| 4 | **Y: clean up after X** | [TSK-409-cleanup.md](TSK-409-cleanup.md) | `native-video/cleanup` | see the task file |

P owns the same folder as M, so P starts after M is merged.

[CHECKLIST.md](CHECKLIST.md) is the owner's acceptance test. Wave 3 starts after it passes.

## 5. Interface contract

### C1. Frame (`lib/include/chiaki/videoframe.h`, written by V0)

```c
typedef struct chiaki_video_frame_t {
	CVPixelBufferRef pixel_buffer; /* retained; NV12 (8 bit) or P010 (10 bit), bi-planar */
	double pts;                    /* seconds, monotonic */
	double duration;               /* seconds */
	int32_t frames_lost;           /* since the previous frame */
	bool recovered;
	ChiakiVideoColor color;        /* primaries, transfer, matrix, full_range, hdr metadata */
} ChiakiVideoFrame;

void chiaki_video_frame_release(ChiakiVideoFrame *frame); /* CVPixelBufferRelease, zero */
```

- The consumer owns the frame and calls `chiaki_video_frame_release` once.
- `ChiakiVideoColor` holds the CICP values (ITU-T H.273 numbers), `full_range`, and the HDR10
  static metadata (mastering display, MaxCLL, MaxFALL), with a `has_hdr_metadata` flag.

### C2. VideoToolbox decoder (`lib/include/chiaki/vtdecoder.h`, written by V0)

```c
typedef void (*ChiakiVtFrameCallback)(ChiakiVideoFrame *frame, void *user); /* takes ownership */

ChiakiErrorCode chiaki_vt_decoder_init(ChiakiVtDecoder *d, ChiakiLog *log, ChiakiCodec codec,
	unsigned int max_fps, ChiakiVtFrameCallback cb, void *user);
void chiaki_vt_decoder_fini(ChiakiVtDecoder *d);
/* A ChiakiVideoSampleCallback (lib/include/chiaki/session.h). false marks the frame as corrupt; lib/ then reports it to the PS5. */
bool chiaki_vt_decoder_video_sample_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost,
	bool frame_recovered, void *user);
```

- Input is Annex B (start codes), as today. Codecs: H.264, H.265, H.265 Main10 (HDR).
- The callback runs on a VideoToolbox thread. It never goes to the main actor (C6 of
  `docs/native-macos-ui/README.md`).
- `pts` and `duration` follow `chiaki_ffmpeg_decoder` today: the same synthetic clock from the
  sample arrival time and `max_fps`.

### C3. Metal renderer (`macos/RenderMetal/include/chiaki_metal_render.h`, written by V0)

The same shape as C4 of `docs/native-macos-ui/README.md`, with the prefix `chiaki_mtl_`:

```c
ChiakiMtlRenderer *chiaki_mtl_renderer_create(void *ca_metal_layer, const ChiakiMtlRenderParams *p, ChiakiLog *log);
void chiaki_mtl_renderer_destroy(ChiakiMtlRenderer *r);
void chiaki_mtl_renderer_resize(ChiakiMtlRenderer *r, uint32_t width_px, uint32_t height_px);
void chiaki_mtl_renderer_set_params(ChiakiMtlRenderer *r, const ChiakiMtlRenderParams *p);
void chiaki_mtl_renderer_set_mode(ChiakiMtlRenderer *r, ChiakiRenderMode mode);
bool chiaki_mtl_renderer_present_frame(ChiakiMtlRenderer *r, ChiakiVideoFrame *frame); /* takes ownership */
void chiaki_mtl_renderer_get_stats(ChiakiMtlRenderer *r, ChiakiRenderStats *out);
```

- `ChiakiRenderMode` and `ChiakiRenderStats` are the types of `chiaki_render.h`. V0 moves them
  into `macos/RenderMetal/include/chiaki_render_common.h`; both renderers include it.
- `ChiakiMtlRenderParams` holds only the settings that VD8 keeps. V0 writes it after the owner
  answers.
- Threads: as C4 (any thread presents; resize, params and mode on the main thread).
- The renderer is C with Objective-C runtime calls only where Metal needs them, or one
  Objective-C file (`.m`). Open decision VD10.

### C4. Adapter (in `VideoPath.swift`, written by V0)

FFmpeg frame to `ChiakiVideoFrame`: `CVPixelBufferRetain(frame->data[3])`, the pts, duration,
lost count and colour from the `AVFrame`. Only for `AV_PIX_FMT_VIDEOTOOLBOX`. The software
decoder ("none") does not feed the Metal path.

### C5. Path switch

- `SettingsStore.videoPipeline`, key `settings.video_pipeline`. Values:
  - `placebo`: FFmpeg + libplacebo (today, default until CHECKLIST passes);
  - `ffmpeg-metal`: FFmpeg + adapter + Metal renderer (tests M without D);
  - `native`: VT decoder + Metal renderer.
- Environment variable `CHIAKI_MAC_VIDEO_PIPELINE` overrides the setting (for A/B tests).
- U shows the choice in the Video tab. Task X removes the switch.

### C6. Settings

- V0 adds every Metal setting to `SettingsStore` with its default, in the new file
  `SettingsStore+Metal.swift`. It does not edit `SettingsStore.swift`: remove-qt task Q3 owns
  that file at the same time. Wave 1 adds no keys.
- Metal keys use the prefix `metal_settings.` in the current profile.
- The placebo keys stay untouched until task X.

## 6. Merge order and integration checks

1. Merge V0. Build. Expect `113 of 113` (the VT test suite has 0 tests in V0), `85 of 85 macOS
   tests passed` (base 70, V0 adds 15), and both `chiaki-render-test` and
   `chiaki-metal-render-test` passing in `ctest -R render`.
2. Merge D, M, U in any order. Build after each merge. Record the counts.
3. The owner tests `ffmpeg-metal` and `native` against `placebo` (CHECKLIST.md).
4. Merge P, then F.
5. After Q1 is merged and CHECKLIST passes, run X.
6. Expected chiaki-unit count after X: `113 − 7 (test/ffmpegdecoder.c) + D's new tests`.
7. Actual (2026-12-04): after F `124 of 124`, `104 of 104 macOS tests passed`. After T
   `128 of 128`. After X (fresh build, `02b29e35`): `121 of 121 (100%) tests successful`,
   `85 of 85 macOS tests passed`, `ctest -R render` runs only `chiaki-metal-render-test` and
   passes. T and X ran in parallel (disjoint files). The owner's last stream passed.

## 7. Risks

- **Packet loss.** FFmpeg hides some broken slices. VideoToolbox can fail the whole frame.
  D must drop frames until the next IDR and return `false` so that lib/ asks for one.
- **Parameter sets.** FFmpeg parses SPS/PPS/VPS today. D builds the
  `CMVideoFormatDescription` itself and rebuilds it when they change.
- **Image quality.** libplacebo's `ewa_lanczossharp` and its tone mapping are very good.
  The owner judges the Metal result by eye (CHECKLIST).
- **HDR.** macOS EDR handles the tone mapping on the display (VD6). The result depends on the
  display; the owner checks it on the MacBook screen.

## 8. Owner decisions (2026-12-04)

These are settled. Do not reopen them. The owner accepted each recommendation below.
VD7: MetalFX and MPS both count as "Metal"; the owner confirmed the recommendation.

| # | Question | Decision |
|---|---|---|
| VD1 | One plan for decode + render (this file), or two plans? | One plan. They share the frame, `VideoPath.swift` and `SettingsStore`. |
| VD2 | Where does the VT decoder live? | `lib/` in C. iOS (Step 5) and `cli/` can use it. |
| VD3 | Keep a software decoder fallback after wave 3? | No. VideoToolbox decodes H.264 and HEVC Main10 on every Apple Silicon Mac. FFmpeg goes. |
| VD4 | Grow the new path beside the old one, with a switch (C5)? | Yes. The owner compares both, then X deletes the old one. |
| VD5 | Does D start with a spike (a short report on cost, before the full task)? | Yes. Stop after D.1 and show the report. |
| VD6 | HDR: macOS EDR (`CAMetalLayer` with a PQ colour space and HDR10 metadata; macOS tone-maps), or own tone-mapping shaders? | EDR. All tone, gamut and peak settings then go. |
| VD7 | Upscaler | MetalFX spatial upscaler as default; MPS Lanczos (`MPSImageLanczosScale`) as the second choice and for downscaling. FSR and FSRCNNX shaders go. |
| VD8 | Which placebo settings does the Metal path keep? | See the table below. |
| VD9 | What happens to the stored placebo keys in wave 3? | Leave them in the domain, unused. Delete nothing in `UserDefaults`. |
| VD10 | Renderer language | C plus one Objective-C file for the Metal and MetalFX calls. Swift is the other choice, but iOS reuse is the same. |
| VD11 | Alternative to M: `AVSampleBufferDisplayLayer` (VideoToolbox decodes and shows, no renderer code) | No. It has no upscaler choice, no deband and no colour adjustment. Keep it as a fallback idea if M fails. |

### Decisions after the D spike (2026-12-04)

| # | Question | Owner's choice |
|---|---|---|
| D-1 | Continue D after the spike, or keep FFmpeg? | Continue: native decoder (VD3 stays). |
| D-2 | Packet loss | Decode every frame that lib/ delivers, also with `frames_lost > 0` (lib/ repairs references). Drop frames only after VideoToolbox reports a decode error, until the next IDR decodes. Return `false` for those samples. |
| D-3 | Threads | Asynchronous decode, as C2 says. An error that VideoToolbox reports late makes the **next** sample return `false` (atomic flag). |
| D-4 | munit fork | D owns `test/main.c` and `test/CMakeLists.txt` and runs the VT suite with `--no-fork`. The `posix_spawn` workaround goes. |

### Decisions after the owner's first A/B test (2026-12-04)

| # | Topic | Owner's choice |
|---|---|---|
| T-1 | Result | Native is about equal to Placebo. Both are better than FFmpeg + Metal. |
| T-2 | Broken pixels after packet loss | Cause: `lib/` repairs a lost reference ("Missing reference frame … changed to …"), VideoToolbox decodes the repaired frame without an error, and nothing requests an IDR. **Error concealment (hole filling) is the owner's own work, after this plan.** No task implements concealment or frame holding. Tasks keep the loss data (`frames_lost`, `recovered`) available to it. |
| T-3 | Follow-ups | Task F ([TSK-406-followups.md](TSK-406-followups.md)): perceptual sliders, IDR on FEC failure on by default, retry delay 1 s, Video tab clean-up, pipeline log line, CoreGraphics link. Then X. |
| T-4 | Packet loss inside chiaki | Task T ([TSK-407-takion-receive.md](TSK-407-takion-receive.md)): 4 MB socket buffer, 512-entry video reorder queue, drop counters. Before X. State: [handover.md](handover.md). |

### VD8: the placebo settings, keep or drop (decided)

| Group | Placebo values | Metal path |
|---|---|---|
| Upscaler, downscaler | 14 upscalers, 9 downscalers | **Keep** as `upscaler` (metalfx*, lanczos, bilinear) and `downscaler` (lanczos*, bilinear). |
| Plane scalers | 2 | Drop. Chroma uses bilinear in the shader. |
| Frame mixer | 5 | Drop. Default is "none" today. |
| Deinterlace | 4 values | Drop. PS5 streams are progressive. |
| Anti-ringing | 1 | Drop. |
| Deband | preset, iterations, threshold, radius, grain | **Keep** (on by default today). Task P ports the algorithm. |
| Sigmoid | 4 | Drop. It only matters for linear-light upscaling. |
| Colour adjustment | brightness, contrast, saturation, hue, gamma, temperature | **Keep.** One cheap shader pass. Task P. |
| Peak detection, colour mapping, gamut mapping, tone mapping | about 40 values | Drop with VD6 (EDR). |
| Display target (contrast, peak, primaries, transfer) | 4 | Drop with VD6. |
| `video_preset` (fast, default, high quality) | 1 | Drop. |
| `vsync_enabled` | 1 | **Keep** (`CAMetalLayer.displaySyncEnabled`). |
| `direct_frame_mapping`, `vulkan_deferred_swap` | 2 | Drop. Vulkan only. |
| Render mode, `zoom_factor` | 2 | **Keep.** |
| Stats | fps, latency, decode-to-present, lost, dropped | **Keep.** |

## 9. Checks that only the owner can do

- Stream with each pipeline value: `placebo`, `ffmpeg-metal`, `native`.
- Compare the picture by eye: sharpness, banding, colours, HDR on the MacBook screen.
- Compare the latency and the stats overlay.
- Provoke packet loss (Wi-Fi far from the router) and check the recovery.
- Work through [CHECKLIST.md](CHECKLIST.md).
