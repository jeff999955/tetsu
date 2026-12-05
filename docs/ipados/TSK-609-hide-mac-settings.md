# Task TSK-609: hide the settings that do nothing on the iPad

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) (§5 is the
contract, §7a DEC-604 is the decision) first.

| | |
|---|---|
| Branch | `ipados/hide-settings`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsF3` |
| Owns (edit only these) | `macos/Sources/SettingsUI/VideoTab.swift` |
| Must not edit | Everything else |
| Runs in parallel with | Nothing |

## 1. Why: the problem

The iOS stream view always fills the screen and has no cursor; `CAMetalLayer` has no
`displaySyncEnabled` on iOS (task TSK-603). So three rows of the Video tab do nothing on the iPad:
"Toggle Fullscreen on Double-click", "Hide Cursor during Stream" and "Vertical Sync". The
owner decided to hide them on the iPad (DEC-604).

## 2. What to do

1. In `VideoTab.swift`, show the first `Section` (the three rows) only on macOS, with
   `#if os(macOS)` (one commit). The macOS view must stay the same. The "Metal Renderer
   Settings" section stays on both. Do not change the settings keys or their values.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsF3` builds. `chiaki-unit` is flaky on this Mac (two
  takion tests, handover OPN-606): report its line as it is. Run
  `build-wsF3/macos/chiaki-macos-tests macos/Tests/Fixtures`: `103 of 103 macOS tests passed`,
  `7 tests skipped on macOS`.
- Simulator: `scripts/build-ipados.sh -s -b build-wsF3-sim -u chiaki-wsF3` (create the
  Simulator, delete it at the end): `116 of 116`, 5 skipped; `100 of 100 iPadOS tests
  passed`, `10 tests skipped on iPadOS`.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsF3-ios` builds.
- `git diff plan/ipados -- macos/Sources/SettingsUI/VideoTab.swift` shows only the `#if`
  lines added around the section.

## Not your check

- The Video tab on the iPad. The owner checks it.
