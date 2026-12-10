# AGENTS.md: rules for agents working in this repository

This repository is a private, personal hard fork of chiaki-ng (PlayStation Remote Play)
for macOS, iOS and iPadOS. Read these first:

| File | What it holds |
|---|---|
| `PLAN.md` | The owner's goals, **settled decisions (§4)** and the ordered steps. Do not reopen a settled decision. |
| `docs/BASELINE.md` | Test results of the unchanged upstream code: the oracle for "did I break something". |
| `docs/ARCHITECTURE.md` | How `lib/` and the app in `macos/` work, and the Apple-native replacement candidates. |
| `docs/PROCESS.md` | The development cycle of a feature: plan, waves of parallel tasks, merges, PR, owner test. The coordinating session follows it. |
| `docs/<plan>/README.md` | The index of a multi-agent plan, when one is running (currently `docs/native-macos-ui/`). |

## 1. How work is split

1. **One task = one agent = one task file.** A plan folder holds a `README.md` index and one
   file per task (`TSK-601-….md`, `TSK-602-….md`, …). An agent receives exactly one task file and does
   the whole task.
2. **A task is the largest unit that can run in parallel with the others.** Steps that must
   happen in sequence on the same files belong to one task. Separate tasks never share a
   file.
3. **Every task file states why (the problem), what to do, and the expected result.** The
   expected result is a list of checks the agent runs itself before reporting.
4. **A task file is self-contained.** If something is missing from it, report the gap; do
   not guess from other tasks' files.
5. **Every item has an `XXX-NNN` ID**: three capital letters, a hyphen, three digits.
   `TSK` task, `CON` contract item, `DEC` owner decision, `RSK` risk, `OPN` open point.
   The first digit is the plan number. Never write one-letter IDs (`S`, `C5`, `D6`).
   The full rule is `docs/PROCESS.md` §2a.

## 2. Boundaries

- **Edit only the files your task owns** (the "Owns" row of your task file). If the task
  cannot be finished without touching another file, stop and report. Do not widen your
  file set, and do not "fix" another task's files.
- **Respect the plan's interface contract** (in the plan's `README.md`). Do not remove,
  rename or add public symbols beyond it. If the contract does not fit, stop and report.
- Do not edit `PLAN.md`, `AGENTS.md` or a plan folder unless your task owns them.
- Leave untracked files you did not create alone.

## 3. Git and worktrees

- Work in your own worktree on your task's branch, created from `apple-fork`:
  ```sh
  git worktree add ../chiaki-ng-TSK-NNN -b <branch> apple-fork
  cd ../chiaki-ng-TSK-NNN
  git submodule update --init --recursive
  ```
  An agent started with `isolation: "worktree"` already has its own worktree; it still
  creates or checks out the branch named in its task file.
- **One commit per step** of the task, with a message that says what changed and why.
- Commit with `git -c commit.gpgsign=false commit`. End the message with the attribution
  lines your harness gives you.
- **Commit automatically. Do not ask the owner for approval to commit.**
- **Push without asking.** The coordinating session pushes `apple-fork` to the `tetsu` remote
  (`git push tetsu apple-fork:main`). Task agents still never push.
- **Ask the owner before any merge into `apple-fork`.** Do not merge without the owner's yes.
- **Task agents never merge and never rebase `apple-fork`.** The owner, or the coordinating
  session, merges in the order the plan's `README.md` gives.
- Pulling or updating git submodules is allowed without asking.

## 4. Build and test

| Command | Use |
|---|---|
| `scripts/build-macos.sh -b build-<name>` | Full build of `lib/` and `macos/`, then the unit tests. `cli/` stays off: this Mac has no `argp.h`. |
| `scripts/build-macos.sh -l -b build-<name>` | `lib/` and the tests only, no app. |
| `-n` | Skip the tests (for fast intermediate builds). |
| `-x` | Make an Xcode project of `lib/` and `macos/`. No build and no tests. |
| `scripts/build-macos.sh -h` | All options and the Homebrew prerequisites. |

- Use a **fresh, task-specific build folder** (for example `build-TSK-615`). Never share a build
  folder between worktrees, and never build inside the source tree.
- The script creates `.venv` with `python3 -m venv` and installs the Python `protobuf` that
  matches `protoc`. Do not use `uv`.
- Pinned libraries are fetched by CPM into `~/.cache/CPM`, shared by all worktrees.
- **Test oracle:** the unit tests print `N of N (100%) tests successful`.
  - Baseline: **125 of 125** (61 functions).
  - After the remote-play removal: **113 of 113** (49 functions).
  - After Steps 4b and 4c (Qt and FFmpeg removed, 2026-12-04): **121 of 121**, and
    **85 of 85 macOS tests passed**.
  - After Step 5 (iPadOS) and TSK-701 (Tetsu, 2026-12-06): **121 of 121**, and
    **139 of 139 macOS tests passed**.
  - The macOS app tests (`chiaki-macos-tests`) print `N of N macOS tests passed`.
  - A task file states the count its branch must reach. A different count is a failure to
    investigate, not to explain away.
- The app is `Tetsu.app` (bundle ID `com.yangchetseng.tetsu`). It runs unsigned from the build tree.
  The CMake target names stay `ChiakiMac` and `ChiakiPad`.
- Starting the app writes AppKit window keys into `com.yangchetseng.tetsu`, even with a test
  domain. Start it only when a check needs it.
- Always start it with a test settings domain. Do not use the owner's settings:
  ```sh
  CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<name> \
    build-<name>/macos/Tetsu.app/Contents/MacOS/Tetsu
  ```
- Its log goes to the terminal. Read the log for errors after each change in `macos/`.
- Do not install system packages (Homebrew) without the owner's approval. Report what is
  missing instead.

## 5. Facts that often matter

- Minimum macOS is **26.0** (owner, 2026-12-10; was 27.0). Minimum iPadOS is 27.0. Apple Silicon only.
  A macOS 27 API needs an `if #available(macOS 27.0, *)` fallback: the build now checks it.
- No vcpkg. The fork builds its own pinned libraries (`cmake/Dependencies.cmake`). The other
  libraries come from Homebrew (`scripts/build-macos.sh -h`).
- Home network only: remote play over the internet is being removed. Players outside the
  home use their own VPN and a manual host.
- `lib/` is plain C and stays C. `macos/` is the only app: `Tetsu.app` (Mac and iPad), in SwiftUI.
  `cli/` is a small command-line tool over `lib/`.
- The app keeps the old settings key names in `UserDefaults` (for example
  `settings.bitrate_local_ps5`). Do not rename them.
- `lib/include/chiaki/config.h` is a stale tracked file. Out-of-source builds shadow it; an
  in-source build would overwrite it.

## 6. How to write for the owner

Use these rules for reports, documents, plans and pages that the owner reads.

**Language: ASD-STE100 (Simplified Technical English).**
- Use short sentences. A step has 20 words or less. A description has 25 words or less.
- Use the active voice. Use the imperative for steps.
- Put one instruction in each sentence.
- Use one word for one meaning. Keep the names of code items as they are.

**Paths and commands.**
- Give every path as an absolute real path (for example
  `/Users/nl/Documents/chiaki-ng-TSK-615/build-TSK-615/macos/Tetsu.app`). The owner does not
  know your working directory.
- Write commands so the owner can paste them from any folder: absolute paths, or a
  `cd /absolute/path &&` prefix.

**Pages (HTML).**
- Make one HTML5 page that is easy to read.
- Use a dark theme.
- Show one task at a time. Do not show the same summary two times.
- Show each step as one short line. Fold the technical details (files, line numbers).
- Let the owner change each line, add comments and copy the changes.

## 7. Reporting back

End with a short report containing:
1. the commit list (`git log --oneline apple-fork..HEAD`);
2. the result of every check in your task file's "Expected result", with the actual
   output lines (test count, grep output, `otool` output);
3. anything that did not go as the task file said: a contract mismatch, an unexpected test
   result, a file outside your set that needed changing. State it plainly, even if you
   worked around it.

Do not claim a check passed without running it. If a check could not be run (for example,
it needs the owner and the PS5), say so.
