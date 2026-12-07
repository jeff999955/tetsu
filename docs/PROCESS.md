# How a feature is built: the development cycle

This file describes the full cycle of one feature, from the owner's decision to the merged
PR. A feature is one step of `PLAN.md` (or a large part of one). Several branches build it.
Each branch holds one small task. Some tasks run in parallel, some run in sequence.

The cycle was used for Step 4a, the native SwiftUI app (`docs/native-macos-ui/`).
That folder is the worked example. `AGENTS.md` has the rules for each single task agent.
This file has the rules for the session that runs the whole cycle.

## 1. Roles

| Role | Who | Does |
|---|---|---|
| Owner | The person | Decides, reviews plans, tests with the real hardware, merges PRs into `apple-fork`. |
| Coordinator | One Claude session | Writes the plan, starts the task agents, checks and merges their branches, builds, reports to the owner. |
| Task agent | One agent per task | Does one task file in its own worktree. Never pushes, merges or rebases. |

The coordinator does not do the work of a task itself. It writes small documentation
changes (plan, contract, handover, checklist results) on the integration branch.

## 2. Branches and folders

| Item | Name (example) | Purpose |
|---|---|---|
| Plan branch | `plan/native-macos-ui` | The decision and the first plan, before the work starts. |
| Integration branch | `native-ui/integration` | Holds the plan and every merged task. Its PR goes to `apple-fork`. |
| Integration worktree | `../chiaki-ng-native-int` | The coordinator merges and builds here. |
| Task branch | `native-ui/<task-name>` | One task. Starts from the integration branch at that moment. |
| Task worktree | `../chiaki-ng-<ID>`, for example `../chiaki-ng-TSK-615` | One per task. The coordinator creates it before the agent starts. |
| Build folder | `build-<ID>` in the worktree | One per task. Never shared. |
| Test settings domain | `com.chiaki.ChiakiMac.test-<id>`, for example `test-tsk-615` | One per task. Never the owner's real domain. |

`apple-fork` does not change until the owner merges the PR.

## 2a. Item IDs

Every item of a plan has an ID of the form `XXX-NNN`: three capital letters, a hyphen, three digits.
Do not use one-letter or letter-and-digit IDs (`S`, `K`, `C5`, `D6`). The owner finds them hard to read.

**From plan 10 on (owner, 2026-12-08): topic IDs.**

- `XXX` names the plan's topic, not the kind of item. Example: `FRZ` (freeze) for `docs/stream-freeze/`.
- Pick a code that no other plan uses (`grep -rhoE '\b[A-Z]{3}-[0-9]{3}\b' docs | cut -c1-3 | sort -u`).
- `NNN` counts all items of the plan, of every kind, from `001`, in one sequence.
- The plan README's ID table has a "Kind" column: task, contract, decision, risk, open point.
- A task file is `<XXX>-NNN-<name>.md`. Its report is `<XXX>-NNN-report.md`.
- Commits and worktrees use the ID (`FRZ-001 step 2: …`, `chiaki-ng-FRZ-001`).

**Plans 1–9 (the old rule, kept for their IDs):**

| Prefix | Item |
|---|---|
| `TSK` | Task. The task file is `TSK-NNN-<name>.md`; its report is `TSK-NNN-report.md`. |
| `CON` | Interface contract item. |
| `DEC` | Owner decision. |
| `RSK` | Risk. |
| `OPN` | Open point (handover). |

- The first digit is the plan number. The last two digits count the items of that kind in the plan, from `01`.
- Plan numbers: 1 `remove-remote-play`, 2 `native-macos-ui`, 3 `remove-qt`, 4 `native-video`,
  5 `super-resolution`, 6 `ipados`, 7 `distribution`, 8 (licence, DEC-801), 9 `release-fixes`.
  Plan 10 and later use topic IDs (above): `FRZ` `stream-freeze`.
- An ID is unique in the repository. Never use an ID again, also after its item is done or dropped.
- Number tasks in the order of their waves. A later task gets the next free number.
- Steps in a task file are `Step 1`, `Step 2`. Outside the file, write `TSK-NNN step 2`.
- Commit messages and worktree names use the ID (`TSK-615 step 2: …`).
- The plan README has an ID table: ID, old ID (if any), one line of meaning. Commits up to
  `1e58dbe4` use the old IDs; the table decodes them.

## 3. The cycle

### Phase 1. Decision

1. The owner decides the feature. Record the decision in `PLAN.md` §4 and in its step.
2. Commit the decision alone, on the plan branch.

### Phase 2. Plan

1. Make a plan folder `docs/<feature>/`. Put these files in it:
   - `README.md`: the index. See §4 of this file for its sections.
   - One task file per task: `TSK-NNN-<name>.md` (§2a). See §5 for the template.
   - An acceptance checklist, such as `PARITY.md`. The owner works through it at the end.
2. Split the work into waves:
   - **Wave 0** makes the skeleton: every shared file, the build files, the shared types,
     and a stub in each folder that a later task owns. Wave 0 runs alone.
   - **Wave 1** tasks run in parallel. Each one owns its own folders. No two share a file.
   - **Later waves** carry out the owner's decisions after a review (Phase 6).
3. Write the **interface contract** in the README. Parallel tasks code against it only.
4. Show the plan to the owner. Use a review page (dark HTML, one task at a time, one line per
   step, technical details folded) if the plan is long.
5. Put the owner's changes into the plan. Commit them ("Tighten the plan after review").

### Phase 3. Integration branch

1. Make the integration branch from `apple-fork` plus the plan commits.
2. Make the integration worktree. Run a full build there once, and record the test counts.

### Phase 4. Run a wave

For each task of the wave:

1. Create the worktree and the branch from the integration branch:
   ```sh
   git worktree add ../chiaki-ng-<ID> -b <feature>/<task> <feature>/integration
   cd ../chiaki-ng-<ID> && git submodule update --init --recursive
   ```
2. Start one background agent with the brief in §6.
3. Start all tasks of the wave at the same time. Do not wait for one before the next.

When an agent reports:

1. Read the report. Compare each check with the task file.
2. Check the file set:
   ```sh
   git diff --name-only <feature>/integration...<feature>/<task>
   ```
   Every path must be in the task's "Owns" row. Refuse the branch otherwise.
3. Merge it on the integration worktree:
   ```sh
   git -c commit.gpgsign=false merge --no-ff <feature>/<task> -m "Merge task <ID> (<what>) into …"
   ```
4. Build and test after **each** merge. Record the new test counts.
5. Look for contract drift: new shared (non-private) names or changed signatures in the
   branch diff that the contract does not list. Record them for the next contract update.
6. Tell the owner the result in short: what changed, the counts, the deviations, and what
   the owner must check by hand.

A task that needs a change outside its file set stops and reports. Do not patch it from the
coordinator. Make a follow-up task that owns the extra file (see Phase 6, spikes).

If an agent stops on a usage limit, resume it with a message. Do not start a new agent:
its work is in its worktree.

### Phase 5. Push and PR

1. Push without asking (owner, 2026-12-07).
2. Push the integration branch. Open one PR into `apple-fork`.
3. Later merges go into the same PR. Never merge into `apple-fork` without the owner's yes.
   If the permission check still blocks a push, give the owner the command:
   `! git -C <integration worktree> push origin <feature>/integration`.

### Phase 6. Open points and later waves

1. Collect every open point from the agents' reports. Ask the owner to decide each one.
2. Record the answers as decisions (`DEC-NNN`, §2a) in the README. They are settled.
3. Plan the next wave from them (`TSK-NNN`). Each task carries out one or more decisions.
4. **Spike tasks** answer a cost question first (example: TSK-209, the Xcode project). A spike
   writes a report and commits no change outside its file set. If the result is good and
   the owner agrees, a follow-up task does the work with the right file set (example: TSK-210).
5. A **refactor** that moves shared code (example: TSK-208) runs after the tasks whose files it
   changes are merged.
6. Tasks that share a file run in sequence. Tasks with disjoint files run in parallel.

### Phase 7. Owner acceptance test

1. The owner runs the build from the integration worktree with the real hardware.
   Tell the owner the exact command and which app to open.
2. The owner works through the checklist and writes problems in a feedback file, with
   screenshots, in the plan folder. The feedback file is not committed.
3. The coordinator reads the code for each problem and finds the likely cause.
4. Plan one feedback task (example: TSK-211) with the problems, the likely causes and the fixes.
   New owner choices become new decisions (DEC-216, DEC-217).
5. The task agent must prove the cause, for example with a test that fails on the old code.
6. Merge, build into the owner's build folder, and ask the owner to retest.
7. When the owner confirms, mark the checklist lines and delete the feedback file and its
   screenshots.

### Phase 8. Close

1. Update the feature's `handover.md`: state, test counts, next steps, leftovers.
2. The owner merges the PR into `apple-fork`.
3. Remove the task worktrees. First check that each one is clean and its branch is merged:
   ```sh
   git -C ../chiaki-ng-<ID> status --short --untracked-files=no
   git merge-base --is-ancestor <feature>/<task> <feature>/integration && echo merged
   git worktree remove --force ../chiaki-ng-<ID>
   ```
   (`--force` is needed only for the untracked build folder.)
4. Delete the merged task branches after the PR is merged.
5. Remove the finished step from `PLAN.md`. Keep one line that names it as done.

## 4. The plan README

The README of a plan folder has these sections:

1. **Rules of this plan**: one task = one agent = one file; the waves; no task edits the
   protected folders.
2. **What stays and what is new**: one row per part.
3. **The tasks**: one row per task with wave, file, branch and the "Owns" set.
4. **Layout**: the folder tree, with the owner of each folder.
5. **Interface contract** (`CON-NNN`): build, identity, settings, APIs, protocols,
   threads, names. A task that needs a change stops and reports.
6. **Merge order and integration checks.**
7. **Owner decisions** (`DEC-NNN`), after each review.
10. **IDs**: the ID table of §2a.
8. **Later waves**: one table per wave.
9. **Checks that only the owner can do.**

## 5. The task file

```markdown
# TSK-NNN: <title>

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `<feature>/<name>`, from `<feature>/integration` |
| Worktree | `../chiaki-ng-TSK-NNN` |
| Owns (edit only these) | <paths> |
| Must not edit | <paths> |
| Runs in parallel with | <task IDs, or "Nothing"> |

## 1. Why: the problem
## 2. What to do          (numbered steps, one commit per step)
## 3. Expected result      (checks the agent runs itself, with the exact expected output)
```

Also add "Likely causes (check them, do not trust them)" for a bug-fix task. Add "Not your
check" for the checks that need the owner, the screen or the real hardware.

## 6. The agent brief

Give each agent this, and nothing that the task file already says:

- the worktree path (already created) and the branch;
- the task file path, and `AGENTS.md` and the plan README to read first;
- the base branch, the build folder and the test settings domain;
- the current test counts on the base (for example 113 of 113 and 66 of 66);
- "Edit only your Owns row. If you need another file, stop and report.";
- "One commit per step, with `git -c commit.gpgsign=false commit`" and the attribution line;
- "No push, no PR, no merge, no rebase.";
- the data rules (§7);
- "Report per AGENTS.md §7: commits, the actual output of every check, deviations."

## 7. Rules that protect the owner's data

- Never run the app without a test settings domain. Delete the domain after the run.
- Never read or write the owner's real settings domains. They hold pairing keys.
- Agents do not start the old app if it writes the real settings.
- Agents never pair, wake, sign in or stream. The owner does these.
- The permission check can refuse `rm` and `git push`, for agents and for the coordinator.
  Collect the leftovers (empty test `.plist` files, feedback files) and give the owner one
  `rm` command. Give the push as a command too.

## 8. Lessons from Step 4a

- **Wave 0 is worth it.** Stubs in every later folder let all wave 1 tasks build alone.
- **The contract drifts in the parallel wave.** The file-set check at merge does not catch
  it. In Step 4a, the factory signatures, extra settings and new shared names differed from
  CON-201–CON-208, and wave 1 put shared helpers in one area. After each parallel wave, plan a task that
  matches the contract to the code (DEC-206, TSK-207) and a refactor for duplicated helpers (DEC-205, TSK-208).
- **Agents cannot see the screen.** Layout, cursor and input-method problems were found only
  by the owner. Plan an owner test before the PR is merged.
- **A likely cause is not a cause.** TSK-211's first guess (a timing race) was wrong. The agent's
  failing test found the real cause.
- **A spike must not commit outside its file set.** TSK-209 tested a root CMake change, reverted
  it and wrote the diff in its report. TSK-210 then did it with the right file set.
- **Do not let the coordinator and a task edit the same file at the same time.** The
  coordinator waited for TSK-208 (which owned the README contract) before it updated CON-201.
- **Watch the test count.** It goes up with each task (60, 62, 66, 70). A different count
  is a failure to investigate.
- **Write a handover file before the session ends.** The next session starts from it.
