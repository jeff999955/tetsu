# Task TSK-607: Game Mode and controller keys in the iPad plist

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) (§5 is the
contract) first.

| | |
|---|---|
| Branch | `ipados/game-mode`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsF1` |
| Owns (edit only these) | `ipados/Info.plist.in` |
| Must not edit | Everything else |
| Runs in parallel with | Nothing |

## 1. Why: the problem

The owner streamed on the iPad. The iPadOS performance HUD shows `Game Mode: Off`.
iPadOS turns on Game Mode only for an app in the games category. `ipados/Info.plist.in` has
no `LSApplicationCategoryType`. The Mac plist (`macos/Info.plist.in`) has
`public.app-category.games`. Task TSK-604 also reported that the plist declares no game controller
support (`GCSupportedGameControllers`).

## 2. What to do

1. In `ipados/Info.plist.in`, add (one commit):
   - `LSApplicationCategoryType` = `public.app-category.games`;
   - `GCSupportsGameMode` = `true`;
   - `GCSupportsControllerUserInteraction` = `true`;
   - `GCSupportedGameControllers`: an array with one dict, `ProfileName` = `ExtendedGamepad`
     (the DualSense's profile).
   Put a short XML comment above them that says why (Game Mode, task TSK-607). Check each key
   name against the iOS 27 SDK documentation or headers before you add it. Do not add a key
   that the SDK does not know; report it instead.

## 3. Expected result

- `plutil -lint` of the built `Info.plist` passes.
- Simulator: `scripts/build-ipados.sh -s -b build-wsF1-sim -u chiaki-wsF1` (create the
  Simulator `chiaki-wsF1`, an iPad, iOS 27; delete it at the end):
  `116 of 116 (100%) tests successful, 5 (4%) test skipped.`,
  `100 of 100 iPadOS tests passed`, `10 tests skipped on iPadOS`.
- Device (unsigned): `scripts/build-ipados.sh -b build-wsF1-ios` builds.
  `plutil -p build-wsF1-ios/macos/Release-iphoneos/ChiakiPad.app/Info.plist` shows the four
  keys with their values.
- ChiakiPad starts in the Simulator with no new error in its log.
- The Mac build is not affected (no shared file changes). Do not run it.

## Not your check

- Game Mode `On` in the iPad HUD. The owner checks this on the iPad.
