# TSK-703: iPad `.ipa`

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `distribution/ipad-ipa`, from `plan/distribution` (after TSK-701 is merged) |
| Worktree | `../chiaki-ng-TSK-703` |
| Owns (edit only these) | `scripts/release-ipados.sh` (new), `scripts/ipados/**` (new) |
| Must not edit | `scripts/build-ipados.sh`, `macos/**`, `ipados/**`, everything else |
| Runs in parallel with | TSK-702, TSK-704 |
| Base test counts | the counts after TSK-701 (the coordinator gives them) |

Never run the iOS Simulator. Never install on a device.

## 1. Why: the problem

iPad users install Tetsu by sideloading (DEC-702). They need an `.ipa` file:
- **Unsigned `.ipa`** for everyone. AltStore and SideStore re-sign it with the user's Apple ID.
- **Ad-hoc `.ipa`** for up to 100 iPads that the owner registers in the owner's paid account. It runs for one year.

Today `scripts/build-ipados.sh` makes `Tetsu.app` (unsigned, or signed with `CHIAKI_IOS_TEAM`
for development). Nothing packs it as an `.ipa`.

## 2. What to do

One commit per step. Call `scripts/build-ipados.sh`; do not change it. If you need a change in
it, stop and report.

**Step 1. Unsigned `.ipa`.** `scripts/release-ipados.sh` (CON-706):
1. Refuse a dirty git tree.
2. Build unsigned in `build-release-ios` with `scripts/build-ipados.sh`.
3. Write `TetsuSourceCommit` into the app's `Info.plist`. Copy `COPYING` and `LICENSES/` into the app.
4. Make `Payload/Tetsu.app` and zip it to `Tetsu-<version>-unsigned.ipa` (`ditto -c -k --sequesterRsrc --keepParent Payload`).
5. Print the path and the SHA-256.

**Step 2. Ad-hoc `.ipa`.** Option `-a`, needs `CHIAKI_IOS_TEAM`:
1. Archive with `xcodebuild archive` from the Xcode project that `build-ipados.sh` makes.
2. Export with `xcodebuild -exportArchive` and `scripts/ipados/ExportOptions-adhoc.plist`
   (`method` = `release-testing`, or `ad-hoc` on older Xcode; `signingStyle` = `automatic`).
   Put no team ID in the plist; pass it on the command line.
3. Name it `Tetsu-<version>-adhoc.ipa`.
4. Without `CHIAKI_IOS_TEAM`, stop with a clear message.

**Step 3. Install page (optional, ad-hoc only).** Option `-m <https base URL>` writes
`manifest.plist` for an `itms-services://` install link. Write only files; publish nothing.

## 3. Expected result

1. `scripts/release-ipados.sh` with no secrets ends with no error. Paste its last 10 lines.
2. `unzip -l Tetsu-*-unsigned.ipa | head` shows `Payload/Tetsu.app/Tetsu` and `Payload/Tetsu.app/Info.plist`.
3. `plutil -p` on the `Info.plist` inside the `.ipa` shows `com.yangchetseng.tetsu` and `TetsuSourceCommit`.
4. `scripts/release-ipados.sh -a` without `CHIAKI_IOS_TEAM` stops with the message, exit code not 0.
5. With one uncommitted change, the script refuses to run.
6. `plutil -lint scripts/ipados/*.plist` says OK.
7. `git diff --name-only plan/distribution...HEAD` lists only paths in the Owns row.

## 4. Not your check

- The ad-hoc export with the owner's team, and the install on a registered iPad (owner).
- Install of the unsigned `.ipa` with AltStore or SideStore (owner, CHECKLIST 3).
