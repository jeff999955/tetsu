# Releasing Tetsu

The owner's steps to make a release of Tetsu for the Mac and the iPad.
Each step is one short line. The commands use the repository at `/Users/nl/Documents/chiaki-ng`.
Replace the values in `<angle brackets>`. Do not commit them.

## 1. One time

1. Enrol in the Apple Developer Program (paid account).
2. In Xcode, open Settings > Accounts and select your team.
3. Click "Manage Certificates" and add a "Developer ID Application" certificate.
4. Show the signing identity. Copy the "Developer ID Application" line:
   ```sh
   security find-identity -v -p codesigning
   ```
5. At <https://account.apple.com>, make an app-specific password for the notary service.
6. Store the notary credentials in the keychain as the profile `tetsu-notary`:
   ```sh
   xcrun notarytool store-credentials tetsu-notary --apple-id <apple-id> --team-id <team-id>
   ```
7. Type the app-specific password when `notarytool` asks for it.
8. For the ad-hoc iPad build only: register the iPads of your testers in your developer account.

## 1a. Before the first release (one time)

1. Run `docs/distribution/CHECKLIST.md` parts 1 to 3.
2. Merge PR #16 (`plan/distribution`) into `apple-fork`.
3. Rename the repository to `tetsu`. The About screen links to `https://github.com/jeff999955/tetsu`:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && gh repo rename tetsu && \
     git remote set-url origin git@github.com:jeff999955/tetsu.git
   ```
4. Make the repository public:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && gh repo edit --visibility public --accept-visibility-change-consequences
   ```
5. Do section 2 on `apple-fork`.

## 2. Each release

1. Set the version in `TETSU_VERSION` (example: `1.0.1`):
   ```sh
   cd /Users/nl/Documents/chiaki-ng && \
     sed -i '' 's/set(TETSU_VERSION "[^"]*")/set(TETSU_VERSION "<version>")/' macos/CMakeLists.txt && \
     grep -n 'set(TETSU_VERSION' macos/CMakeLists.txt
   ```
2. Commit the version change. The release scripts refuse a dirty git tree:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && git commit -am "Tetsu <version>" && git status --short
   ```
3. Build, sign, notarize and staple the Mac DMG:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && \
     TETSU_SIGN_IDENTITY="Developer ID Application: Yang-Che Tseng (<team-id>)" \
     TETSU_NOTARY_PROFILE=tetsu-notary \
     scripts/release-macos.sh
   ```
4. Read the end of the output. Copy the path (`<dmg>` below) and the SHA-256 of `Tetsu-<version>.dmg`.
5. Build the unsigned iPad `.ipa` for AltStore and SideStore:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && scripts/release-ipados.sh
   ```
6. Copy the path (`<ipa>` below) and the SHA-256 of `Tetsu-<version>-unsigned.ipa`.
7. Optional: build the ad-hoc `.ipa` for the registered iPads:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && CHIAKI_IOS_TEAM=<team-id> scripts/release-ipados.sh -a
   ```
8. Check that Gatekeeper accepts the DMG. Expect `accepted` and `source=Notarized Developer ID`:
   ```sh
   spctl -a -vv -t open --context context:primary-signature <dmg>
   ```
   Then check the stapled ticket. Expect `The validate action worked!`:
   ```sh
   xcrun stapler validate <dmg>
   ```
9. Check the app inside the DMG the same way:
   ```sh
   hdiutil attach -nobrowse <dmg> && \
     spctl -a -vv /Volumes/Tetsu*/Tetsu.app; hdiutil detach /Volumes/Tetsu*
   ```
10. Calculate the SHA-256 of each file again, if you did not copy it:
    ```sh
    shasum -a 256 <dmg> <ipa>
    ```
11. Tag the release commit:
    ```sh
    cd /Users/nl/Documents/chiaki-ng && git tag -a v<version> -m "Tetsu <version>"
    ```
12. Push the branch and the tag:
    ```sh
    cd /Users/nl/Documents/chiaki-ng && git push origin HEAD && git push origin v<version>
    ```
13. Make the GitHub Release with the DMG and the `.ipa`. The notes get their SHA-256 lines:
    ```sh
    cd /Users/nl/Documents/chiaki-ng && gh release create v<version> \
      --repo jeff999955/tetsu --title "Tetsu <version>" \
      --notes "SHA-256:
    $(shasum -a 256 <dmg> <ipa> | sed 's|  .*/|  |')" \
      <dmg> <ipa>
    ```
14. Do not upload the ad-hoc `.ipa` to the public release. Give it only to the registered testers.

## 3. The AGPL rule

- Every release must match a public tag. The tag must point to the commit that made the files.
- The release scripts write that commit into the app's `Info.plist` as `TetsuSourceCommit`.
- Push the tag before or with the release. Keep the repository public.
- Never publish a build from a dirty tree or from a commit that is not pushed.
