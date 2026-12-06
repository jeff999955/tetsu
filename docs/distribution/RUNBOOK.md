# Tetsu 1.0.0 release: runbook for an agent with GUI access

One document for the whole first release. Do the phases in order. Do not start a phase
until the phase before it passes. Write in ASD-STE100 when you report.

## 0. Before you start

| | |
|---|---|
| Repository | `/Users/nl/Documents/chiaki-ng` (branch `plan/distribution`, PR #16 into `apple-fork`) |
| GitHub repo | `jeff999955/chiaki-apple`, renamed to `jeff999955/tetsu` in phase 4 |
| App | Tetsu 1.0.0, bundle ID `com.yangchetseng.tetsu`, Mac and iPad |
| Developer build | `/Users/nl/Documents/chiaki-ng/build-int3/macos/Tetsu.app` |
| Checklist to mark | `/Users/nl/Documents/chiaki-ng/docs/distribution/CHECKLIST.md` |
| Release steps (detail) | `/Users/nl/Documents/chiaki-ng/docs/RELEASING.md` |
| Your notes and screenshots | `/Users/nl/Documents/tetsu-release/` (new folder, outside the repo): `RESULT.md`, `shots/` |

**Who does a step.** Each step has a tag:
- **[AGENT]**: you do it.
- **[OWNER]**: stop and ask the owner. The step needs a payment, a password, a 2FA code or a
  physical device, or it cannot be undone.
- **[AGENT, ASK]**: you do it, but only after the owner says yes in this session.

**Rules**
- Never type, store or log a password, an app-specific password or a 2FA code. The owner types them.
- Never write the team ID or the signing identity into a tracked file. Use environment variables.
- The release scripts refuse a dirty git tree. Commit nothing except the files named here.
- **The PS5:** this runbook lets you stream from the owner's PS5 (phases 1 and 3) only when
  the owner is present and says yes. Never pair a new console, never change PS5 settings.
- Record every result in `/Users/nl/Documents/tetsu-release/RESULT.md`: the step, what you saw, and a screenshot path
  (`/Users/nl/Documents/tetsu-release/shots/`). Copy the CHECKLIST lines there and mark them `[x]`, or write the problem.
- **Do not change any file inside the repository before phase 5.** The release script refuses
  to run when `git status --porcelain` shows anything, untracked files too.
- If a step fails, stop the phase. Record the output. Ask the owner.

## Phase 1. The renamed app (CHECKLIST part 1)

1. **[AGENT]** Start the developer build with the owner's real settings (no test domain):
   ```sh
   /Users/nl/Documents/chiaki-ng/build-int3/macos/Tetsu.app/Contents/MacOS/Tetsu
   ```
2. **[AGENT]** Check that the Dock, the menu bar and Finder show "Tetsu" with the metal ingot
   icon. Take a screenshot. (1.1)
3. **[AGENT]** Open Settings > Config > "About Tetsu". Check: version 1.0.0, "Copyright © 2026
   Yang-Che Tseng", the chiaki-ng credit, the AGPL text, the link
   `https://github.com/jeff999955/tetsu`. Screenshot. (1.2)
4. **[AGENT]** Check that the owner's paired PS5 and profiles are in the host list. (1.3)
5. **[AGENT, ASK]** Stream for 5 minutes with the DualSense. Check video, sound, haptics and
   the mic. The owner checks haptics and the mic by hand. (1.4)
6. **[AGENT]** Read the terminal log for lines with `[E]` or `error`. Record them.

Pass: 1.1 to 1.4 are `[x]`.

## Phase 2. Apple developer account (RELEASING.md §1)

1. **[OWNER]** Enrol in the Apple Developer Program and pay. Wait for the approval e-mail.
2. **[AGENT]** In Xcode, open Settings > Accounts. If the owner's account is not there, ask the
   owner to sign in. **[OWNER]** types the Apple ID password and the 2FA code.
3. **[AGENT]** Select the team. Click "Manage Certificates". Add a "Developer ID Application"
   certificate.
4. **[AGENT]** Show the identity and record only its name (not in a tracked file):
   ```sh
   security find-identity -v -p codesigning | grep "Developer ID Application"
   ```
5. **[OWNER]** At <https://account.apple.com>, make an app-specific password named `tetsu-notary`.
6. **[AGENT]** Start the store command. **[OWNER]** types the app-specific password at its prompt:
   ```sh
   xcrun notarytool store-credentials tetsu-notary --apple-id <owner Apple ID> --team-id <team-id>
   ```
7. **[AGENT]** Check the profile:
   ```sh
   xcrun notarytool history --keychain-profile tetsu-notary
   ```
8. **[OWNER]** Optional, for ad-hoc iPad builds: register tester iPads in the developer account.

Pass: step 4 shows one identity; step 7 runs with no authentication error.

## Phase 3. Release builds and their tests (CHECKLIST parts 2 and 3)

The version is already 1.0.0. Do not change it.

1. **[AGENT]** Check that the tree is clean: `cd /Users/nl/Documents/chiaki-ng && git status --short`
   gives no output.
2. **[AGENT]** Build, sign, notarize and staple the DMG (10 to 30 min):
   ```sh
   cd /Users/nl/Documents/chiaki-ng && \
     TETSU_SIGN_IDENTITY="<identity from phase 2 step 4>" \
     TETSU_NOTARY_PROFILE=tetsu-notary \
     scripts/release-macos.sh
   ```
3. **[AGENT]** Record the DMG path and its SHA-256 from the end of the output.
4. **[AGENT]** Do RELEASING.md §2 steps 8 and 9 (`spctl`, `stapler validate`, the app in the DMG).
   Expect `accepted`, `source=Notarized Developer ID`, `The validate action worked!`. (2.3)
5. **[OWNER]** Choose the test Mac for 2.1: a Mac, or a macOS user account, without Homebrew.
6. **[AGENT]** On it: open the DMG, drag Tetsu to Applications, open it. Check: no "damaged" or
   "unidentified developer" warning. Screenshot. (2.1)
7. **[AGENT]** Allow Local Network, and Microphone at the first mic use. Screenshot each prompt. (2.2)
8. **[AGENT, ASK]** Stream on that Mac. Check that the mic works. (2.4) Registering the PS5 on
   a new Mac needs a PIN from the PS5 screen: **[OWNER]**.
9. **[AGENT]** Build the unsigned `.ipa`:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && scripts/release-ipados.sh
   ```
10. **[AGENT]** Build the ad-hoc `.ipa`:
    ```sh
    cd /Users/nl/Documents/chiaki-ng && CHIAKI_IOS_TEAM=<team-id> scripts/release-ipados.sh -a
    ```
11. **[OWNER]** Install the ad-hoc `.ipa` on the registered iPad (Xcode > Devices, or Finder).
12. **[AGENT, ASK]** If the agent can see the iPad screen: check the name and icon (3.1). The
    owner pairs the PS5 again (new bundle ID) and streams with the DualSense (3.2).
13. **[OWNER]** Optional: install the unsigned `.ipa` with AltStore or SideStore on a second
    Apple ID. (3.3)

Pass: CHECKLIST 2.1 to 2.4 and 3.1 to 3.2 are `[x]`.

## Phase 4. Publish (CHECKLIST part 4, RELEASING.md §1a and §2)

1. **[AGENT]** Read `/Users/nl/Documents/chiaki-ng/README.md`. List anything wrong in the
   credits or the licence. **[OWNER]** accepts it. (4.1)
2. **[OWNER]** Merge PR #16 into `apple-fork` on GitHub.
3. **[AGENT]** Update the local branch:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && git fetch origin && git checkout apple-fork && git pull --ff-only
   ```
4. **[AGENT, ASK]** Rename the repository (it cannot be undone without breaking links):
   ```sh
   cd /Users/nl/Documents/chiaki-ng && gh repo rename tetsu --repo jeff999955/chiaki-apple --yes && \
     git remote set-url origin git@github.com:jeff999955/tetsu.git
   ```
5. **[AGENT, ASK]** Make the repository public. Everybody can then read the whole history:
   ```sh
   gh repo edit jeff999955/tetsu --visibility public --accept-visibility-change-consequences
   ```
6. **[AGENT]** The DMG of phase 3 was built from `plan/distribution`. After the merge,
   `TetsuSourceCommit` must name a commit on the public tag. Build again on `apple-fork`:
   phase 3 steps 2 to 4 and 9. Record the new paths and SHA-256.
7. **[AGENT, ASK]** Tag and push:
   ```sh
   cd /Users/nl/Documents/chiaki-ng && git tag -a v1.0.0 -m "Tetsu 1.0.0" && \
     git push origin apple-fork && git push origin v1.0.0
   ```
8. **[AGENT, ASK]** Make the GitHub Release (RELEASING.md §2 step 13) with the DMG and the
   unsigned `.ipa`. Do not upload the ad-hoc `.ipa`.
9. **[AGENT]** On another Mac, download the DMG from the Release page in a browser. Open it.
   Check: no warning. (4.3)

Pass: CHECKLIST 4.1 to 4.3 are `[x]`. The Release page shows v1.0.0 with two files and their SHA-256.

## Phase 5. Report

1. **[AGENT]** Finish `/Users/nl/Documents/tetsu-release/RESULT.md`: each phase, each step, the result, the screenshots, the problems.
2. **[AGENT]** Copy the `[x]` marks into `/Users/nl/Documents/chiaki-ng/docs/distribution/CHECKLIST.md`.
   Copy `RESULT.md` to `/Users/nl/Documents/chiaki-ng/docs/distribution/RUNBOOK-RESULT.md` (no screenshots).
3. **[AGENT]** Commit only those two files.
4. **[AGENT, ASK]** Push.
