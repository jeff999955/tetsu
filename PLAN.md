# Plan: chiaki-ng for Apple devices

Written 2026-12-03. Updated 2026-12-04: the finished steps are removed. Their record is in
the git history, `docs/BASELINE.md` and `docs/remove-remote-play/`.
This file holds the owner's intention, the settled decisions and the open steps.

Upstream pin: `streetpea/chiaki-ng` at commit `43728af`, 2026-11-03, version 1.10.1.

## 1. The owner's intention

The owner plays on a PS5. The owner uses a MacBook, an iPhone and an iPad. The owner wants
one Remote Play client that works on these three devices.

Changed 2026-12-05 (DEC-702): the owner gives the app to other people as open source,
by sideloading. No App Store. Step 7 holds the open points.

## 2. What the fork holds

| Path | What it is |
|---|---|
| `lib/` | The protocol core in plain C. |
| `test/` | Unit tests over `lib/`: 121 of 121. |
| `cli/` | Headless client. |
| `macos/` | The SwiftUI app `Tetsu.app` (Mac and iPad), its Metal renderer and its tests. |

The macOS build uses Homebrew's libraries (OpenSSL, SDL2, speexdsp). opus comes from `cmake/Dependencies.cmake`
(CPM.cmake, pinned archives with SHA-256). `docs/ARCHITECTURE.md` describes the code.

## 3. Licence

chiaki-ng is AGPL-3.0-only with an OpenSSL exception. The SPDX tag
`LicenseRef-AGPL-3.0-only-OpenSSL` is on 51 files in `lib/` and `gui/`. The fork inherits
this licence. The owner cannot change it, because the copyright belongs to the upstream
authors.

Since DEC-701 the owner distributes binaries. Then the licence applies in full:
every person who gets the app must also get the complete source, under the AGPL.
AGPL allows a price. It does not allow extra restrictions on the users (AGPL §10).
Sideloading (DEC-702) avoids the conflict between Apple's App Store terms and AGPL §10.

### 3.1 Why Tetsu stays AGPL-3.0 (read this before trying to drop AGPL)

Checked 2026-12-06 (DEC-801) when the owner considered replacing `lib/` clean-room:

1. **Deleting `lib/` does not remove AGPL from `macos/`.** `macos/Sources/` (`StreamSession`,
   `Microphone`, `DiscoveryService`, `HostsModel`, `Regist`, `PSNLogin`, `SettingsStore`,
   `SettingsUI`) is a direct Swift port of `gui/src/*.cpp` and `gui/src/qml/*.qml`
   (`AGPL-3.0-only`). `macos/RenderMetal/` ports shaders and colour rules from `libplacebo`
   (`LGPL-2.1-or-later`, linked statically; see `LICENSES/README.txt`). Dropping AGPL means
   throwing away the whole repository (~35,000 lines and 260 passing tests) and starting in an
   empty folder.
2. **`lib/` is not three HTTP calls.** Discovery, `/rgst` and `/init` are under 15% of `lib/`.
   The rest (~17,000 lines) is `rpcrypt.c` (2,000 lines of PS5 `aeropause` lookup tables),
   `ctrl.c` (encrypted TCP control and heartbeats), `senkusha.c` (RTT/MTU probe), `takion.c`
   (Sony's custom SCTP-like UDP transport), `ecdh.c` (`secp256k1`), `gkcrypt.c` (`AES-128-CTR`
   plus 4-byte `AES-GMAC` rotated every 45,000 positions), `streamconnection.c` (`BIG` / `BANG`
   / `STREAMINFO` Protobufs), `fec.c` (`GF(2^8)` Reed-Solomon), and `bitstream.c` (H.264/HEVC
   reference-frame repair).
3. **Wireshark cannot give a clean-room spec.** Only ciphertext crosses TCP `9295` and UDP
   `9296`. The PS5 `rpcrypt` permutation tables and `gkcrypt` key-derivation constants never
   appear on the wire; getting them clean-room requires binary reverse-engineering Sony's
   official client behind a two-person Chinese wall.
4. **Apple frameworks have three gaps here.** `NWConnection` drops unicast replies to IPv4
   broadcast probes (`255.255.255.255:9302`) and iOS blocks broadcast without Apple's
   restricted multicast entitlement; `CryptoKit` has no `secp256k1`; `CryptoKit` has no
   standalone 4-byte `AES-GMAC`.

## 4. Settled decisions

The agent must not reopen these.

| Topic | Decision |
|---|---|
| Targets | macOS, iOS and iPadOS. No tvOS. No visionOS. |
| Distribution | **Open source, by sideloading.** Mac: a download from GitHub Releases. iPad: an `.ipa` that users sign and install themselves (for example with AltStore or SideStore). No App Store, no TestFlight. Sponsors are allowed. (DEC-702, 2026-12-05; replaces DEC-701 "TestFlight and the App Store", which replaced "None".) Open: OPN-702, OPN-703, OPN-704. |
| App Store iPad app | **Tetsu Remote**, a separate product: an iPad app on the App Store that plays through the Mac relay (APS-001, owner 2026-12-09). The Mac holds the PS5 session; the iPad gets the video and the sound and sends the controller. New code in a new repository `jeff999955/tetsu-remote`, no code from chiaki-ng, so it is **MIT and free** (APS-002, APS-006). Pairing once by numeric comparison, then an encrypted link with a stored key (APS-003, APS-007). The sideloaded Tetsu for iPad stays, with direct PS5 play (APS-004). DEC-702 (no App Store) stays for the AGPL apps. Plan: `docs/app-store/`. |
| Protocol core & licence | **Stay AGPL-3.0 and keep `lib/` in C.** Do not rewrite `lib/` or `macos/` to escape AGPL (DEC-801, 2026-12-06; see §3.1 for the full cost ledger). |
| Order | macOS ships first. The handheld work starts after that. **iPadOS is the second target.** (2026-12-04) No iPhone app: the owner does not want one (2026-12-05). |
| iPadOS frontend | **SwiftUI, shared with the macOS app.** Reuse the existing views. Do not spend time on new UI design. (2026-12-04; replaces "iOS frontend: deferred".) |
| iPad hardware | M-series iPads only (iPad Pro and iPad Air with M1 or later). Minimum iPadOS 27.0. (2026-12-04) |
| iPad input | DualSense only. No on-screen controls. (2026-12-04) |
| Input and audio framework | GameController for controllers, AVAudioEngine for sound and microphone, on iPadOS first. The macOS app moves to them later, and SDL2 then leaves the build. (2026-12-04) |
| macOS frontend | **Rewrite in SwiftUI**, macOS only for now, with full parity to the Qt app. The Qt app stays and builds until the owner accepts the parity check; then `gui/` and Qt are deleted. (2026-12-04; replaces "Keep the Qt 6 QML app. Do not rewrite it.") Plan: `docs/native-macos-ui/`. 2026-12-04: PARITY.md passes; delete `gui/` and Qt now (Step 4b, plan `docs/remove-qt/`). |
| Video | Replace FFmpeg, libplacebo, Vulkan and MoltenVK with a direct VideoToolbox decoder and a Metal renderer, now, on macOS (Step 4c, plan `docs/native-video/`). (2026-12-04, later the same day; replaces "keep FFmpeg and libplacebo; VideoToolbox + Metal waits for the iOS work".) |
| Repository | Private fork. It already exists. Public source for each release: open (OPN-703). |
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

Dropped (owner, 2026-12-05): no iPhone app.

### Step 7. Distribution

Owner decision DEC-702, 2026-12-05: open source, by sideloading (see §4). It replaces DEC-701
(TestFlight and the App Store). Plan number 7. No plan folder yet. Resolve these open points before any work:

| ID | Open point |
|---|---|
| OPN-701 | **Closed by DEC-702 (no App Store).** Was: **Licence and App Store.** Apple's terms add use restrictions; AGPL §10 forbids them. Any chiaki-ng copyright holder can ask Apple to remove the app (VLC 2011). The owner cannot relicense. Ways out: written permission from all upstream copyright holders, or a direct notarized Mac download instead. TestFlight has the same terms. |
| OPN-702 | **Closed by DEC-703 (2026-12-05): the app name is "Tetsu".** No Remote Play app or large GitHub project uses it. Renaming `ChiakiMac.app`, the bundle IDs and the settings suite is a Step 7 task. Was: **Name and trademarks.** The name, icon and README must not use "PlayStation", "PS5", "DualSense" or "Remote Play" as a brand. Pick a new app name. |
| OPN-703 | **History check done (2026-12-05):** gitleaks found only public upstream values; the owner accepts the personal data in the history (email, name, LAN IP, paths) as is. Still open: make the repo public. Was: **Source for users.** Each release needs public source of that exact build: a public repo or a public mirror with release tags. Check the git history for secrets and personal data first. |
| OPN-704 | **Closed by DEC-704 (2026-12-05): notarized.** The owner buys the paid Apple Developer account ($99 a year). The Mac app is signed with a Developer ID and notarized. Was: **Mac signing.** Unsigned: users must allow the app in System Settings > Privacy & Security. Notarized: needs a paid Apple Developer account ($99 a year). The iPad `.ipa` needs no account from the owner; each user signs it. |

DEC-705 (2026-12-05): the bundle ID is `com.yangchetseng.tetsu`, one ID for the Mac and the iPad.
Plan: `docs/distribution/README.md`.

### Step 8. App Store iPad app (Tetsu Remote)

Owner decisions APS-001 to APS-010, 2026-12-09 (see §4). Plan 12, topic code APS: `docs/app-store/README.md`.
Status: written down, not started. It builds on the Mac relay of branch `feature/mac-relay`
(relay v1, not merged; never release v1: no pairing, no encryption, APS-029).

Acceptance: the owner pairs the iPad with the Mac once, streams the PS5 through the Mac over
Tailscale with a DualSense, and Apple accepts the app in App Review.

## 6. Notes to verify

| Item | Why it matters |
|---|---|
| Code signing for the owner's own iPhone and iPad. | Decided 2026-12-04: free Apple ID for now (7-day installs). For Mac releases, see OPN-704. |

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
