# Handover: chiaki-ng for Apple devices

Written 2026-12-03 for the agent that does the work. Nothing is built yet in the Apple fork.
This file holds the overview, the owner's settled decisions, and the ordered instructions.

Upstream pin: `streetpea/chiaki-ng` at commit `43728af`, 2026-11-03, version 1.10.1.

## 1. The owner's intention

The owner plays on a PS5. The owner uses a MacBook, an iPhone and an iPad. The owner wants
one Remote Play client that works on these three devices. The owner does not publish the
fork and does not distribute binaries. The fork is private and personal.

## 2. What chiaki-ng is

chiaki-ng is an open-source PlayStation Remote Play client. It supports five platforms
today: Linux, Windows, macOS, Android and the Nintendo Switch. It has a Steam Deck mode and
a Raspberry Pi decoder.

The code has two large parts. `lib/` is the protocol core in plain C. `gui/` is a Qt 6
QML/Quick desktop application with a libplacebo video renderer. The other directories hold
one platform each.

Line counts are measured at the pin. They count `.c .h .cpp .hpp .m .kt .swift` only.

| Path | Lines | What it is | Fate |
|---|---|---|---|
| `lib/` | 31,832 | Session, protocol, crypto, FEC, audio and video framing. Plain C. | Keep. This is the asset. |
| `gui/` | 24,744 | Qt 6 QML desktop app and the libplacebo renderer. C++. | Keep for macOS. |
| `test/` | 2,891 | Unit tests over `lib/`. | Keep. This is the baseline oracle. |
| `cli/` | 399 | Headless client. | Keep. It is cheap and it helps tests. |
| `android/` | 7,087 | Kotlin Android app. | Remove. |
| `switch/` | 4,083 | Nintendo Switch frontend (Borealis). | Remove. |
| `setsu/` | 1,148 | Linux touchpad input over udev and evdev. | Remove. |
| `steamdeck_native/` | 1,006 | Steam Deck gyro and haptics over HIDAPI and FFTW3. | Remove. |

**The removal is cheap.** Every non-Apple platform is isolated two ways. Each one has its own
top-level directory. Each one is behind a CMake option in the root `CMakeLists.txt`:
`CHIAKI_ENABLE_ANDROID`, `CHIAKI_ENABLE_BOREALIS`, `CHIAKI_ENABLE_SETSU`,
`CHIAKI_ENABLE_STEAMDECK_NATIVE` and `CHIAKI_ENABLE_PI_DECODER`. Thus the work is a deletion
of directories and option plumbing. It is not surgery inside shared files.

Upstream holds only three Apple files today: `gui/src/macMicPermission.m`,
`scripts/macos/dmg-background.swift` and `scripts/macos/QtWebEngineProcess.entitlements`.
The fork starts with almost no Apple-native code.

### Dependencies that the kept code needs

- Qt 6. Required components: `Core Gui Concurrent Svg Qml Quick Widgets`. Also `GuiPrivate`
  if Qt is 6.10 or newer. Optional: `WebEngineQuick` for the PSN login view, and `DBus`.
- libplacebo 7.349.0 or newer. Required when the GUI is on. It renders the video.
- SDL2. Required when the GUI is on. It reads the gamepad.
- FFmpeg: `avcodec`, `avutil`, `avformat`. It decodes the video.
- OpenSSL (or mbedtls), opus, speexdsp, jerasure, nanopb, json-c, miniupnpc, protobuf, lcms,
  libevent, and curl built with WebSocket support.

## 3. Licence

chiaki-ng is AGPL-3.0-only with an OpenSSL exception. The SPDX tag
`LicenseRef-AGPL-3.0-only-OpenSSL` is on 51 files in `lib/` and `gui/`. The fork inherits
this licence. The owner cannot change it, because the copyright belongs to the upstream
authors.

The licence puts no duty on the owner here, because the owner does not distribute the fork.
One fact remains: if the owner ever gives a binary to another person, the owner must offer
the source with it.

Do not plan around app store rules or distribution channels. They are not in scope, and
they change with time and with region.

## 4. Settled decisions

The agent must not reopen these.

| Topic | Decision |
|---|---|
| Targets | macOS, iOS and iPadOS. No tvOS. No visionOS. |
| Distribution | None. Personal builds on the owner's own devices only. No App Store. |
| Order | macOS ships first. The handheld work starts after that. |
| iOS frontend | Deferred. The owner decides between a Qt port and a native SwiftUI frontend after macOS ships. Do not choose it now. |
| macOS frontend | Keep the Qt 6 QML app. Do not rewrite it. |
| Repository | Private fork. It already exists. |
| Upstream | **Hard fork.** The fork branches away from `streetpea/chiaki-ng` and does not rebase onto it. The owner accepts every future PS5 firmware change as his own work. |
| Architecture | Apple Silicon. The owner has no Intel Mac. |
| Network scope | Home network only. Remote play over the internet (PSN hole punching, RUDP, PSN auto-registration) is dropped. Anyone playing from outside reaches the PS5 over their own VPN (for example Tailscale) with a manual host address. (2026-12-03) |
| Minimum macOS | macOS 27.0, fixed. Compatibility with older macOS is not a goal for now. (2026-12-03) |
| Dependencies | No vcpkg. The fork builds its own pinned libraries from source. Qt comes from Qt's official binaries or a self-built Qt, supplied by the developer. (2026-12-03) |

## 5. Instructions

Do the steps in order. Each step has an acceptance check. Do not start a step until the
check of the step before it passes.

### Step 1. Pin and baseline

1. Record the upstream commit that the fork starts from.
2. Build the fork **unchanged** on macOS arm64.
3. Run `test/`.
4. Write every result into `docs/BASELINE.md`. List every test that **already fails**.

Acceptance: `docs/BASELINE.md` holds the commit, the dependency versions, and a pass/fail
table.

**This step is the most valuable one.** Without the baseline, every later failure looks like
a new bug, and the agent will triage upstream's own faults as its own.

### Step 2. Remove the non-Apple code

1. Delete `android/`, `switch/`, `setsu/` and `steamdeck_native/`.
2. Remove these CMake options and their `find` modules: `CHIAKI_ENABLE_ANDROID`,
   `CHIAKI_ENABLE_BOREALIS`, `CHIAKI_ENABLE_SETSU`, `CHIAKI_ENABLE_STEAMDECK_NATIVE`,
   `CHIAKI_ENABLE_PI_DECODER`.
3. Remove the CI workflows for Linux, Windows, Android and the Switch.
4. Change the CPack description. It claims Linux and Windows today.
5. Do not change one line in `lib/` in this step.

Acceptance: the test results are identical to `docs/BASELINE.md`. A changed result in this
step means the deletion took something that the core needs.

The fork is a hard fork, thus no rebase cost exists. The agent can therefore go further than
a directory deletion. After the acceptance check passes, the agent can also remove the Linux
and Windows branches inside shared files, and the mbedtls path, because the fork keeps
OpenSSL. Do this as a second commit, and run the tests again after it.

### Step 3. Fix the dependency set

Upstream bundles Homebrew's libraries. Thus the root `CMakeLists.txt` forces
`CMAKE_OSX_DEPLOYMENT_TARGET` to the **build machine's** macOS major version on arm64. The
app then cannot run on an older macOS than the machine that built it.

1. Replace the Homebrew bundle with a pinned dependency set that the fork builds itself
   (owner decision, 2026-12-03: **no vcpkg**; `vcpkg.json` is removed). Every library is
   built from source at a pinned version, for a target the build chooses: macOS now,
   iOS later. Pure-CMake libraries can come through CMake itself (`FetchContent` or
   CPM.cmake); the others (FFmpeg, libplacebo, MoltenVK and the autotools ones) come
   through a build script or `ExternalProject`. **Qt is not built by the fork:** the
   developer supplies it, either Qt's official binaries (for example through
   `aqtinstall`) or a self-built Qt, and points `CMAKE_PREFIX_PATH` at it.
2. Set one fixed deployment target. Do not read it from `sw_vers`. (Owner decision,
   2026-12-03: **macOS 27.0**.)
3. Raise `CMAKE_CXX_STANDARD` from 11 to 17 or 20.

Status (owner decision, 2026-12-03): **items 2 and 3 are done; the rest of item 1 is
deferred to Step 5.** With macOS 27 as the minimum, Homebrew's libraries serve the macOS
build. opus 1.6.1 and libevent 2.1.13 already come from `cmake/Dependencies.cmake`
(CPM.cmake, pinned archives with SHA-256). The other libraries move there when the iOS
build needs them: json-c, miniupnpc, SDL2, lcms2, FFmpeg, libplacebo, MoltenVK, speexdsp,
OpenSSL, and the Homebrew libraries the bundled curl links (libidn2, nghttp2, libpsl,
libssh2).

Acceptance (now): the tests match `docs/BASELINE.md`. Met: 125 of 125. (The original
check, "the app runs on an older macOS than the build machine", was dropped with the
macOS 27 decision.)

**Finish item 1 before any iOS work.** Homebrew cannot supply libraries for iOS.

### Step 4. Harden macOS

Owner decision, 2026-12-03: **no signing** in this step. The app runs unsigned from the
build tree.

1. Keep the microphone permission path (`gui/src/macMicPermission.m`).
2. Test a controller over SDL2.
3. Test the PSN login path.

Acceptance: **the app can be invoked through the terminal.** That is,
`build/gui/chiaki.app/Contents/MacOS/chiaki`, unsigned and straight from the build tree,
starts and works from a terminal command.

Status (2026-12-03): **met.** Tested by the owner on the unsigned build-tree app:

| Check | Result |
|---|---|
| Starts from the terminal | Works |
| PSN login (external browser; macOS skips the WebEngine view by default) | Works: "PSN Remote Connection Tokens Generated" |
| Stream to the owner's PS5 | Works |
| Controller over SDL2 | Works |
| Audio | Works |
| Microphone | Not tested. The owner does not use it. `macMicPermission.m` is kept. |

### Step 5. iOS spike

Start this step only after Step 4 passes.

1. Finish Step 3 item 1: build every library for iOS from pinned sources.
2. Compile `lib/` for `arm64-ios`.
3. Connect one session from a real device.
4. Do no UI work.

Acceptance: the iPhone connects to the PS5 and receives video frames.

Report the result to the owner. The owner then decides the frontend question from Section 4.

## 6. Notes to verify

The agent must check these before it trusts them. They come from a read of the source, not
from a build.

| Item | Why it matters |
|---|---|
| `CHIAKI_ENABLE_STEAMDECK_NATIVE` defaults to **ON**. It fails configuration when HIDAPI or FFTW3 are absent. | A stock macOS configure may need two dependencies that the fork then deletes. |
| `CHIAKI_ENABLE_SETSU` turns itself off when SDL2 is 2.0.14 or newer. | It is probably inert on macOS already. Confirm it. |
| curl must have experimental WebSocket support. | The bundled `third-party/curl` submodule (8.11.1) is built with WebSockets; keep it. |
| libplacebo uses Vulkan. On Apple it runs through MoltenVK. | Confirm that it builds and renders on arm64 macOS. It decides whether the renderer transfers to iOS. |
| `WebEngineQuick` does not exist on iOS. | PSN login needs another path on the handhelds. This is input to the deferred frontend decision. |
| Code signing for the owner's own iPhone and iPad. | Step 5 needs a signed build on real hardware. Check the current signing options and certificate lifetimes before the spike starts, because they decide how often the owner must re-install the app. |

## 7. Consequences of the hard fork

The owner settled this: the fork branches away and does not track upstream. Three things
follow, and the agent must respect them.

1. **No `UPSTREAM.md` ledger is needed.** The pin in this file is a starting point, not a
   merge base.
2. **`docs/BASELINE.md` from Step 1 matters more, not less.** After the fork diverges, no
   upstream exists to compare against. The baseline is then the only record of what worked
   before the owner's own changes.
3. **The fork owns the protocol.** Sony changes PS5 firmware and breaks Remote Play clients
   from time to time. Upstream fixes those breaks. This fork will not receive those fixes.
   The agent must note this risk to the owner once, and then continue.
