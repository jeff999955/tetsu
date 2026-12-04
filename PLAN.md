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
| `test/` | Unit tests over `lib/`: 121 of 121. |
| `cli/` | Headless client. |
| `macos/` | The SwiftUI app `ChiakiMac.app`, its Metal renderer and its tests. |

The macOS build uses Homebrew's libraries (OpenSSL, SDL2, speexdsp). opus comes from `cmake/Dependencies.cmake`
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
| Order | macOS ships first. The handheld work starts after that. **iPadOS is the second target. iPhone comes last.** (2026-12-04) |
| iPadOS frontend | **SwiftUI, shared with the macOS app.** Reuse the existing views. Do not spend time on new UI design. (2026-12-04; replaces "iOS frontend: deferred".) |
| iPad hardware | M-series iPads only (iPad Pro and iPad Air with M1 or later). Minimum iPadOS 27.0. (2026-12-04) |
| iPad input | DualSense only. No on-screen controls. (2026-12-04) |
| Input and audio framework | GameController for controllers, AVAudioEngine for sound and microphone, on iPadOS first. The macOS app moves to them later, and SDL2 then leaves the build. (2026-12-04) |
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
(macOS 27.0, C++ standard), Step 4 (harden macOS), the removal of remote play,
Step 4a (native macOS app in SwiftUI, `docs/native-macos-ui/`; PARITY.md passes), Step 4b (remove Qt, `docs/remove-qt/`) and Step 4c (native video: VideoToolbox and Metal,
`docs/native-video/`; the owner accepted it on 2026-12-04).

### Step 5. iPadOS app

Owner decision, 2026-12-04. Plan: `docs/ipados/README.md`.

1. Spike: build `lib/` and its libraries for iPadOS. A small app receives video frames on the
   owner's iPad.
2. Share the SwiftUI app's code between macOS and iPadOS. Add the iPad parts: a UIKit Metal
   view, GameController input, AVAudioEngine sound.
3. Move the macOS app to GameController and AVAudioEngine. Remove SDL2.

Acceptance: the owner streams from the PS5 on the iPad with a DualSense, and accepts the
plan's checklist.

### Step 6. iPhone

Start after Step 5. Mostly a layout change of the iPadOS app.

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
