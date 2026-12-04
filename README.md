
![chiaki-ng Logo](assets/official-artwork/Chiaki-ng%20logo%20color.png)

# [chiaki-ng](https://chiaki-ng.github.io/chiaki-ng/)

An open source PlayStation remote play project serving as the next-generation of Chiaki with improvements and ongoing support now that the original Chiaki project is in maintenance mode only. [Click here to see the accompanying site for documentation, updates and more](https://chiaki-ng.github.io/chiaki-ng/).

## This fork
This is a private fork for macOS on Apple Silicon. The app is `ChiakiMac.app`, in SwiftUI.

- Build `lib/`, `cli/` and the app, then run the tests: `scripts/build-macos.sh -b build`.
- Show the options and the Homebrew prerequisites: `scripts/build-macos.sh -h`.
- Start the app on a test settings domain:
  ```sh
  CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<name> \
    build/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac
  ```

`AGENTS.md` and `docs/ARCHITECTURE.md` give the details.

## Discord
[chiaki-ng community Discord](https://discord.gg/tAMbRuwXDH)

## Official downloads
Only download chiaki-ng from these sources:

- [GitHub Releases](https://github.com/chiaki-ng/chiaki-ng/releases)
- [Flathub](https://flathub.org/apps/io.github.streetpea.Chiaki4deck)
- winget: `winget install --id=StreetPea.chiaki-ng -e`
- Homebrew: `brew install --cask streetpea/streetpea/chiaki-ng`

Other websites offering chiaki-ng downloads, such as chiaki-ng.com, are not run by this project, and we can't vouch for the files they serve.

## Disclaimer
This project is not endorsed or certified by Sony Interactive Entertainment LLC.

Chiaki is a Free and Open Source Software Client for PlayStation 4 and PlayStation 5 Remote Play
for Linux, FreeBSD, OpenBSD, Android, macOS, Windows, Nintendo Switch and potentially even more platforms.
