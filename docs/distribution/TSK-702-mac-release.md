# TSK-702: Mac release build

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `distribution/mac-release`, from `plan/distribution` (after TSK-701 is merged) |
| Worktree | `../chiaki-ng-TSK-702` |
| Owns (edit only these) | `CMakeLists.txt` (root), `cmake/**`, `scripts/release-macos.sh` (new), `scripts/macos-dmg.sh`, `scripts/macos-keychain.sh`, `scripts/macos/**`, `LICENSES/**` |
| Must not edit | `macos/**`, `ipados/**`, `lib/**`, `scripts/build-*.sh`, `README.md`, `docs/**` |
| Runs in parallel with | TSK-703, TSK-704 |
| Base test counts | the counts after TSK-701 (the coordinator gives them) |

## 1. Why: the problem

The owner gives a notarized DMG to other people (DEC-704). Today:
- `Tetsu.app` links `/opt/homebrew/opt/openssl@3/lib/libcrypto.3.dylib` and
  `/opt/homebrew/opt/speexdsp/lib/libspeexdsp.1.dylib`. Other Macs have no Homebrew. The app does not start there.
- The app is ad-hoc signed by the linker. Notarization needs a Developer ID signature, the
  hardened runtime and a secure timestamp.
- The hardened runtime blocks the microphone unless the app has the entitlement
  `com.apple.security.device.audio-input` (RSK-701).
- `scripts/macos-dmg.sh` and `scripts/macos-keychain.sh` are upstream CI scripts for `chiaki-ng.app`.

## 2. What to do

One commit per step.

**Step 1. No Homebrew libraries in the app.** Choose one way and say why in the report:
- **Static (preferred):** link OpenSSL's `libcrypto.a` and a static speexdsp into the Mac build.
  The iOS build already builds the pinned speexdsp in `cmake/Dependencies.cmake`; you may use it on
  the Mac too. Put any switch in the root `CMakeLists.txt` or `cmake/`, or pass it from
  `scripts/release-macos.sh` (for example `-DOPENSSL_USE_STATIC_LIBS=TRUE`).
- **Bundled:** copy the dylibs into `Tetsu.app/Contents/Frameworks/` and rewrite the install
  names with `install_name_tool`, in `scripts/release-macos.sh` only.

The normal developer build (`scripts/build-macos.sh`) may stay on Homebrew dylibs.
If you need a change in `lib/CMakeLists.txt` or `macos/CMakeLists.txt`, stop and report.

**Step 2. Licences.** Put the licence texts of every library inside the app into `LICENSES/`:
OpenSSL (Apache-2.0), opus (BSD-3-Clause), speexdsp (BSD-3-Clause), and any other you find.
The release script copies `LICENSES/` and `COPYING` into `Tetsu.app/Contents/Resources/Licenses/`.

**Step 3. Entitlements.** Add `scripts/macos/Tetsu.entitlements` with
`com.apple.security.device.audio-input` = true. Add nothing else unless a check proves it is needed. Say why for each key.

**Step 4. `scripts/release-macos.sh` (CON-706).**
1. Refuse to run if `git status --porcelain` is not empty.
2. Make a fresh build in `build-release` with the Step 1 settings. Run the tests. Stop if a count differs.
3. Write the commit (`git rev-parse HEAD`) into `Info.plist` as `TetsuSourceCommit`. Copy the licences.
4. Sign every nested code item, then the app: `codesign --force --options runtime --timestamp
   --entitlements scripts/macos/Tetsu.entitlements -s "$TETSU_SIGN_IDENTITY"`.
   Without `TETSU_SIGN_IDENTITY`, sign ad-hoc (`-s -`, no `--timestamp`) and print that the build is for testing only.
5. With `TETSU_NOTARY_PROFILE`: zip the app (`ditto -c -k --keepParent`), `xcrun notarytool submit
   --keychain-profile "$TETSU_NOTARY_PROFILE" --wait`, then `xcrun stapler staple Tetsu.app`.
6. Make `Tetsu-<version>.dmg` with `scripts/macos-dmg.sh`. Sign the DMG. With the profile,
   notarize and staple the DMG too.
7. Print the paths and the SHA-256 of the DMG.

**Step 5. Clean up the old scripts.** Change `scripts/macos-dmg.sh` and `scripts/macos/dmg-*` from
`chiaki-ng` to Tetsu (the volume name, the default label). Delete `scripts/macos-keychain.sh`:
it needs a CI runner (`RUNNER_TEMP`) that the fork does not have. Check first with `git grep macos-keychain`.

## 3. Expected result

1. `scripts/build-macos.sh -b build-TSK-702` gives the base counts.
2. `scripts/release-macos.sh` with no secrets ends with no error. Paste its last 10 lines.
3. `otool -L build-release/macos/Tetsu.app/Contents/MacOS/Tetsu | grep -c /opt/homebrew` prints `0`.
   Also check every file under `Contents/Frameworks/`, if there is one.
4. `codesign --verify --deep --strict --verbose=2 build-release/macos/Tetsu.app` says `valid on disk`.
5. `codesign -d --entitlements - build-release/macos/Tetsu.app` shows `com.apple.security.device.audio-input`.
6. `plutil -p build-release/macos/Tetsu.app/Contents/Info.plist | grep TetsuSourceCommit` shows the HEAD hash.
7. `ls build-release/macos/Tetsu.app/Contents/Resources/Licenses/` lists every licence.
8. `hdiutil attach` the DMG: it holds `Tetsu.app` and an `Applications` link. Detach it.
9. With one uncommitted change, the script refuses to run.
10. `git diff --name-only plan/distribution...HEAD` lists only paths in the Owns row.

## 4. Not your check

- A real Developer ID signature and notarization (owner, with the secrets).
- `spctl -a -vv` on the notarized app, and a start on a Mac without Homebrew (owner, CHECKLIST 2).
- The microphone under the hardened runtime (owner, CHECKLIST 2.4).
