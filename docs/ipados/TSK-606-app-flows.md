# Task TSK-606: iPad app flows

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) (§5 is the
contract) first.

| | |
|---|---|
| Branch | `ipados/app-flows`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsH` |
| Owns (edit only these) | `macos/Sources/AppPad/**`, `macos/Sources/Platform/iOS/Hosts/**` (new), `ipados/Info.plist.in`, `scripts/build-ipados.sh`, the iOS branches (`#if os(iOS)` / `#else` of `#if os(macOS)`) in `macos/Sources/Hosts/**`, `macos/Sources/SettingsUI/**`, `macos/Sources/Session/StreamOverlays.swift` and `macos/Sources/Session/StreamRootView.swift`, `macos/Tests/Pad/PadTests.swift` |
| Must not edit | macOS branches and shared code paths outside the iOS branches, `macos/Sources/Platform/macOS/**`, `macos/Sources/Platform/iOS/Stream/**` (TSK-603), `Input/GameController/**` (TSK-604), `Session/AVAudio/**` (TSK-605), `Contracts.swift`, `lib/**` |
| Runs in parallel with | TSK-603, TSK-604, TSK-605 |

## 1. Why: the problem

`ChiakiPad.app` shows the hosts view, but on the iPad the owner cannot yet: find the PS5
(broadcast is blocked, README CON-606), import the Mac's profile, register, open settings, or
use the stream menu's quit dialog. TSK-602 left log-only stand-ins (README CON-604). The owner wants no
new UI design (PLAN §4): reuse the existing views; make them work.

## 2. What to do

Make one commit per step.

1. **Unicast discovery (CON-606).** On iOS, the discovery service sends no broadcast. It sends a
   probe to each manual host's address every few seconds (`lib/` supports a send host:
   see `chiaki_discovery_service_init` options in `Hosts/DiscoveryService.swift`). Manual
   hosts then show their state (ready, standby) and wake works. On macOS nothing changes.
2. **Profile import (CON-607).** On iOS, "Import" in the Config tab opens a `.fileImporter` for
   `.propertyList` and calls the shared `SettingsTransfer.read` and `importProfile`. Also
   import a `.plist` that the owner drops into Documents (`UIFileSharingEnabled`), once,
   on launch, then delete it (it holds keys). After the import, a registered PS5 with a
   manual address can stream. Export on iOS: `.fileExporter`.
3. **Registration.** On iOS, registration sends to the address the owner enters (no
   broadcast). Hide the broadcast choice. PSN login stays hidden (remote play is gone).
4. **App shell.** `ChiakiPadApp`, `PadAppModel`, `PadRootView`:
   - `openSettings()` shows the existing settings tabs in a sheet;
   - the quit dialog (`Session.QuitAlert`) as a SwiftUI `.confirmationDialog` on iOS;
   - landscape only (the Simulator showed portrait: fix `ipados/Info.plist.in`,
     `UISupportedInterfaceOrientations~ipad`);
   - **background:** when the scene goes to the background, stop the stream cleanly
     (`endStream(sleep: false)`); nothing reconnects by itself;
   - keep the screen awake while a stream runs (`isIdleTimerDisabled`).
5. **Build script: a new iPad.** Add `-d <device id or name>` to `scripts/build-ipados.sh`:
   with a team, the first build for that device uses `xcodebuild -scheme ChiakiPad
   -destination id=<id> -allowProvisioningDeviceRegistration`, which registers the device
   with a free team (the owner hit "Your team has no devices"). Document it in the usage text.
6. **Tests.** In `PadTests.swift`: the unicast probe list from the manual hosts; the
   Documents import deletes the file after a good import and keeps it after a bad one; the
   background stop calls `endStream`.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsH`: `121 of 121`, `N of N macOS tests passed`
  (85 + your tests that run on the Mac; state N). The Mac app behaves as before.
- Simulator: `scripts/build-ipados.sh -s -b build-wsH-sim -u <your simulator>`:
  app tests `N of N iPadOS tests passed` (state N and skips).
- Device (unsigned): `scripts/build-ipados.sh -b build-wsH-ios` builds.
- `ChiakiPad.app` in the Simulator: landscape; the settings sheet opens; a manual host can
  be added. Use a fake address (for example `192.0.2.1`); never register or wake the PS5.

Not your check: discovery, import and a stream on the iPad (the owner).
