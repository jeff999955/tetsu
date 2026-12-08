# Distribution (Tetsu), plan index

Written 2026-12-05. Owner decisions: PLAN §4 "Distribution" and PLAN Step 7 (DEC-701 to DEC-705).
Plan number 7.

Status: **all tasks merged** (2026-12-06). Integration: `121 of 121`, `139 of 139 macOS tests passed`; ad-hoc `scripts/release-macos.sh` passes (0 Homebrew links, strict signature valid). Waiting for the owner: CHECKLIST.md.

The goal: anyone can download **Tetsu** for the Mac (a notarized DMG) and the iPad (an `.ipa`),
and get its full source. The app is open source under AGPL-3.0.

## Branches

- Plan branch: `plan/distribution`, from `apple-fork`. It is also the base branch of every task.
- Each task makes its own worktree and branch from it:
  ```sh
  git worktree add ../chiaki-ng-<ID> -b distribution/<task> plan/distribution
  cd ../chiaki-ng-<ID> && git submodule update --init --recursive
  ```
- The coordinator merges each task into `plan/distribution`. PR #16 goes to `apple-fork` at the end.

## 1. Rules of this plan

1. One task = one agent = one file. Read `AGENTS.md` and `docs/PROCESS.md` first.
2. **The app must keep working after every merge.** The owner can stream on the Mac and the iPad at any time.
3. **Rename only what users see** (CON-702). Internal names stay: the Swift module and test
   target names, `CHIAKI_MAC_SETTINGS_SUITE`, the settings key names, the `chiaki_*` C API, `lib/`.
4. `lib/` is not changed by this plan.
5. Agents never sign with the owner's certificate, never notarize, never push, never make a
   GitHub Release. They test with ad-hoc signing (`codesign -s -`). The owner does the real release.
6. No secret goes into the repository: no team ID, no Apple ID, no password, no notary profile.
   Scripts read them from environment variables.

## 2. What stays, what is new

| Part | Today | After this plan |
|---|---|---|
| Mac app | `ChiakiMac.app`, `com.chiaki.ChiakiMac`, no icon | `Tetsu.app`, `com.yangchetseng.tetsu`, an icon (DEC-708) |
| iPad app | `ChiakiPad.app`, `com.chiaki.ChiakiPad` | `Tetsu.app`, `com.yangchetseng.tetsu`. The owner pairs the PS5 again once. |
| Mac settings | domain `com.chiaki.ChiakiMac` | per DEC-706 |
| Version | `CHIAKI_VERSION` 1.10.1 (upstream) | per DEC-707. `lib/` keeps 1.10.1. |
| About screen | "chiaki-ng, by Street Pea … Fork of Chiaki" + AGPL text | Tetsu first, then the chiaki-ng credit, the AGPL text, the source link (CON-704) |
| Mac libraries | Homebrew OpenSSL and speexdsp, linked from `/opt/homebrew` | Inside the app (static or bundled, TSK-702). Nothing from `/opt/homebrew`. |
| Mac release | none (CI scripts from upstream) | `scripts/release-macos.sh`: build, sign, notarize, staple, DMG (TSK-702) |
| iPad release | owner builds and installs with Xcode | `scripts/release-ipados.sh`: unsigned `.ipa` for AltStore and SideStore, ad-hoc `.ipa` (TSK-703) |
| README | upstream chiaki-ng text + "This fork" | Tetsu README: install, build, credits, AGPL notice (TSK-704) |

## 3. The tasks

| Wave | Task | File | Branch | Owns |
|---|---|---|---|---|
| 1 | **TSK-701: rename to Tetsu** | [TSK-701-rename.md](TSK-701-rename.md) | `distribution/rename` | `macos/**`, `ipados/**`, `scripts/build-macos.sh`, `scripts/build-ipados.sh` |
| 2 | **TSK-702: Mac release build** | [TSK-702-mac-release.md](TSK-702-mac-release.md) | `distribution/mac-release` | `CMakeLists.txt` (root), `cmake/**`, `scripts/release-macos.sh` (new), `scripts/macos-dmg.sh`, `scripts/macos-keychain.sh`, `scripts/macos/**`, `LICENSES/**` |
| 2 | **TSK-703: iPad `.ipa`** | [TSK-703-ipad-ipa.md](TSK-703-ipad-ipa.md) | `distribution/ipad-ipa` | `scripts/release-ipados.sh` (new), `scripts/ipados/**` (new) |
| 2 | **TSK-704: README and release guide** | [TSK-704-readme.md](TSK-704-readme.md) | `distribution/readme` | `README.md`, `docs/RELEASING.md` (new) |

TSK-701 runs alone, first: every later task uses its names. TSK-702, TSK-703 and TSK-704 run in parallel.
[CHECKLIST.md](CHECKLIST.md) is the owner's acceptance test.

**The coordinator, not a task,** updates these after the merges: `AGENTS.md` (app name, launch
command, test counts), `docs/PROCESS.md`, `docs/ARCHITECTURE.md`, `PLAN.md`.

## 4. Layout after the plan

```
macos/                     the app; folder name stays (TSK-701 renames the products only)
  Info.plist.in            Tetsu, com.yangchetseng.tetsu (TSK-701)
  Resources/AppIcon/       the icon (TSK-701, from DEC-708)
ipados/Info.plist.in       Tetsu on the iPad (TSK-701)
scripts/
  build-macos.sh           prints the Tetsu.app path (TSK-701)
  build-ipados.sh          (TSK-701)
  release-macos.sh         (TSK-702, new)
  macos/Tetsu.entitlements (TSK-702, new)
  macos-dmg.sh             (TSK-702)
  release-ipados.sh        (TSK-703, new)
  ipados/                  (TSK-703, new)
LICENSES/                  AGPL + the licences of the bundled libraries (TSK-702)
README.md                  (TSK-704)
docs/RELEASING.md          the owner's release steps (TSK-704)
```

## 5. Interface contract

- **CON-701. Identity.** Product and display name `Tetsu`. Bundle ID `com.yangchetseng.tetsu` on
  both platforms (DEC-705). Outputs: `<build>/macos/Tetsu.app` (executable `Contents/MacOS/Tetsu`),
  `<build>/macos/Release-iphoneos/Tetsu.app`. The CMake target names stay (`ChiakiMac`, `ChiakiPad`);
  only `OUTPUT_NAME` and the bundle properties change. The iPad cache variable
  `CHIAKI_PAD_BUNDLE_ID` stays, with the new default.
- **CON-702. Internal names stay.** `ChiakiMacCore`, `chiaki-macos-tests`, `ChiakiMacTests`,
  `CHIAKI_MAC_SETTINGS_SUITE`, the `settings.*` key names, `chiaki_*`, `lib/`, `CHIAKI_VERSION`.
  The test settings domain stays `com.chiaki.ChiakiMac.test-<id>`.
- **CON-703. Version.** `TETSU_VERSION`, set in `macos/CMakeLists.txt` (value per DEC-707), goes
  into `CFBundleShortVersionString` and `CFBundleVersion`. Swift reads it as `LibInfo.appVersion`.
  `LibInfo.version` stays `CHIAKI_VERSION`.
- **CON-704. Legal notices in the app.** The About screen shows: "Tetsu", its version, the
  copyright line, "Based on chiaki-ng by Street Pea and Chiaki by Florian Märkl", the AGPL-3.0
  notice, the no-warranty text, and the source URL `https://github.com/jeff999955/tetsu`
  (DEC-709). Each is required (AGPL §5, §13). The same About screen exists on the iPad.
- **CON-705. Settings domain.** Per DEC-706. The iPad keeps `Bundle.main.bundleIdentifier` as its domain.
- **CON-706. Release scripts.** They read secrets only from the environment:
  `TETSU_SIGN_IDENTITY` (a "Developer ID Application" identity), `TETSU_NOTARY_PROFILE` (a
  `notarytool store-credentials` profile name), `CHIAKI_IOS_TEAM` (existing). Without them, they
  sign ad-hoc and skip notarization, and say so. They refuse a dirty git tree, and write the
  commit hash into the app's Info.plist as `TetsuSourceCommit`.

## 6. Merge order and integration checks

1. TSK-701. Then `scripts/build-macos.sh -b build-int` and `scripts/build-ipados.sh -b build-int-ios`.
   Expected: `121 of 121` and `131 of 131 macOS tests passed`, plus the tests TSK-701 adds.
2. TSK-702, TSK-703, TSK-704 in any order. After each: the same build and counts.
3. After TSK-702: `scripts/release-macos.sh` with no secrets makes an ad-hoc DMG, and
   `otool -L` on its app shows nothing under `/opt/homebrew`.
4. The coordinator updates `AGENTS.md`, `docs/PROCESS.md` (plan number 7), `docs/ARCHITECTURE.md`, `PLAN.md`.
5. The owner runs [CHECKLIST.md](CHECKLIST.md).

## 7. Owner decisions

| ID | Decision |
|---|---|
| DEC-701 | (PLAN.md) TestFlight and the App Store. Replaced by DEC-702. |
| DEC-702 | (PLAN.md) Open source, by sideloading. Mac: GitHub Releases. iPad: a user-signed `.ipa`. |
| DEC-703 | (PLAN.md) The app name is Tetsu. |
| DEC-704 | (PLAN.md) The Mac app is notarized with a paid Apple Developer account. |
| DEC-705 | The bundle ID is `com.yangchetseng.tetsu`, one ID for the Mac and the iPad (2026-12-05). The iPad app is a new app: the owner pairs the PS5 again once. |
| DEC-706 | Mac settings: the new domain is `com.yangchetseng.tetsu`. Copy `com.chiaki.ChiakiMac` once; never change the old domain (2026-12-05). |
| DEC-707 | Tetsu **1.0.1** (was 1.0.0; changed 2026-12-08: the local tag `v1.0.0` is an old chiaki-ng tag). `lib/` keeps `CHIAKI_VERSION` 1.10.1, shown in the About screen (2026-12-05). |
| DEC-708 | Icon: a metal ingot that people see as metal at once (polished iron or steel, warm light edge, dark ground). TSK-701 draws it from a committed script as a 1024x1024 PNG. The owner may replace that PNG later (2026-12-05). |
| DEC-709 | Rename the GitHub repo to `tetsu` first. Source URL: `https://github.com/jeff999955/tetsu`. Copyright name: **Yang-Che Tseng**. The owner renames the repo before the release (2026-12-05). |

## 8. Open points for the review

| ID | Question | Recommendation |
|---|---|---|
| OPN-705 | Closed by DEC-706. Was: Mac settings domain. (a) keep `com.chiaki.ChiakiMac`; (b) new domain `com.yangchetseng.tetsu` and copy the old one once, keep the old one. | (b). Users see a clean name. The copy keeps your paired PS5. The old domain stays as a backup. |
| OPN-706 | Closed by DEC-707. Was: App version. | Tetsu **1.0.0**. The About screen also shows "chiaki-ng 1.10.1" for `lib/`. |
| OPN-707 | Closed by DEC-708. Was: app icon. |
| OPN-708 | Closed by DEC-709. Was: Source URL and the name in "Copyright © 2026 <name>". AGPL §13 needs the URL in the app. | URL: `https://github.com/jeff999955/chiaki-apple`, or rename the repo to `tetsu` first. Name: the one you want public. |

## 9. Risks

| ID | Risk |
|---|---|
| RSK-701 | Hardened runtime blocks the microphone without `com.apple.security.device.audio-input`. TSK-702 adds it; the owner tests the mic (CHECKLIST 2.4). |
| RSK-702 | A missed Homebrew library makes the app crash on other Macs. TSK-702 checks with `otool -L`; the owner tests on a Mac user without Homebrew (CHECKLIST 2.1). |
| RSK-703 | New signature and bundle ID: macOS asks again for Local Network and Microphone. Expected; CHECKLIST 2.2. |
| RSK-704 | Static OpenSSL keeps Homebrew's built-in paths (OPENSSLDIR). On a Mac with Homebrew openssl@3, libcrypto may read that Mac's `openssl.cnf`. Low impact; noted by TSK-702. |
| RSK-705 | `scripts/release-ipados.sh -a` (ad-hoc) and `-m` are not tested end to end: they need the owner's team. |

## 10. IDs

| ID | Meaning |
|---|---|
| TSK-701 | Rename to Tetsu (identity, About, version, icon, Mac settings domain) |
| TSK-702 | Mac release build: no Homebrew libraries, hardened runtime, sign, notarize, DMG |
| TSK-703 | iPad `.ipa`: unsigned for AltStore and SideStore, ad-hoc for registered iPads |
| TSK-704 | README and the owner's release guide |
| CON-701 | Identity: Tetsu, `com.yangchetseng.tetsu`, output paths |
| CON-702 | Internal names stay |
| CON-703 | `TETSU_VERSION` |
| CON-704 | Legal notices in the About screen |
| CON-705 | Settings domain |
| CON-706 | Release scripts: secrets from the environment, clean tree, commit in Info.plist |
| DEC-701 – DEC-709 | §7 |
| OPN-701 – OPN-704 | PLAN.md Step 7 (all closed) |
| OPN-705 – OPN-708 | §8 |
| RSK-701 – RSK-705 | §9 |

## 11. Checks that only the owner can do

- Enrol in the Apple Developer Program, make the Developer ID certificate, store the notary profile.
- Run the real release, with the secrets.
- Everything in [CHECKLIST.md](CHECKLIST.md): other Macs, the PS5, the DualSense, the iPad.
- Make the repository public, push the tag, make the GitHub Release.
