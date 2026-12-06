# Tetsu release: owner acceptance checklist

Run after all tasks are merged into `plan/distribution`. Mark each line `[x]` or write the problem.

## 1. The renamed app (your Mac, developer build)

- [ ] 1.1 The app is called Tetsu in the Dock, the menu bar and Finder. It has the new icon.
- [ ] 1.2 Settings > Config > "About Tetsu" shows the version, the copyright, the chiaki-ng credit, the AGPL text and the source link.
- [ ] 1.3 Your paired PS5 and your settings are still there (DEC-706).
- [ ] 1.4 Stream for 5 minutes with the DualSense: video, sound, haptics, mic.

## 2. The release DMG (notarized)

- [ ] 2.1 On a Mac user account without Homebrew (or another Mac): open the DMG, drag Tetsu to Applications, open it. No "damaged" or "unidentified developer" warning.
- [ ] 2.2 macOS asks for Local Network (and Microphone on the first mic use). Allow both.
- [ ] 2.3 `spctl -a -vv /Applications/Tetsu.app` says `accepted` and `source=Notarized Developer ID`.
- [ ] 2.4 Pair and stream. The microphone works (hardened runtime, RSK-701).

## 3. The iPad

- [ ] 3.1 The ad-hoc `.ipa` installs on your registered iPad. The app is called Tetsu, with the icon.
- [ ] 3.2 Pair the PS5 again (new bundle ID, DEC-705). Stream with the DualSense.
- [ ] 3.3 Optional: install the unsigned `.ipa` with AltStore or SideStore on a second Apple ID.

## 4. Publish

- [ ] 4.1 `README.md` reads well. The credits and the licence are correct.
- [ ] 4.2 Make the repository public. Tag `v<version>`. Make the GitHub Release with the DMG, the `.ipa` files and their SHA-256.
- [ ] 4.3 Download the DMG from the Release page on another Mac. It opens with no warning.
