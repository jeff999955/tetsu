# Plan: chiaki-ng for Apple devices

Written 2026-12-03. Updated 2026-12-04: the finished steps are removed. Their record is in
the git history, `docs/BASELINE.md` and `docs/remove-remote-play/`.
This file holds the owner's intention, the settled decisions and the open steps.

Upstream pin: `streetpea/chiaki-ng` at commit `43728af`, 2026-11-03, version 1.10.1.

## 1. The owner's intention

The owner plays on a PS5. The owner uses a MacBook, an iPhone and an iPad. The owner wants
one Remote Play client that works on these three devices. The owner does not publish the
fork and does not distribute binaries. The fork is private and personal.

## 2. What the fork holds

| Path | What it is |
|---|---|
| `lib/` | The protocol core in plain C. |
| `test/` | Unit tests over `lib/`: 113 of 113. |
| `cli/` | Headless client. |
| `gui/` | The Qt 6 app. It stays until the owner accepts PARITY.md (Step 4a). |
| `macos/` | The SwiftUI app `ChiakiMac.app`, its C renderer and its tests. |

The macOS build uses Homebrew's libraries. opus comes from `cmake/Dependencies.cmake`
(CPM.cmake, pinned archives with SHA-256). `docs/ARCHITECTURE.md` describes the code.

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
| iOS frontend | Deferred. The owner decides it after the SwiftUI macOS app (Step 4a). Do not choose it now. (2026-12-04: timing changed from "after macOS ships".) |
| macOS frontend | **Rewrite in SwiftUI**, macOS only for now, with full parity to the Qt app. The Qt app stays and builds until the owner accepts the parity check; then `gui/` and Qt are deleted. (2026-12-04; replaces "Keep the Qt 6 QML app. Do not rewrite it.") Plan: `docs/native-macos-ui/`. 2026-12-04: PARITY.md passes; delete `gui/` and Qt now (Step 4b, plan `docs/remove-qt/`). |
| Video | Replace FFmpeg, libplacebo, Vulkan and MoltenVK with a direct VideoToolbox decoder and a Metal renderer, now, on macOS (Step 4c, plan `docs/native-video/`). (2026-12-04, later the same day; replaces "keep FFmpeg and libplacebo; VideoToolbox + Metal waits for the iOS work".) |
| Repository | Private fork. It already exists. |
| Upstream | **Hard fork.** The fork branches away from `streetpea/chiaki-ng` and does not rebase onto it. The owner accepts every future PS5 firmware change as his own work. |
| Architecture | Apple Silicon. The owner has no Intel Mac. |
| Network scope | Home network only. Remote play over the internet (PSN hole punching, RUDP, PSN auto-registration) is dropped. Anyone playing from outside reaches the PS5 over their own VPN (for example Tailscale) with a manual host address. (2026-12-03) |
| Minimum macOS | macOS 27.0, fixed. Compatibility with older macOS is not a goal for now. (2026-12-03) |
| Dependencies | No vcpkg. The fork builds its own pinned libraries from source. Qt comes from Qt's official binaries or a self-built Qt, supplied by the developer. (2026-12-03) |

## 5. Instructions

Do the steps in order. Each step has an acceptance check. Do not start a step until the
check of the step before it passes.

Done: Step 1 (pin and baseline), Step 2 (remove the non-Apple code), Step 3 items 2 and 3
(macOS 27.0, C++ standard), Step 4 (harden macOS), and the removal of remote play.

### Step 4a. Native macOS app in SwiftUI

Owner decision, 2026-12-04: rewrite the macOS frontend in SwiftUI before the iOS spike.
The plan is `docs/native-macos-ui/README.md`.

1. Build `macos/ChiakiMac.app` beside the Qt app. Do not change `lib/` or `gui/`.
2. Copy the libplacebo renderer out of `gui/` into a Qt-free C module.
3. Reach full parity with the Qt app.

Acceptance: the owner accepts every line of `docs/native-macos-ui/PARITY.md`. Then a
later plan deletes `gui/` and Qt.

### Step 4b. Remove Qt

Owner decision, 2026-12-04. Plan: `docs/remove-qt/README.md`.

Acceptance: `gui/` is gone. The build needs no Qt. The tests pass with the same counts.

### Step 4c. Native video: VideoToolbox and Metal

Owner decision, 2026-12-04. Plan: `docs/native-video/README.md`.

1. Decode with VideoToolbox directly, without FFmpeg.
2. Render with Metal, without libplacebo, Vulkan or MoltenVK.

Acceptance: the owner streams with the new path and accepts its checklist. Then FFmpeg,
libplacebo, Vulkan and MoltenVK leave the build.

### Step 5. iOS spike

Start this step only after Step 4a passes.

1. Build every library from source at a pinned version (the deferred Step 3 item 1). Use no vcpkg.
   - Pure-CMake libraries come through `cmake/Dependencies.cmake` (CPM.cmake), as opus does.
   - The autotools libraries come through a build script or `ExternalProject`.
   - Move SDL2, speexdsp and OpenSSL. Homebrew cannot supply libraries for iOS. (After
     Step 4c, FFmpeg, libplacebo, lcms2 and MoltenVK are not needed.)
2. Compile `lib/` for `arm64-ios`.
3. Connect one session from a real device.
4. Do no UI work.

Acceptance: the iPhone connects to the PS5 and receives video frames.

Report the result to the owner. The owner then decides the frontend question from Section 4.

## 6. Notes to verify

| Item | Why it matters |
|---|---|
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
