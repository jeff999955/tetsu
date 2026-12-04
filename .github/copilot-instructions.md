# Copilot Instructions for chiaki-ng

This is a private fork for macOS, iOS and iPadOS. Read `AGENTS.md` first.

## Big picture
- `lib/` is the core Remote Play protocol in plain C: session, discovery, stream and control, crypto, FEC, audio and video decode hooks. Most protocol work starts here.
- `macos/` is the only app: `ChiakiMac.app`, in SwiftUI. Swift calls `chiaki-lib` through the Clang module `CChiaki` (`macos/Bridge/`).
  - `macos/Sources/App/AppModel.swift` owns the settings, the stream session and the input.
  - `macos/Sources/Session/StreamSession.swift` maps the settings and the host credentials into `ChiakiConnectInfo`, and starts the decoder, the audio and the haptics.
  - `macos/Sources/Hosts/DiscoveryService.swift` wraps the `chiaki_discovery_service_*` callbacks.
  - `macos/Render/` is the C renderer (`chiaki_render.h`).
- `cli/` is a small tool over `chiaki-lib`: `discover` and `wakeup`.
- `docs/ARCHITECTURE.md` describes all parts.

## Build and test
- Initialize the submodules first: `git submodule update --init --recursive`.
- Build with the script. Use a new build folder for each worktree:
  - `scripts/build-macos.sh -b build-<name>`: `lib/`, `cli/`, `macos/`, then the tests.
  - `scripts/build-macos.sh -l -b build-<name>`: `lib/` and the tests only.
  - `scripts/build-macos.sh -h`: all options and the Homebrew prerequisites.
- Unit tests over `lib/` are in `test/`. They build into `chiaki-unit`.
- Tests over the app code are in `macos/Tests/`. They build into `chiaki-macos-tests`.
- Start the app with a test settings domain:
  `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<name> build-<name>/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac`.

## Project-specific conventions
- Keep the init/fini pairs in C code (`*_init` / `*_fini`). Return `ChiakiErrorCode`. `lib/` stays plain C.
- Respect the compile-time feature gates in CMake and source (`CHIAKI_ENABLE_*`, `CHIAKI_LIB_ENABLE_*`).
  - Many options are tri-state (`AUTO|ON|OFF`), not booleans.
- `SettingsStore` is the only code that reads or writes `UserDefaults`. Do not hardcode defaults in session code.
- Keep the stored settings key names. Old settings files use them.
- `lib/` callbacks run on `lib/` threads. Copy the data, then send it to the main actor.
- Protobuf is generated at build time from `lib/protobuf/takion.proto`. Do not commit the generated `takion.pb.c/.h` files.

## Dependencies
- `lib/`: OpenSSL, Nanopb, Jerasure, Opus. FFmpeg for the optional decoder.
- `macos/`: FFmpeg, libplacebo on Vulkan through MoltenVK, SDL2, SpeexDSP.

## Editing boundaries
- Edit first-party code under `lib/`, `macos/`, `cli/`, `test/`, `cmake/`, `scripts/`.
- Do not make broad edits in `third-party/` unless the task needs them.
- If you change build options or dependencies, update the script and the documents in the same PR.
