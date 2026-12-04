# Handover: iPadOS app (PLAN Step 5)

Date: 2026-12-04. Branch: `plan/ipados` (not pushed). Task branches start from it; the
coordinator merges back. One PR to `apple-fork` at the end.

## 1. State

| Task | State |
|---|---|
| S (spike) | Done, merged. Owner accepted: 1920x1080 HEVC, about 60 fps, lost 0, on iPad Pro 11-inch M4. |
| K (skeleton) | Done, merged. |
| Empty wave 2 test suites | Done (`7d002cd8`). |
| **V, G, A, H** (wave 2) | Stopped by the owner's request before any commit (2026-12-04). wsV, wsG, wsA are clean. wsH has one uncommitted, unreviewed file (keep or discard after a look). Simulator `chiaki-wsA` was left behind: delete it with `xcrun simctl delete chiaki-wsA`. Worktrees `../chiaki-ng-ws{V,G,A,H}`, branches `ipados/{stream-view,gamecontroller,avaudio,app-flows}`. If an agent stopped, check `git log plan/ipados..HEAD` and `git status` in its worktree, and resume from the task file. |
| W (Mac switch, SDL2 out) | Not written. After the owner's iPad checklist. |

Counts at `b69a6918`: Mac `121 of 121`, `85 of 85 macOS tests passed`; Simulator
`chiaki-unit` `116 of 116` (5 skipped), app tests `75 of 75 iPadOS tests passed` (10 skipped).

## 2. How to resume a wave 2 task (any agent)

Give the agent: its worktree, its task file (`docs/ipados/<ID>-*.md`), `AGENTS.md`, README §5,
the counts above, and the rules in §5 below. The task file is self-contained.

## 3. Coordinator steps after wave 2

1. For each report: `git diff --name-only plan/ipados...<branch>` must stay in the Owns row.
2. Merge with `--no-ff` into `plan/ipados`, one at a time. After each: `scripts/build-macos.sh`
   and `scripts/build-ipados.sh -s -u <sim>`. Record the counts.
3. Signed build for the owner: `CHIAKI_IOS_TEAM=QWCUV5PRFR scripts/build-ipados.sh -x -b build-ipados`,
   open `build-ipados/chiaki.xcodeproj`, scheme `ChiakiPad`, Run on the iPad.
4. The owner works through `CHECKLIST.md`. Plan feedback tasks, then W.

## 4. Owner facts

- Free Apple ID team `QWCUV5PRFR`. iPad `never_loses_pad`, `00008132-001810CA3EC1801C`
  (already registered with the team). A new iPad needs one device build with
  `-destination id=…` (or Run in Xcode); H adds `-d` to the script.
- PS5 at `192.168.50.63`.
- The exported profile `.plist` holds the PS5 keys. Never commit it; delete it after use.

## 5. Rules to keep

- Never read or write `com.chiaki.ChiakiMac`, `com.chiaki.Chiaki` or an exported profile.
- Agents never pair, wake, sign in, stream, sign or install on a device.
- Commit without asking. Ask the owner before a push.
- Leftover worktree from the last plan: `../chiaki-ng-wsY` (merged, PR 14). Its removal was
  refused once; ask the owner before removing it.
