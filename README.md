<p align="center">
  <img src="macos/Resources/AppIcon/AppIcon-1024.png" width="160" alt="Tetsu icon">
</p>

<h1 align="center">Tetsu</h1>

<p align="center">
  <b>Play your PS5 on your Mac and iPad. Open, adjustable, and reachable over your own VPN.</b>
</p>

<p align="center">
  <a href="https://github.com/jeff999955/tetsu/releases"><img alt="Download" src="https://img.shields.io/github/v/release/jeff999955/tetsu?label=download&color=4c8dff"></a>
  <img alt="macOS 27+" src="https://img.shields.io/badge/macOS-27%2B-222?logo=apple">
  <img alt="iPadOS 27+" src="https://img.shields.io/badge/iPadOS-27%2B-222?logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-only-222">
  <a href="COPYING"><img alt="AGPL-3.0" src="https://img.shields.io/badge/licence-AGPL--3.0-blue"></a>
</p>

<p align="center">
  <img src="docs/images/stream.jpg" width="900" alt="A game streamed from a PS5 to a Mac with Tetsu">
</p>

---

Tetsu is a remote play client written from the ground up for Apple devices. No Qt, no FFmpeg,
no Vulkan layers: just SwiftUI, VideoToolbox and Metal, so it feels like a Mac app and an iPad
app, not a port.

## Overview

| | |
|---|---|
| **What** | Stream your PS5 to a Mac or an iPad, and play with a DualSense or another controller. |
| **Where** | At home on your own network. Away from home, over your own VPN (WireGuard, Tailscale) with the console's IP address. |
| **Devices** | Apple Silicon Mac with macOS 27+. iPad with M1 or later and iPadOS 27+. |
| **Install** | Mac: a notarized DMG. iPad: an `.ipa` that you install with AltStore or SideStore. |
| **Cost** | Free. Open source under AGPL-3.0, no account other than your PSN sign-in. |
| **Not included** | No iPhone app, no App Store version, no PSN connection over the internet. |

**Contents:** [Why Tetsu](#why-tetsu) · [Get it](#get-it) · [Requirements](#requirements) ·
[FAQ](FAQ.md) · [Build from source](#build-from-source) · [Credits](#credits) · [Licence](#licence)

## Why Tetsu

### 🌐 Connect from anywhere, over your own VPN

Sony's official app finds the console only on the local network or through PSN. You cannot
type an address, so a WireGuard or Tailscale tunnel does not help.

Tetsu lets you add the console by its IP address. Connect your VPN, add the PS5's address once,
and play from anywhere your tunnel reaches.

### 🔍 Transparent

- **Open source** (AGPL-3.0). Read every line, build it yourself, or fork it.
- **Every release matches a public tag.** The app stores the exact source commit it was built from.
- **No tracking.** Tetsu talks to your PS5. The only other calls are the optional PSN sign-in
  (to read your account ID) and a daily update check that you can turn off.

### 🎛️ Yours to adjust

- 🖥️ **Resolution and bitrate**: You pick them. The app does not lower them by itself.
- ⌨️ **Keyboard and mouse** (Mac): Map each controller button to a key. Use the mouse as the touchpad.
- 🔊 **Audio buffer**: Trade latency for smoothness in 5 ms steps.
- 🔍 **Sharper picture**: Optional MetalFX and machine-learning upscaling.

### 🍎 Native and complete

- **Truly native**: SwiftUI, VideoToolbox and Metal on the Mac and the iPad. One app, both platforms.
- **Fast**: Decoding and drawing run on the GPU.
- **HDR**: HDR streams on displays that support it.
- **Full DualSense**: Haptics, adaptive triggers, touchpad, motion and the microphone.
- **Other controllers**: Xbox and any other controller that macOS and iPadOS support.
- **Wake and connect**: Turn the console on from the app, and connect as soon as it is found.

### As sharp as the console

The same frame, zoomed in: Tetsu on the left, the PS5's own screenshot on the right.

<img src="docs/images/compare-grille.jpg" alt="Car grille close-up: Tetsu next to the PS5's own screenshot">

## Get it

### Mac

1. Download `Tetsu-<version>.dmg` from [Releases](https://github.com/jeff999955/tetsu/releases).
2. Drag **Tetsu** to **Applications** and open it.
3. Allow **Local Network** access.
4. Select your console and enter the PIN it shows.

### iPad

1. Install [AltStore](https://altstore.io) or [SideStore](https://sidestore.io). Use a separate
   Apple ID for it, not your main one ([why](FAQ.md#altstore-or-sidestore-cannot-sign-in-with-my-apple-id)).
2. Download `Tetsu-<version>-unsigned.ipa` from [Releases](https://github.com/jeff999955/tetsu/releases)
   and install it with AltStore or SideStore.
3. Turn on **Settings > Privacy & Security > Developer Mode**.
4. Open Tetsu, allow **Local Network**, and pair with the PIN.

> With a free Apple ID, refresh the app in AltStore or SideStore every 7 days.

<img src="docs/images/hosts.png" alt="Tetsu's console list on the Mac">

### Requirements

- Mac with Apple Silicon, macOS 27 or later. Or an iPad with M1 or later, iPadOS 27 or later.
- A PS5 on the same network. Away from home, use your own VPN and add the console as a manual host.

### Problems?

Freezes on Wi-Fi, sound skips during a call, a console that is not found:
see the [FAQ](FAQ.md).

## Build from source

You need Xcode and Homebrew.

```sh
git clone --recurse-submodules https://github.com/jeff999955/tetsu.git
cd tetsu
scripts/build-macos.sh -h              # options and Homebrew prerequisites
scripts/build-macos.sh -b build        # Mac app + tests  -> build/macos/Tetsu.app
scripts/build-ipados.sh -b build-ipados  # iPad app -> build-ipados/macos/Release-iphoneos/Tetsu.app
```

To sign the iPad build with your own Apple ID, set `CHIAKI_IOS_TEAM`; the script header has the
details. Release steps for the maintainer: [docs/RELEASING.md](docs/RELEASING.md).

## Credits

Tetsu stands on the shoulders of [chiaki-ng](https://github.com/streetpea/chiaki-ng) by Street Pea
and [Chiaki](https://git.sr.ht/~thestr4ng3r/chiaki) by Florian Märkl and contributors. The protocol
library in `lib/` is their work. Tetsu was built with Claude Code; the maintainer directed the
design and tested every feature on real hardware.

## Licence

Free software under the GNU Affero General Public License v3 (AGPL-3.0), with the OpenSSL
exception. See [COPYING](COPYING) and [LICENSES/](LICENSES/). Modified from chiaki-ng 1.10.1
(commit `43728af`) since 2026-12. Copyright © 2026 Yang-Che Tseng. The source of every release
is at <https://github.com/jeff999955/tetsu>.

<sub>Tetsu is not affiliated with or endorsed by Sony Interactive Entertainment. "PlayStation",
"PS5" and "DualSense" are trademarks of their owners.</sub>
