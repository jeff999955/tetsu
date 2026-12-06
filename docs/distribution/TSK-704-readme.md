# TSK-704: README and release guide

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `distribution/readme`, from `plan/distribution` (after TSK-701 is merged) |
| Worktree | `../chiaki-ng-TSK-704` |
| Owns (edit only these) | `README.md`, `docs/RELEASING.md` (new) |
| Must not edit | everything else |
| Runs in parallel with | TSK-702, TSK-703 |

No build is needed. Write in ASD-STE100 (`AGENTS.md` §6), except the first paragraph of
`README.md`, which may be plain friendly English.

## 1. Why: the problem

`README.md` is upstream's chiaki-ng text with a "This fork" note. Public users need to know what
Tetsu is, how to install it, how to build it, and whose work it uses. The AGPL requires the
licence notice and a statement that the work is modified, with a date (AGPL §5a).
The owner needs one page with the release steps.

## 2. What to do

One commit per step.

**Step 1. `README.md`.** Sections, in this order:
1. **Tetsu**: one line. "A native PlayStation Remote Play client for Mac and iPad." Then 2–3
   lines on what is new: native SwiftUI app, VideoToolbox and Metal video, MetalFX and ML
   upscaling, DualSense on GameController, an iPad app. Do not use "PlayStation", "PS5" or
   "Remote Play" as a product name; use them only to describe what the app connects to.
2. **Requirements**: Mac with Apple Silicon and macOS 27.0; iPad with M1 or later and iPadOS 27.0;
   a PS5 on the same network (or reached over the user's own VPN). DualSense controller.
3. **Install on the Mac**: download the DMG from GitHub Releases, drag to Applications, allow
   Local Network on the first start, pair with the PIN.
4. **Install on the iPad**: AltStore or SideStore with the unsigned `.ipa`; Developer Mode;
   the 7-day refresh. A short note that the owner can sign for a few registered iPads.
5. **Build from source**: `scripts/build-macos.sh -h`, `scripts/build-ipados.sh`.
6. **Credits**: "Tetsu is based on chiaki-ng by Street Pea and Chiaki by Florian Märkl and
   contributors. Its protocol library (`lib/`) is their work." Link both projects.
7. **Licence**: AGPL-3.0 with the OpenSSL exception (`COPYING`, `LICENSES/`). "Modified from
   chiaki-ng 1.10.1 (commit `43728af`) since 2026-12." Tetsu is not affiliated with Sony
   Interactive Entertainment. "PlayStation" and "DualSense" are trademarks of their owners.
8. **How it was made**: one line: built with Claude Code; the maintainer directed the design and
   tested every feature on real hardware.

Remove the upstream logo image and upstream site links from the top.

**Step 2. `docs/RELEASING.md`.** The owner's steps, one short line each:
1. One time: enrol in the Apple Developer Program; make a "Developer ID Application" certificate
   in Xcode; make an app-specific password; run
   `xcrun notarytool store-credentials tetsu-notary --apple-id <id> --team-id <team>`.
2. Each release: set the version (`TETSU_VERSION`); commit; run `scripts/release-macos.sh` with
   `TETSU_SIGN_IDENTITY` and `TETSU_NOTARY_PROFILE=tetsu-notary`; run `scripts/release-ipados.sh`;
   check with `spctl -a -vv`; tag `v<version>`; push the tag; make the GitHub Release with the DMG
   and the `.ipa`, and their SHA-256.
3. The AGPL rule: every release must match a public tag.

Write the commands so the owner can paste them (absolute paths or a `cd` prefix).

## 3. Expected result

1. `README.md` has the 8 sections in order: `grep -n '^## ' README.md`.
2. `grep -c -i 'chiaki-ng' README.md` is at least 2 (the credit and the licence line).
3. `grep -n -i 'not affiliated' README.md` finds the line.
4. Every relative link in `README.md` points to a file that exists (`COPYING`, `LICENSES/`, `docs/RELEASING.md`).
5. `git diff --name-only plan/distribution...HEAD` lists only paths in the Owns row.

## 4. Not your check

- Whether the text reads well to a new user (owner).
