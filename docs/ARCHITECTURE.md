# Architecture: how chiaki-ng works, and where Apple-native parts fit

Written 2026-12-03 after Step 4, from a read of the source on branch `apple-fork`.
Purpose: understand the codebase before parts of it are replaced with Apple frameworks.
Every replacement listed here is a candidate, not a decision; the owner decides (§7).

Line counts are from `wc -l` on this branch.

## 1. The big picture

```
                ┌──────────────────────────────── gui/ (Qt 6, C++ + QML) ───────────────────────────────┐
                │ QML screens ─ QmlBackend ─ Settings (QSettings)   PSN login (Qt Network, WebEngine)   │
                │                    │                                                                │
                │              StreamSession ── ControllerManager (SDL2: pads, gyro, touchpad, effects) │
                │               │   │    │                                                            │
                │   video ◄─────┘   │    └──► audio out / DualSense haptics (SDL2 audio), mic (speexdsp)│
                │   QmlMainWindow   │                                                                 │
                │   libplacebo on Vulkan (MoltenVK) or OpenGL                                         │
                └───────────────────┼─────────────────────────────────────────────────────────────────┘
                     callbacks ▲    │ chiaki_session_* calls
                ┌──────────────┴────▼──────────── lib/ (plain C) ─────────────────────────────────────┐
                │ session ─ ctrl (TCP) ─ senkusha ─ streamconnection over takion (UDP)                 │
                │ frame processor + FEC (jerasure) ─ video/audio receivers ─ feedback sender            │
                │ rpcrypt / gkcrypt / ecdh (OpenSSL) ─ regist ─ discovery                              │
                │ remote/: holepunch + rudp + stun (curl, json-c, libevent, miniupnpc)                 │
                │ optional helpers: ffmpegdecoder (FFmpeg), opus decoder/encoder (libopus)              │
                │ platform shims: thread (pthreads), sock, stoppipe (pipe + select), time               │
                └────────────────────────────────────────────────────────────────────────────────────────┘
```

| Part | Lines | Role |
|---|---|---|
| `lib/` core protocol | 18,081 (+3,850 headers) | Everything needed to talk to a PS4/PS5. Plain C, no UI. |
| `lib/src/remote/` | 8,155 | Remote play over the internet through PSN: hole punching, RUDP, STUN. `holepunch.c` alone is 6,348. |
| `lib/` helpers | 354 FFmpeg, 218 opus, 932 AIA | Optional decoders, and a TLS certificate-chain helper for curl. |
| `gui/` C++ and Obj-C | 23,331 | The Qt app. `qmlmainwindow.cpp` alone is 7,764 (window plus renderer). |
| `gui/` QML | 11,270 | Screens. `SettingsDialog.qml` is 3,248. |
| `test/` | 2,879 | Unit tests over `lib/`: 125 runs, the baseline oracle. |

**The key boundary is `lib/`'s public API.** `lib/` hands out compressed video, decoded
audio and events through callbacks, and takes controller state in. It knows nothing about
screens, decoders or audio devices, except through the optional helpers. Any frontend
(Qt, SwiftUI, a test harness) sits on this boundary.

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
| Remote play | `remote/holepunch.c`, `remote/rudp.c`, `remote/stun.h` | Uses PSN's servers to set up a NAT-traversed connection, then runs ctrl over RUDP. Only used outside the home network. |
| Helpers | `ffmpegdecoder.c`, `opusdecoder.c`, `opusencoder.c`, `aia*.c` | FFmpeg video decoding (hardware where possible), Opus audio, AIA certificate fetching for curl. |
| Platform | `thread.c`, `sock.c`, `stoppipe.c`, `time.c`, `log.c` | pthreads, BSD sockets, a self-pipe plus `select()` to interrupt blocking waits, clocks, logging. |

### 2.2 Session lifecycle (`session_thread_func`, `session.c:430`)

1. Remote only: set up RUDP over the hole-punched socket; auto-register through PSN if asked.
2. Session request over HTTP. On an RP-version mismatch, retry with the console's version.
3. Init `rpcrypt` with the nonce and the "morning" key from registration.
4. Start `ctrl`. If the console asks for the login PIN, raise an event and wait for
   `chiaki_session_set_login_pin`.
5. Remote only: punch a second hole for the data connection.
6. Run Senkusha to measure MTU and RTT.
7. Remote only: tell the console to switch to the stream connection.
8. Run the stream connection (Takion) until stop or failure. Video and audio arrive through
   the callbacks; controller state goes out through the feedback sender.
9. Set a quit reason and raise the quit event.

### 2.3 The public API a frontend implements

| Direction | API | Notes |
|---|---|---|
| Configure | `ChiakiConnectInfo` | Host, registration key, morning key, video profile (resolution, fps, bitrate, codec), DualSense on/off, PSN data for remote. |
| Lifecycle | `chiaki_session_init / start / stop / join / fini` | |
| Video out | `chiaki_session_set_video_sample_cb` | **Compressed** H.264/H.265 access units, plus frames-lost and recovered flags. Return false to request a keyframe. |
| Audio out | `chiaki_session_set_audio_sink` | `ChiakiAudioSink` gets a header (channels, rate) and then frames. Upstream wires the Opus decoder sink in, so the frontend receives PCM. |
| Haptics out | `chiaki_session_set_haptics_sink` | DualSense haptic audio frames (PS5 only). |
| Events | `chiaki_session_set_event_cb` | Connected, login PIN request, quit, keyboard, rumble, trigger effects, motion reset, holepunch progress. |
| Input in | `chiaki_session_set_controller_state` | One `ChiakiControllerState`: buttons, sticks, triggers, touches, gyro/accel. |
| Other | `request_idr`, `goto_bed`, `go_home`, `keyboard_*`, `toggle_microphone` | |
| Outside a session | `chiaki_regist_*`, `chiaki_discovery_*`, `chiaki_discovery_wakeup`, `chiaki_holepunch_*` | Pairing, LAN discovery, wake, PSN remote setup. |

### 2.4 Threads

`lib/` starts its own threads: the session thread, ctrl, the Takion receive loop, the
feedback sender, discovery. Callbacks fire **on those threads**, not on a UI thread. A
frontend must hand frames and events over to its own threads itself.

## 3. `gui/`: the Qt app

### 3.1 Classes

| Class | File | Role |
|---|---|---|
| `QmlBackend` | `qmlbackend.cpp` (2,522) | Bridge between QML and everything else: hosts, discovery, registration, wake, PSN tokens and remote hosts, starting a stream. Also the WebEngine request interceptor for the PSN login view. |
| `StreamSession` | `streamsession.cpp` (2,303) | Owns one `ChiakiSession`. Builds the connect info, creates the FFmpeg decoder, plays audio (SDL2), runs DualSense haptics through the controller's USB audio device, the mic path with speexdsp echo cancelling, keyboard and mouse to controller mapping. |
| `QmlMainWindow` | `qmlmainwindow.cpp` (7,764) | The window. Hosts QML on a `QQuickWindow` and renders video with libplacebo on Vulkan (through MoltenVK on Apple) or OpenGL, with a fallback between them. Most of the file is renderer setup, frame pacing and latency statistics. |
| `ControllerManager`, `Controller` | `controllermanager.cpp` (984) | SDL2 game controllers: buttons, sticks, touchpad, gyro and accelerometer, rumble, DualSense trigger effects (`SDL_GameControllerSendEffect`). |
| `Settings`, `QmlSettings` | `settings.cpp` (2,503), `qmlsettings.cpp` (2,068) | All settings and profiles in `QSettings`; registered hosts with their keys; QML-facing wrapper. |
| `DiscoveryManager` | `discoverymanager.cpp` | Wraps `chiaki_discovery_service` for the host list. |
| `PSNAccountID`, `PSNToken`, `JsonRequester` | `psn*.cpp`, `jsonrequester.cpp` | OAuth with Sony through Qt Network: account id, access and refresh tokens. |
| `MacWakeSleep` | `macWakeSleep.cpp` | Reacts to the Mac sleeping and waking. |
| `macMicPermission` | `macMicPermission.m` | Asks macOS for microphone access. The app's only Obj-C. |
| Others | `sessionlog.cpp`, `qmlsvgprovider.cpp`, `qmlcontroller.cpp`, `host.cpp` | Logs, icons, QML controller navigation, host data. |

### 3.2 One video frame, end to end

```
UDP packet ─► takion.c ─► frameprocessor.c (+ FEC) ─► videoreceiver.c
  ─► video_sample_cb = chiaki_ffmpeg_decoder_video_sample_cb      (lib, FFmpeg)
       FFmpeg decodes; hw_decoder "auto" resolves to "videotoolbox" on macOS
       (gui/src/qmlbackend.cpp:975)
  ─► QmlMainWindow pulls the AVFrame ─► pl_map_avframe_ex          (libplacebo)
  ─► libplacebo renders (scaling, colour mapping) on Vulkan/MoltenVK or OpenGL
  ─► swapchain present
```

So on macOS the decode is already Apple hardware (VideoToolbox), reached through FFmpeg.
The rendering goes through three layers (libplacebo, Vulkan, MoltenVK) before it reaches
Metal.

### 3.3 Audio and input

- **Audio out:** Opus decoder sink in `lib/` → PCM → `SDL_OpenAudioDevice` in `StreamSession`.
- **DualSense haptics:** the haptics sink gets audio-like frames; `StreamSession` resamples
  them and plays them on the DualSense's USB audio device through SDL2. USB only.
- **Mic:** SDL2 capture → speexdsp echo cancelling and noise suppression → Opus encoder → `lib/`.
- **Controller:** SDL2 events → `ChiakiControllerState` → `chiaki_session_set_controller_state`.
  Rumble and trigger-effect events from the console go back out through SDL2.
- **Keyboard and mouse:** Qt key and mouse events mapped to controller buttons in `StreamSession`.

## 4. Dependency map and Apple-native candidates

| Library | Used by | For | Apple-native candidate | Notes |
|---|---|---|---|---|
| **OpenSSL** | `lib/` crypto: `ecdh.c`, `rpcrypt.c`, `gkcrypt.c`, `random.c`, `aia_openssl.c` | AES-128-CFB, AES-128-GCM, AES-128-ECB, HMAC-SHA256, SHA-256, random, **ECDH on secp256k1** | CommonCrypto (AES modes, HMAC, SHA), `SecRandomCopyBytes` | **Apple has no secp256k1.** CryptoKit and Security only offer P-256/384/521 and Curve25519. Keep a small secp256k1 library (for example bitcoin-core `libsecp256k1`, MIT) for ECDH only. See §4.1. |
| **FFmpeg** | `lib/ffmpegdecoder.c`; `gui/` for the renderer hand-off and decoder lists | H.264/H.265 decode | **VideoToolbox** (`VTDecompressionSession`) | FFmpeg already calls VideoToolbox here. Going direct removes FFmpeg completely. `lib/` gives raw access units, so this is a new decoder behind `video_sample_cb`. |
| **libplacebo + Vulkan + MoltenVK + shaderc + lcms2** | `QmlMainWindow` | Rendering, scaling, colour and HDR mapping | **Metal** (`CAMetalLayer`) or `AVSampleBufferDisplayLayer` | The biggest dependency chain. `AVSampleBufferDisplayLayer` can take decoded or even compressed frames and display them with almost no code; Metal gives full control. |
| **SDL2** | `ControllerManager`, `StreamSession` | Controllers, motion, touchpad, rumble, trigger effects, audio out, mic, DualSense haptics | **GameController** (`GCController`, `GCDualSenseGamepad`, `GCDualSenseAdaptiveTrigger`, `GCMotion`), **AVAudioEngine** / Audio Queue | GameController supports the DualSense touchpad, motion, adaptive triggers and light bar. Haptics: to verify (§6). |
| **libopus** | `lib/opusdecoder.c`, `opusencoder.c` | Audio decode, mic encode | AudioToolbox (`AudioConverter` with `kAudioFormatOpus`) | To verify that the decoder handles Sony's stream. libopus is small and builds for iOS easily, so keeping it costs little. |
| **speexdsp** | `StreamSession` mic path | Echo cancelling, noise suppression | Voice processing I/O unit (`setVoiceProcessingEnabled` on `AVAudioInputNode`) | The owner does not use the mic. Lowest priority. |
| **curl** (bundled, WebSockets) | `lib/remote/holepunch.c`, `aia*.c` | HTTPS and WebSockets to PSN for remote play | `URLSession`, `URLSessionWebSocketTask` | Needs an Obj-C or Swift layer under C code (§4.2). `aia*.c` exists only because of curl's TLS; Apple's TLS fetches missing intermediates itself. |
| **json-c** | `holepunch.c` (164 uses) | PSN JSON | `JSONSerialization` / `Codable` | Comes with the curl decision. |
| **libevent** | `holepunch.c` | Event loop while punching | GCD (`DispatchSource`) | Comes with the curl decision. |
| **miniupnpc** | `holepunch.c` | UPnP port mapping on the home router | none built in | Keep, or drop UPnP (hole punching works without it in many networks). |
| **jerasure, gf-complete** | `fec.c`, `frameprocessor.c` | Reed-Solomon FEC | none (Accelerate has no erasure codes) | Small and pure C. Keep. |
| **nanopb** | `streamconnection.c`, `senkusha.c` | Takion protobuf messages | none needed | Pure C, generated code. Keep. Its generator is what needs `protoc` and Python at build time. |
| **pthreads, BSD sockets, select** | `thread.c`, `sock.c`, `stoppipe.c` | | already native | These work as-is on macOS and iOS. |
| **Qt 6** (Core, Gui, Quick, QML, Svg, Concurrent, Network, WebEngine) | all of `gui/` | UI, settings, networking, PSN login view | SwiftUI or AppKit/UIKit, `UserDefaults` and Keychain, `URLSession`, `ASWebAuthenticationSession` | The frontend decision (HANDOVER §4). WebEngine does not exist on iOS; `ASWebAuthenticationSession` covers the PSN login on all three devices. |

### 4.1 Crypto: the seam already exists

`lib/` already has two crypto backends behind `#ifdef CHIAKI_LIB_ENABLE_MBEDTLS`: OpenSSL
and mbedtls, in the same four files. An Apple backend (CommonCrypto plus a secp256k1
library) would be a third branch in that pattern, and the `rpcrypt` and `gkcrypt` tests
check it directly. Step 2's second commit was allowed to remove the mbedtls path; it has
not been removed yet, and it shows the shape the Apple backend would take.

### 4.2 Remote play over the internet: dropped

Owner decision, 2026-12-03: the fork targets the home network only. `holepunch.c` (6,348
lines of C tied to curl, json-c, libevent and miniupnpc), RUDP, STUN and PSN
auto-registration go. Outside the home, a VPN such as Tailscale puts the client on the
console's network; the client then connects to the console's address as a manual host.
LAN broadcast discovery does not cross most VPNs, so discovery shows nothing there, but a
manual host, wake and streaming work over unicast.

The PSN login that fetches the **account ID** stays: PS5 registration needs it. The PSN
**tokens** (access and refresh) exist only for remote play and go with it.

### 4.3 What a minimal native client needs

With remote play dropped (§4.2), a native client needs from `lib/` just the core protocol (§2.1 without
`remote/` and the helpers), plus:

- crypto: OpenSSL, or CommonCrypto plus secp256k1;
- FEC: jerasure;
- protobuf: nanopb;
- Opus: libopus or AudioToolbox.

It drops FFmpeg, libplacebo, Vulkan, MoltenVK, SDL2, speexdsp, curl, json-c, libevent,
miniupnpc and Qt.

## 5. Corrections to earlier notes

- **`Gestalt` in `takion.c` is not an iOS blocker.** `BASELINE.md` §5 says Step 5 must
  replace it. Both uses (`takion.c:273`, `:362`) sit inside
  `#if defined(__APPLE__) && TARGET_OS_OSX`, so iOS never compiles them. They only check for
  macOS older than 11, which the macOS 27 minimum makes dead code. They can be deleted.
- **macOS video decode is already hardware.** `hw_decoder` defaults to `auto`, which
  `qmlbackend.cpp:975` turns into FFmpeg's `videotoolbox` decoder on macOS. Replacing FFmpeg removes a dependency; it does not add
  hardware decoding.

## 6. To verify before relying on it

| Item | Why it matters |
|---|---|
| DualSense haptics through Apple frameworks. Upstream plays the haptics stream as USB audio on the controller. `GCController.haptics` (Core Haptics) is a different model. | Decides whether SDL2 or a raw audio path stays for haptics on macOS. On iOS, USB audio to the controller may not be available at all. |
| AudioToolbox Opus decode of Sony's stream (channels, frame size). | Decides whether libopus can go. |
| `AVSampleBufferDisplayLayer` latency against a Metal path. | Remote play is latency-sensitive; the simplest display path must be measured, not assumed. |
| Which `lib/` symbols a Swift frontend needs, and whether a module map over `lib/include` is enough. | The cost of the first native frontend. |
| Whether the PSN OAuth redirect works with `ASWebAuthenticationSession` (it uses an https redirect, not a custom scheme). | PSN login on iOS. |

## 7. Open decisions for the owner

1. **Frontend:** Qt or native. HANDOVER §4 defers this to after the iOS spike. A native
   frontend removes Qt, libplacebo, Vulkan, MoltenVK and SDL2 in one move, and serves macOS
   and iOS with one codebase.
2. **Order of replacement.** One possible order, from cheapest to hardest:
   SDL2 controllers → GameController; FFmpeg → VideoToolbox; libplacebo → Metal or
   `AVSampleBufferDisplayLayer`; SDL2 audio → AVAudioEngine; OpenSSL → CommonCrypto plus
   secp256k1 (expected to be easy, §4.1).
3. ~~Remote play over the internet~~: **decided 2026-12-03, dropped** (§4.2).
4. **Keep `lib/` in C?** Recommended: yes. It is portable, tested (125 runs), and native
   code can call it directly. Replace what is around it, not the protocol.
