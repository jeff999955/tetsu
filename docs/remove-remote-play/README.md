# Remove remote play over the internet: plan index

Written 2026-12-03. Owner decision: PLAN §4 "Network scope". The fork targets the home
network only; players outside the home use their own VPN (for example Tailscale) and add
the console as a manual host.

## Rules of this plan

1. **One task = one agent = one file.** Each task below has its own file, written so that an
   agent with no other context can do the whole task from that file alone.
2. **A task is the largest unit that can run in parallel with the others.** Work that has to
   happen in sequence on the same files belongs to one task. Work on separate files that can
   be built and checked on its own is a separate task.
3. **Every task file states: why (the problem), what to do, and the expected result.**

## The tasks

| Task | File | Branch | Owns | Standalone check |
|---|---|---|---|---|
| **TSK-101: GUI** | [TSK-101-gui.md](TSK-101-gui.md) | `remove-remote/gui` | `gui/**` | full build, 125 of 125 |
| **TSK-102: lib** | [TSK-102-lib.md](TSK-102-lib.md) | `remove-remote/lib` | `lib/**`, `test/**`, `third-party/CMakeLists.txt`, `.gitmodules`, `third-party/curl` | lib-only build, 113 of 113 |
| **TSK-103: build** | [TSK-103-build.md](TSK-103-build.md) | `remove-remote/build` | root `CMakeLists.txt`, `cmake/**`, `scripts/build-macos.sh` | full build, 125 of 125 |
| **TSK-104: docs** | [TSK-104-docs.md](TSK-104-docs.md) | `remove-remote/docs` | `docs/**` except this folder, `PLAN.md`, `scripts/holepunch/` | none (text only) |

**Why these four can run in parallel:**
- No file belongs to two tasks, so merges cannot conflict.
- The interface between TSK-101 and TSK-102 is fixed below.
- Each task has a check it can pass on its own branch.

**Why they are not split further:** the steps inside each task edit shared files (for
example `session.h`, which `ctrl.c` and `regist.c` include). Splitting them would make the
pieces unbuildable on their own.

## Interface contract between TSK-101 (GUI) and TSK-102 (lib)

TSK-102 removes exactly these `lib/` public symbols. After TSK-101, `gui/` refers to none of them.
Nothing else in `lib/`'s public API changes for `gui/`. `cli/` uses none of them.

| Removed symbol | Notes |
|---|---|
| headers `chiaki/remote/holepunch.h`, `chiaki/remote/rudp.h`, `chiaki/remote/rudpsendbuffer.h` | |
| all `chiaki_holepunch_*` functions, `ChiakiHolepunch*` types, `CHIAKI_DUID_STR_SIZE`, `DUID_PREFIX` | A copies the DUID generator into `gui/` |
| `ChiakiConnectInfo.holepunch_session`, `.rudp_sock`, `.auto_regist`, `.psn_account_id` | `gui/` zero-initialises the struct (`streamsession.cpp:259`), so it can stop setting these before TSK-102 lands |
| `ChiakiRegistInfo.holepunch_info`, `.rudp` | zero-initialised too (`qmlbackend.cpp:1254`). **`ChiakiRegistInfo.psn_account_id` stays.** |
| `CHIAKI_EVENT_HOLEPUNCH` and the `data_holepunch` event member | |
| `CHIAKI_EVENT_REGIST`, `CHIAKI_EVENT_NICKNAME_RECEIVED` | both fired only by PSN auto-registration |
| `chiaki_session_set_stream_connection_switch_received` | |
| `chiaki_send_recv_http_header_psn`, `chiaki_rpcrypt_init_regist_psn`, `CHIAKI_THREAD_NAME_RUDP_SEND` | not used by `gui/` |
| last parameter (`holepunch_info`) of `chiaki_regist_request_payload_format` | not called by `gui/` |

If an agent finds it needs to change this contract, it stops and reports. It does not
widen its own file set.

## Merge order and integration

1. Merge **TSK-101** into `apple-fork`.
2. Merge **TSK-103** (independent of TSK-101 and TSK-102).
3. Merge **TSK-102**, **only after TSK-101**: before TSK-101, the GUI still includes the headers TSK-102 deletes.
4. Merge **TSK-104** last.

**Integration check on `apple-fork` after all four merges:**
- a fresh full build with the GUI;
- 113 of 113 tests;
- the leftover grep (below) finds nothing;
- the owner adds the PS5, pairs it with the PIN (the account-ID PSN login works) and streams
  with the controller and audio.

A failure here is a contract violation. Fix it on `apple-fork` as one small commit and note
it in this file.

Leftover grep, run from the repo root:

```sh
grep -rniE "holepunch|rudp|psn_token|refresh_token|curl|json_object|event2|miniupnpc|chiaki_aia" \
  lib gui cli test cmake CMakeLists.txt third-party/CMakeLists.txt scripts/build-macos.sh \
  --exclude='*.svg' --exclude=fec_test_cases.inl --exclude-dir=munit | grep -v HOSTUNREACH
```

The exclusions remove false matches that are not code: base64 image data in
`gui/res/chiaking_macos.svg`, base64 test data in `test/fec_test_cases.inl`, the munit
submodule's CI script, and the `EHOSTUNREACH` errno names in `lib/src/stoppipe.c`.

## Overall expected result

| | Before | After |
|---|---|---|
| Home-network play: discover or add, pair with PIN, stream, controller, audio | works | works, unchanged |
| PSN login for the account ID | works | works |
| Remote play over the internet | in the code; does not work for the owner | gone |
| curl, json-c, libevent, miniupnpc, libidn2, nghttp2, libpsl, libssh2 | linked | gone |
| `lib/` | about 31,800 lines | about 9,100 fewer |
| Tests | 61 functions, 125 runs | 49 functions, 113 runs (the 12 AIA tests go with the AIA code) |

## Worktree setup (all tasks)

```sh
# from the main checkout; X = gui | lib | build | docs, N = A | B | C | D (TSK-101 to TSK-104)
git worktree add ../chiaki-ng-wsN -b remove-remote/X apple-fork
cd ../chiaki-ng-wsN
git submodule update --init --recursive   # each worktree needs its own submodule checkouts
```

- Build folders are per worktree (`build-wsN`).
- `~/.cache/CPM` downloads are shared between worktrees.
- `scripts/build-macos.sh` creates a `.venv` in each worktree on first run.
- An agent started with the Agent tool's `isolation: "worktree"` gets the same separation.
- Commits: `git -c commit.gpgsign=false commit`, one commit per step, on the task's branch
  only. No pushing.
- After merging: `git worktree remove ../chiaki-ng-wsN` and delete the merged branch.

## IDs

The items of this plan have `XXX-NNN` IDs (`docs/PROCESS.md` §2a). Commits before 2026-12-05
use the old IDs.

| ID | Old ID | Meaning |
|---|---|---|
| TSK-101 | A | remove remote play from the GUI |
| TSK-102 | B | remove remote play from `lib/` |
| TSK-103 | C | remove remote-play build configuration |
| TSK-104 | D | update the docs for the removal of remote play |
