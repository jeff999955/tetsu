# Task TSK-104: update the docs for the removal of remote play

One agent does this whole task. Read `AGENTS.md` (repo root) and
[README.md](README.md) (the plan index) first.

| | |
|---|---|
| Branch | `remove-remote/docs`, from `apple-fork` |
| Worktree | `../chiaki-ng-wsD` |
| Owns (edit only these) | `docs/**` **except** `docs/remove-remote-play/`; `PLAN.md`; `scripts/holepunch/` |
| Must not edit | code, CMake files, `docs/remove-remote-play/` (the plan itself), `AGENTS.md` |
| Runs in parallel with | TSK-101 (GUI), TSK-102 (lib), TSK-103 (build). **Merged last.** |

## 1. Why: the problem

Tasks TSK-101, TSK-102 and TSK-103 remove remote play over the internet: its code, its four libraries and
its build configuration. Three documents describe the code as it was:

- `docs/BASELINE.md` records 61 test functions and 125 runs. After the removal there are
  49 and 113, because the 12 `aia` tests go with the AIA code. Without a note, a later run
  of 113 looks like lost tests.
- `docs/ARCHITECTURE.md` lists `lib/src/remote/`, curl, json-c, libevent, miniupnpc and
  AIA as present.
- `PLAN.md` Step 3 lists json-c, miniupnpc and curl's extra libraries as still to be
  built for iOS.

`scripts/holepunch/` also holds Go helpers whose only job is to fetch PSN tokens for
remote play.

This task can run in parallel with TSK-101, TSK-102 and TSK-103 because the plan fixes every number and name
it needs in advance (below). It does not have to wait for their results.

## 2. What to do

One commit per step, in this order. No build is needed.

**Step 1. `docs/BASELINE.md`: add an "After removing remote play" section** near the top,
after "Status". State:
- remote play over the internet was removed by owner decision (PLAN §4 "Network
  scope"; plan in `docs/remove-remote-play/`);
- the expected test result is now **49 test functions, 113 runs**;
- the 12 `aia` suite tests were removed together with the AIA certificate code, which existed
  only for curl's connections to PSN. Name the 12: `pem_roundtrip`, `network_policy`,
  `exports_verified_chain`, `final_fetch`, `preserves_ca_bundle`, `issuer_url`,
  `path_completes`, `recover_walks`, `recover_rejects_forged`,
  `recover_noop_when_complete`, `blob_rejects_non_pem`, `blob_accumulates`;
- no other test changed. `regist/request_payload_ps4_pre10` keeps its expected bytes (one
  argument was dropped from the call);
- the libraries that left: curl (and through it libidn2, nghttp2, libpsl, libssh2),
  json-c, libevent, miniupnpc.

Leave the original §6 test table untouched: it is the historical record.

**Step 2. `docs/ARCHITECTURE.md`.**
- §1 diagram and table:
  - remove the `remote/` line and the "AIA" helper;
  - remove the `lib/src/remote/` row;
  - change the `lib/` helpers row to drop AIA.
- §2.1 module table: remove the "Remote play" row and `aia*.c` from the helpers row.
- §2.2 lifecycle: remove the "Remote only" steps (1, 5 and 7) and renumber.
- §2.3 API table: remove `chiaki_holepunch_*` from the last row.
- §4 dependency map: remove the curl, json-c, libevent and miniupnpc rows. In the OpenSSL
  row, remove `aia_openssl.c` from "Used by".
- §4.2: change it from "dropped" to "removed", with a pointer to `docs/remove-remote-play/`.
- §4.3: the drop list no longer needs to mention curl, json-c, libevent and miniupnpc as
  dropped "with" remote play; they are gone.

**Step 3. `PLAN.md` Step 3 status paragraph.**
- Remove json-c, miniupnpc and "the Homebrew libraries the bundled curl links (libidn2,
  nghttp2, libpsl, libssh2)" from the list of libraries deferred to Step 5.
- Keep SDL2, lcms2, FFmpeg, libplacebo, MoltenVK, speexdsp and OpenSSL.

**Step 4. Delete `scripts/holepunch/`.**
- Run `git rm -r scripts/holepunch` (5 tracked files: two Go programs with their
  `go.mod`/`go.sum`).
- Leave untracked files in that folder alone, and say so in the report if any exist.
- Keep `scripts/psn-account-id.py` and `scripts/psn-account-id.go`: they fetch the account
  ID, which pairing still needs.

## 3. Expected result

All of these hold on branch `remove-remote/docs`:

1. `docs/BASELINE.md` has the new section with 49 functions, 113 runs and the 12 removed
   test names. Its §6 table is unchanged (`git diff apple-fork -- docs/BASELINE.md` shows
   only additions).
2. This finds no mention of remote play as present (mentions that say it was removed are
   fine):
   ```sh
   grep -nE "holepunch|curl|json-c|libevent|miniupnpc|aia" docs/ARCHITECTURE.md
   ```
3. `PLAN.md` Step 3 no longer lists json-c, miniupnpc or curl's libraries.
4. `git ls-files scripts/holepunch` is empty; `scripts/psn-account-id.*` still exist.
5. Every relative link in the changed files points to an existing file.
6. Four commits, TSK-104 steps 1 to 4, on `remove-remote/docs`. Nothing outside the owned files changed:
   `git diff --stat apple-fork -- lib gui test cmake CMakeLists.txt third-party docs/remove-remote-play AGENTS.md`
   is empty.

## 4. Report back

Report:
- the commit list;
- the grep result;
- any untracked files found in `scripts/holepunch/`;
- any statement in the docs you could not update without knowing a result from TSK-101, TSK-102 or TSK-103.
  Name it, so it can be fixed after the merges.
