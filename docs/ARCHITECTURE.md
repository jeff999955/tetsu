# Architecture: how chiaki-ng works, and where Apple-native parts fit

Written 2026-12-03 after Step 4, from a read of the source on branch `apple-fork`.
Updated 2026-12-04 for Step 4b: `macos/` is the only app.
Updated 2026-12-04 for task TSK-408 of `docs/native-video/`: VideoToolbox decodes and Metal renders.
FFmpeg, libplacebo, Vulkan and MoltenVK are gone.
Purpose: understand the codebase before parts of it are replaced with Apple frameworks.
Every replacement listed here is a candidate, not a decision; the owner decides (§7).

The Qt app was deleted on 2026-12-04; see git history. The FFmpeg decoder, the Raspberry Pi
decoder and the libplacebo renderer (`macos/Render/`) were deleted on 2026-12-04 (task TSK-408).

Line counts are from `wc -l` on this branch. The `macos/` counts are from 2026-12-04.

## 1. The big picture

```
┌──────────────────────── macos/ (Tetsu.app: SwiftUI, Swift and C) ───────────────────────────┐
│ App: AppModel ─ RootView        SettingsStore (UserDefaults)    Hosts: discovery, regist,     │
│                  │                                               wake, PSN login (WKWebView)  │
│ Session: StreamSession ── Input: ControllerManager (SDL2: pads, gyro, touchpad, effects),    │
│   │      │      │                KeyboardMouse                                                │
│   │      │      └──► AudioOutput (SDL2 audio), DualSense haptics, Microphone (SDL2, speexdsp) │
│   │      └──► VideoPath: VideoToolbox decoder of lib/ ──► RenderMetal/ (CChiakiMetalRender)   │
│   │                      Metal and MetalFX ──► MetalStreamView (CAMetalLayer)                 │
└───┼──────────────────────────────────────────────────────────────────────────────────────────┘
    │ callbacks ▲  │ chiaki_session_* calls (Bridge/: Clang module CChiaki)
┌───┴───────────┴──▼──────────────── lib/ (plain C) ───────────────────────────────────────────┐
│ session ─ ctrl (TCP) ─ senkusha ─ streamconnection over takion (UDP)                         │
│ frame processor + FEC (jerasure) ─ video/audio receivers ─ feedback sender                   │
│ rpcrypt / gkcrypt / ecdh (OpenSSL) ─ regist ─ discovery                                      │
│ helpers: vtdecoder (VideoToolbox, Apple only), opus decoder/encoder (libopus)                │
│ platform shims: thread (pthreads), sock, stoppipe (pipe + select), time                      │
└──────────────────────────────────────────────────────────────────────────────────────────────┘
```

| Part | Lines | Role |
|---|---|---|
| `lib/` core protocol | 16,766 (+3,191 headers) | Everything needed to talk to a PS4/PS5. Plain C, no UI. |
| `lib/` helpers | 783 VideoToolbox (`vtdecoder.c`, `videoframe.c`), 218 opus | Decoders. |
| `macos/Sources/` Swift | 10,976 | The app `Tetsu.app`: screens, settings, session, input. |
| `macos/RenderMetal/` C, Objective-C, Metal | 2,460 | The renderer `CChiakiMetalRender`: Metal, MetalFX and MPS. |
| `macos/Tests/` Swift | 2,047 | `chiaki-macos-tests`: the tests over the app code. |
| `cli/` | 399 | `chiaki-cli`: discover and wake from the terminal. |
| `test/` | 2,522 | Unit tests over `lib/`: 113 runs, the baseline oracle. |

**The key boundary is `lib/`'s public API.** `lib/` hands out compressed video, decoded
audio and events through callbacks, and takes controller state in. It knows nothing about
screens, decoders or audio devices, except through the helpers. Any frontend
(the SwiftUI app, a test harness) sits on this boundary.

## 2. `lib/`: the protocol core

### 2.1 Modules

| Group | Files | What it does |
|---|---|---|
| Orchestration | `session.c` | Owns one streaming session. Runs it on its own thread (§2.2). |
| Session request | `session.c`, `http.c` | HTTP request to the console to open a session; negotiates the RP version and retries on mismatch. |
| Control channel | `ctrl.c` (1,541) | Long-lived TCP connection: session id, login PIN, heartbeats, keyboard, go-home, sleep, display messages. |
| Connection test | `senkusha.c` | Measures MTU in/out and RTT before streaming. Falls back to defaults if it fails. |
| Stream transport | `takion.c` (1,984), `takionsendbuffer.c`, `streamconnection.c` (1,302) | Takion: Sony's UDP transport. Carries AV packets, controller feedback, haptics, congestion reports. Messages are protobuf (`lib/protobuf/takion.proto`, nanopb). |
| Media framing | `frameprocessor.c`, `fec.c`, `reorderqueue.c`, `bitstream.c`, `videoreceiver.c`, `audioreceiver.c` | Reassembles video frames from packets, repairs losses with FEC (jerasure), detects lost frames and asks for keyframes (IDR), parses H.264/H.265 headers. |
| Input upstream | `controller.c`, `feedback.c`, `feedbacksender.c`, `orientation.c` | Packs controller state (buttons, sticks, touchpad, motion) and sends it at a fixed rate. |
| Crypto | `rpcrypt.c` (2,428), `gkcrypt.c`, `ecdh.c`, `random.c`, `base64.c` | Session keys, stream encryption and MACs (§4.1). |
| Pairing | `regist.c` | Registers the client with a console using the PIN from the console's screen. |
| Discovery | `discovery.c`, `discoveryservice.c` | UDP broadcast to find consoles on the LAN, read their state, and wake them. |
| Helpers | `vtdecoder.c`, `videoframe.c`, `opusdecoder.c`, `opusencoder.c` | VideoToolbox video decoding (Apple only), Opus audio. |
| Platform | `thread.c`, `sock.c`, `stoppipe.c`, `time.c`, `log.c` | pthreads, BSD sockets, a self-pipe plus `select()` to interrupt blocking waits, clocks, logging. |

### 2.2 Session lifecycle (`session_thread_func`, `session.c:385`)

1. Session request over HTTP. On an RP-version mismatch, retry with the console's version.
2. Init `rpcrypt` with the nonce and the "morning" key from registration.
3. Start `ctrl`. If the console asks for the login PIN, raise an event and wait for
   `chiaki_session_set_login_pin`.
4. Run Senkusha to measure MTU and RTT.
5. Run the stream connection (Takion) until stop or failure. Video and audio arrive through
   the callbacks; controller state goes out through the feedback sender.
6. Set a quit reason and raise the quit event.

### 2.3 The public API a frontend implements

| Direction | API | Notes |
|---|---|---|
| Configure | `ChiakiConnectInfo` | Host, registration key, morning key, video profile (resolution, fps, bitrate, codec), DualSense on/off. |
| Lifecycle | `chiaki_session_init / start / stop / join / fini` | |
| Video out | `chiaki_session_set_video_sample_cb` | **Compressed** H.264/H.265 access units, plus frames-lost and recovered flags. Return false to request a keyframe. |
| Audio out | `chiaki_session_set_audio_sink` | `ChiakiAudioSink` gets a header (channels, rate) and then frames. Upstream wires the Opus decoder sink in, so the frontend receives PCM. |
| Haptics out | `chiaki_session_set_haptics_sink` | DualSense haptic audio frames (PS5 only). |
| Events | `chiaki_session_set_event_cb` | Connected, login PIN request, quit, keyboard, rumble, trigger effects, motion reset. |
| Input in | `chiaki_session_set_controller_state` | One `ChiakiControllerState`: buttons, sticks, triggers, touches, gyro/accel. |
| Other | `request_idr`, `goto_bed`, `go_home`, `keyboard_*`, `toggle_microphone` | |
| Outside a session | `chiaki_regist_*`, `chiaki_discovery_*`, `chiaki_discovery_wakeup` | Pairing, LAN discovery, wake. |

### 2.4 Threads

`lib/` starts its own threads: the session thread, ctrl, the Takion receive loop, the
feedback sender, discovery. Callbacks fire **on those threads**, not on a UI thread. A
frontend must hand frames and events over to its own threads itself.

## 3. `macos/`: the app

### 3.1 Targets and areas

`macos/CMakeLists.txt` makes four targets. Swift calls `lib/` through the Clang module
`CChiaki` (`macos/Bridge/`).

| Target | Folder | Role |
|---|---|---|
| `CChiakiMetalRender` | `RenderMetal/` | Static C and Objective-C library. Renders video frames with Metal, MetalFX and MPS (`chiaki_metal_render.h`). |
| `ChiakiMacCore` | `Sources/{Core,Session,Input,Hosts,SettingsUI}` | Static Swift library. All app code except `@main`. |
| `ChiakiMac` | `Sources/App` | The app bundle `Tetsu.app` (target name stays `ChiakiMac`). |
| `chiaki-macos-tests` | `Tests/` | The test runner of the app code. |

| Area | Main files | Role |
|---|---|---|
| App | `AppModel.swift`, `RootView.swift` | Owns the settings, the stream session and the input. Moves between the screens. |
| Core | `SettingsStore.swift`, `SDLRuntime.swift`, `Log.swift` | `SettingsStore` is the only code that reads or writes `UserDefaults`. `SDLRuntime` is the only code that starts SDL and pumps its events. |
| Hosts | `DiscoveryService.swift`, `HostsModel.swift`, `Regist.swift`, `Wake.swift`, `PSNLogin.swift` | Host list, LAN discovery, registration with the PIN, wake, PSN login for the account ID (`WKWebView`). |
| Session | `StreamSession.swift`, `VideoPath.swift`, `MetalStreamView.swift`, `AudioOutput.swift`, `Microphone.swift`, `SleepWake.swift` | Owns one `ChiakiSession` per stream. Video, audio out, mic, and stop on Mac sleep. |
| Input | `ControllerManager.swift`, `ControllerFeedback.swift`, `KeyboardMouse.swift`, `Orientation.swift` | SDL2 controllers, rumble, trigger effects, DualSense haptics, keyboard and mouse to controller mapping. |
| SettingsUI | `SettingsRootView.swift` and the tabs | The settings window. |

### 3.2 Settings

- The settings domain is `com.chiaki.ChiakiMac`.
- `CHIAKI_MAC_SETTINGS_SUITE` sets another domain. Use it for every test run.
- The keys keep the old names (`settings.bitrate_local_ps5`, `registered_hosts.1.rp_key`).
- On the first start, `importLegacySettings()` copies the settings of the old app once.
  The key `imported_from_qt` records that the copy is done.
- The keys of the removed renderer and decoder (`placebo_settings.*`, `settings.hw_decoder`,
  `settings.video_pipeline` and others) stay in the domain, unused (DEC-409 of
  `docs/native-video/README.md`). The Metal renderer keys have the prefix `metal_settings.`.

### 3.3 One video frame, end to end

```
UDP packet ─► takion.c ─► frameprocessor.c (+ FEC) ─► videoreceiver.c
  ─► video_sample_cb = chiaki_vt_decoder_video_sample_cb          (lib, VideoToolbox)
       VTDecompressionSession decodes to a CVPixelBuffer (NV12 or P010)
  ─► frame callback on a VideoToolbox thread ─► VideoPath RendererSlot
  ─► chiaki_mtl_renderer_present_frame                              (macos/RenderMetal)
       CVMetalTextureCache (no copy), deband, colour adjustment, MetalFX or MPS scaling;
       HDR through EDR on the CAMetalLayer (macOS tone-maps)
  ─► CAMetalLayer of MetalStreamView
```

Plan `docs/native-video/` made this path. Task TSK-408 removed the old one (FFmpeg, libplacebo,
Vulkan, MoltenVK) and the switch between them.

### 3.4 Audio and input

- **Audio out:** Opus decoder sink in `lib/` → PCM → ring buffer → `SDL_OpenAudioDevice` in
  `AudioOutput.swift`.
- **DualSense haptics:** the haptics sink gets audio-like frames. `ControllerFeedback.swift`
  plays them on the DualSense's USB audio device through SDL2. USB only.
- **Mic:** SDL2 capture → speexdsp echo cancelling and noise suppression → Opus encoder →
  `lib/` (`Microphone.swift`).
- **Controller:** SDL2 events → `ChiakiControllerState` → `chiaki_session_set_controller_state`.
  Rumble and trigger-effect events from the console go back out through SDL2.
- **Keyboard and mouse:** AppKit key and mouse events in `MetalStreamView` →
  `KeyboardMouse.swift` → controller buttons.

## 4. Dependency map and Apple-native candidates

| Library | Used by | For | Apple-native candidate | Notes |
|---|---|---|---|---|
| **OpenSSL** | `lib/` crypto: `ecdh.c`, `rpcrypt.c`, `gkcrypt.c`, `random.c` | AES-128-CFB, AES-128-GCM, AES-128-ECB, HMAC-SHA256, SHA-256, random, **ECDH on secp256k1** | CommonCrypto (AES modes, HMAC, SHA), `SecRandomCopyBytes` | **Apple has no secp256k1.** CryptoKit and Security only offer P-256/384/521 and Curve25519. Keep a small secp256k1 library (for example bitcoin-core `libsecp256k1`, MIT) for ECDH only. See §4.1. |
| ~~FFmpeg~~ | removed (task TSK-408) | H.264/H.265 decode | **VideoToolbox**: done, `lib/src/vtdecoder.c` | |
| ~~libplacebo + Vulkan + MoltenVK + shaderc + lcms2~~ | removed (task TSK-408) | Rendering, scaling, colour and HDR mapping | **Metal**: done, `macos/RenderMetal/` | |
| **SDL2** | `macos/`: `SDLRuntime`, `ControllerManager`, `ControllerFeedback`, `AudioOutput`, `Microphone` | Controllers, motion, touchpad, rumble, trigger effects, audio out, mic, DualSense haptics | **GameController** (`GCController`, `GCDualSenseGamepad`, `GCDualSenseAdaptiveTrigger`, `GCMotion`), **AVAudioEngine** / Audio Queue | GameController supports the DualSense touchpad, motion, adaptive triggers and light bar. Haptics: to verify (§6). |
| **libopus** | `lib/opusdecoder.c`, `opusencoder.c` | Audio decode, mic encode | AudioToolbox (`AudioConverter` with `kAudioFormatOpus`) | To verify that the decoder handles Sony's stream. libopus is small and builds for iOS easily, so keeping it costs little. |
| **speexdsp** | `macos/` `Microphone.swift` | Echo cancelling, noise suppression | Voice processing I/O unit (`setVoiceProcessingEnabled` on `AVAudioInputNode`) | The owner does not use the mic. Lowest priority. |
| **jerasure, gf-complete** | `fec.c`, `frameprocessor.c` | Reed-Solomon FEC | none (Accelerate has no erasure codes) | Small and pure C. Keep. |
| **nanopb** | `streamconnection.c`, `senkusha.c` | Takion protobuf messages | none needed | Pure C, generated code. Keep. Its generator is what needs `protoc` and Python at build time. |
| **pthreads, BSD sockets, select** | `thread.c`, `sock.c`, `stoppipe.c` | | already native | These work as-is on macOS and iOS. |

### 4.1 Crypto: the seam already exists

`lib/` already has two crypto backends behind `#ifdef CHIAKI_LIB_ENABLE_MBEDTLS`: OpenSSL
and mbedtls, in the same four files. An Apple backend (CommonCrypto plus a secp256k1
library) would be a third branch in that pattern, and the `rpcrypt` and `gkcrypt` tests
check it directly. Step 2's second commit was allowed to remove the mbedtls path; it has
not been removed yet, and it shows the shape the Apple backend would take.

### 4.2 Remote play over the internet: removed

Owner decision, 2026-12-03: the fork targets the home network only. Remote play over the
internet is removed (plan: [remove-remote-play/README.md](remove-remote-play/README.md)).
`holepunch.c` (6,348 lines of C tied to curl, json-c, libevent and miniupnpc), RUDP, STUN,
PSN auto-registration and the AIA certificate helper are gone, and so are those four
libraries. Outside the home, a VPN such as Tailscale puts the client on the
console's network; the client then connects to the console's address as a manual host.
LAN broadcast discovery does not cross most VPNs, so discovery shows nothing there, but a
manual host, wake and streaming work over unicast.

The PSN login that fetches the **account ID** stays: PS5 registration needs it. The PSN
**tokens** (access and refresh) exist only for remote play and go with it.

### 4.3 What a minimal native client needs

With remote play removed (§4.2), a native client needs from `lib/` just the core protocol (§2.1
without the helpers), plus:

- crypto: OpenSSL, or CommonCrypto plus secp256k1;
- FEC: jerasure;
- protobuf: nanopb;
- Opus: libopus or AudioToolbox.

It drops SDL2 and speexdsp. FFmpeg, libplacebo, Vulkan and MoltenVK are already gone.

## 5. Corrections to earlier notes

- **`Gestalt` in `takion.c` is not an iOS blocker.** `BASELINE.md` §5 says Step 5 must
  replace it. Both uses (`takion.c:273`, `:362`) sit inside
  `#if defined(__APPLE__) && TARGET_OS_OSX`, so iOS never compiles them. They only check for
  macOS older than 11, which the macOS 27 minimum makes dead code. They can be deleted.
- **macOS video decode was already hardware.** Before task TSK-408, `hw_decoder` "auto" chose
  FFmpeg's `videotoolbox` decoder. The direct VideoToolbox decoder removed a dependency; it
  did not add hardware decoding.

## 6. To verify before relying on it

| Item | Why it matters |
|---|---|
| DualSense haptics through Apple frameworks. Upstream plays the haptics stream as USB audio on the controller. `GCController.haptics` (Core Haptics) is a different model. | Decides whether SDL2 or a raw audio path stays for haptics on macOS. On iOS, USB audio to the controller may not be available at all. |
| AudioToolbox Opus decode of Sony's stream (channels, frame size). | Decides whether libopus can go. |
| Which `lib/` symbols a Swift frontend needs, and whether a module map over `lib/include` is enough. | The cost of the first native frontend. |
| Whether the PSN OAuth redirect works with `ASWebAuthenticationSession` (it uses an https redirect, not a custom scheme). | PSN login on iOS. |

## 7. Open decisions for the owner

1. ~~Frontend~~: **decided, native.** `macos/` is the only app (PLAN §4, Steps 4a and 4b).
2. **Order of replacement.** One possible order, from cheapest to hardest:
   SDL2 controllers → GameController; ~~FFmpeg → VideoToolbox; libplacebo → Metal~~ (done,
   plan `docs/native-video/`); SDL2 audio → AVAudioEngine; OpenSSL → CommonCrypto plus
   secp256k1 (expected to be easy, §4.1).
3. ~~Remote play over the internet~~: **decided 2026-12-03, removed** (§4.2).
4. ~~Keep `lib/` in C?~~ **Decided 2026-12-06 (DEC-801): yes, keep `lib/` in C and stay AGPL-3.0.**
   See `PLAN.md` §3.1 for why a clean-room rewrite of `lib/` will not remove AGPL from `Tetsu`
   and what `lib/` actually contains beyond HTTP session setup.
