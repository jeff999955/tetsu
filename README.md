## Tetsu

A native PlayStation Remote Play client for Mac and iPad.

Tetsu lets you play the games on your PS5 from your Mac or iPad, over your home network.
It is a native SwiftUI app, built for Apple Silicon. Video is decoded with VideoToolbox and drawn
with Metal, with optional MetalFX and machine-learning upscaling. The DualSense controller works
through Apple's GameController framework, and there is a full iPad app too.

## Requirements

- A Mac with Apple Silicon and macOS 27.0 or later.
- Or an iPad with an M1 chip or later and iPadOS 27.0 or later.
- A PS5 on the same network. Outside the home, use your own VPN and add the PS5 as a manual host.
- A DualSense controller.

## Install on the Mac

1. Download `Tetsu-<version>.dmg` from [GitHub Releases](https://github.com/jeff999955/tetsu/releases).
2. Open the DMG.
3. Drag `Tetsu.app` to the `Applications` folder.
4. Start Tetsu.
5. Allow "Local Network" access when macOS asks.
6. Select your PS5 and enter the PIN that the PS5 shows.

## Install on the iPad

1. Install [AltStore](https://altstore.io) or [SideStore](https://sidestore.io) on the iPad.
2. Download `Tetsu-<version>-unsigned.ipa` from [GitHub Releases](https://github.com/jeff999955/tetsu/releases).
3. Install the `.ipa` with AltStore or SideStore. They sign it with your Apple ID.
4. Turn on Developer Mode: Settings > Privacy & Security > Developer Mode.
5. Start Tetsu. Allow "Local Network" access, then pair with the PIN.
6. Refresh the app in AltStore or SideStore every 7 days. A free Apple ID signature expires after 7 days.

The maintainer can also sign an ad-hoc `.ipa` for a small number of registered iPads.

## Build from source

You need Xcode, Homebrew and the Git submodules:

```sh
git clone --recurse-submodules https://github.com/jeff999955/tetsu.git
cd tetsu
```

- Show the options and the Homebrew prerequisites: `scripts/build-macos.sh -h`.
- Build the Mac app and run the tests: `scripts/build-macos.sh -b build`.
  The app is `build/macos/Tetsu.app`.
- Build the iPad app: `scripts/build-ipados.sh -b build-ipados`.
  The app is `build-ipados/macos/Release-iphoneos/Tetsu.app`.
  Set `CHIAKI_IOS_TEAM` to sign it for your own Apple ID. The header of the script gives the details.

[docs/RELEASING.md](docs/RELEASING.md) gives the maintainer's release steps.

## Credits

Tetsu is based on [chiaki-ng](https://github.com/chiaki-ng/chiaki-ng) by Street Pea and
[Chiaki](https://git.sr.ht/~thestr4ng3r/chiaki) by Florian Märkl and contributors.
Its protocol library (`lib/`) is their work.

## Licence

Tetsu is free software under the GNU Affero General Public License version 3 (AGPL-3.0),
with the OpenSSL exception. See [COPYING](COPYING) and [LICENSES/](LICENSES/).

Modified from chiaki-ng 1.10.1 (commit `43728af`) since 2026-12.

Copyright © 2026 Yang-Che Tseng. The source of every release is at
<https://github.com/jeff999955/tetsu>.

Tetsu is not affiliated with Sony Interactive Entertainment. "PlayStation" and "DualSense"
are trademarks of their owners.

## How it was made

Tetsu was built with Claude Code. The maintainer directed the design and tested every feature on real hardware.
