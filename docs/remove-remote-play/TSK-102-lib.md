# Task TSK-102: remove remote play from `lib/`

One agent does this whole task. Read `AGENTS.md` (repo root) and
[README.md](README.md) (the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `remove-remote/lib`, from `apple-fork` |
| Worktree | `../chiaki-ng-wsB` |
| Owns (edit only these) | `lib/**` (including `lib/CMakeLists.txt`), `test/**`, `third-party/CMakeLists.txt`, `.gitmodules`, the `third-party/curl` submodule |
| Must not edit | `gui/`, the root `CMakeLists.txt`, `cmake/`, `scripts/`, `docs/`, `PLAN.md` |
| Runs in parallel with | TSK-101 (GUI), TSK-103 (build), TSK-104 (docs). **Merged after TSK-101.** |

## 1. Why: the problem

Remote play over the internet does not work for the owner, and the owner decided to drop it
(PLAN §4 "Network scope"). In `lib/` it is the largest and most tangled part of the code:

- `lib/src/remote/`: about 8,150 lines. `holepunch.c` alone is 6,348; then RUDP and STUN.
- RUDP branches woven through the LAN code at every stage:
  - `session.c`: start, registration, data socket, switch message, request, ctrl port;
  - `ctrl.c`: a second receive loop, heartbeat timer, send path and handshake;
  - `regist.c`: a PSN registration variant;
  - `http.c`.
- AIA certificate code (`aia*.c`), which exists only to complete TLS chains for curl's
  connections to PSN.
- Four libraries that nothing else uses: curl (bundled as a submodule, pulling in libidn2,
  nghttp2, libpsl and libssh2), json-c, libevent and miniupnpc.

Removing it shrinks `lib/` by about 9,100 lines and removes four libraries that would each
need an iOS build later. It also removes the one part of `lib/` with no Apple-native
replacement (`docs/ARCHITECTURE.md` §4.2).

## 2. What to do

One commit per step, in this order. After each step: `scripts/build-macos.sh -l -n -b build-wsB`
(lib and tests only). **The GUI does not build on this branch** until task TSK-101 is merged,
because it still includes the headers this task deletes. That is expected. Do not edit
`gui/` to fix it.

Keep the **home-network side of every branch**. Where code says `if(session->rudp) { A } else { B }`,
keep B. Where it says `if(!session->rudp) { B }`, keep B unconditionally.

**Step 1. `session.h` and `session.c`.**
- Remove `#include "remote/holepunch.h"` and `"remote/rudp.h"` (`session.h:17-18`). Add any
  direct includes that code relied on transitively.
- From `ChiakiConnectInfo` remove `holepunch_session`, `rudp_sock`, `auto_regist` and
  `psn_account_id` (`session.h:86-89`). The connect info's `psn_account_id` is only copied
  inside `if(session->holepunch_session)` (`session.c:224-226`) and read only by PSN
  registration (`:472`).
- From `ChiakiSession` remove `holepunch_session`, `rudp` and `auto_regist` (`session.h:260`,
  `:273-274`), and their init and cleanup (`session.c:182-184`, `:224`, `:279-280`, `:295-298`).
- Remove these events:
  - `CHIAKI_EVENT_HOLEPUNCH` and the `data_holepunch` member (`session.h:159`, `:195`);
  - `CHIAKI_EVENT_REGIST` (`:160`);
  - `CHIAKI_EVENT_NICKNAME_RECEIVED`.

  The last two are fired only from `regist_cb` (`session.c:1112-1124`), which runs only for
  PSN registration.
- Remove `chiaki_session_set_stream_connection_switch_received` (`session.h:294`) and its
  callers.
- In `session_thread_func` and the helpers it calls:
  - the RUDP init (`session.c:450-459`);
  - the PSN registration block, the `auto_regist` quit, `regist_cb` and
    `session_check_state_pred_regist` (`:461-486`, and `regist_cb` near `:1105`);
  - the data-connection hole punch (`:568-595`). Pass `NULL` as the socket to
    `chiaki_senkusha_run` and `chiaki_stream_connection_run`. Both then open their own
    socket to the selected host (`senkusha.c:136`, `streamconnection.c:154`);
  - the switch-to-stream-connection message (`:648-655`);
  - the RUDP handshake (`:764-786`);
  - the holepunch host and port override (`:936-940`);
  - the RUDP branches at `:956`, `:983-984`, `:1007-1015`, `:1094`.

**Step 2. `ctrl.c` and `ctrl.h`.** Remove:
- `CTRL_RUDP_ERROR_LIMIT_MS`, `CTRL_RUDP_ERROR_RETRY_MS` and
  `CTRL_RUDP_HEARTBEAT_REP_INTERVAL_MS` (`ctrl.c:39-45`);
- `rudp_packet_type_data_offset` (`:114`);
- the RUDP heartbeat timing (`:437`, `:478-495`), keeping the TCP wait;
- the RUDP receive branch (`:546-650`), keeping the TCP `recv` branch;
- the RUDP sides of `:671`, `:701` and `:724-735`;
- the RUDP handshake (`:1216-1238`);
- the holepunch ctrl port (`:1351`): always use `SESSION_CTRL_PORT`;
- the RUDP HTTP request and ack (`:1371-1450`), keeping the TCP side;
- the `if` around `:1532`, keeping its body unconditionally;
- `rudp_recv_buf` (`ctrl.h:55`).

**Step 3. `regist.c`, `regist.h`, `rpcrypt.c`, `rpcrypt.h`, `test/regist.c`.**
- Remove `#include "remote/holepunch.h"` and `"remote/rudp.h"` (`regist.h:11-12`), and the
  `holepunch_info` and `rudp` fields (`regist.h:42`, `:46`). **Keep `psn_account_id`**: PIN
  registration of a PS5 sends it (`regist.c:211`).
- Remove the last parameter, `holepunch_info`, of `chiaki_regist_request_payload_format`
  (`regist.h:96`, `regist.c:168-190`), with its PSN branch.
- Remove the PSN branches at `regist.c:43`, `:239-301`, `:688-711` and `:765`.
- Remove `chiaki_rpcrypt_init_regist_psn` (`rpcrypt.h:33`, `rpcrypt.c:2101`). Its only
  caller was the PSN branch.
- In `test/regist.c:56`, drop the trailing `NULL` argument. The expected bytes do not change.

**Step 4. `http.c`, `http.h`, `thread.h`.**
- Remove `chiaki_send_recv_http_header_psn` (`http.h:41`, `http.c:221-254`) and the
  `rudp.h` includes (`http.h:8`, `http.c:7`).
- Remove `CHIAKI_THREAD_NAME_RUDP_SEND` (`thread.h:30`), and its entry in `thread.c` if
  thread names are listed there.

**Step 5. Delete the remote sources.**
- Delete `lib/src/remote/` (`holepunch.c`, `holepunch-test.c`, `rudp.c`, `rudpsendbuffer.c`,
  `stun.h`) and `lib/include/chiaki/remote/` (`holepunch.h`, `rudp.h`, `rudpsendbuffer.h`).
- Remove them and the `holepunch-test` target from `lib/CMakeLists.txt` (`:43`, `:90`,
  `:233-234`, and the other remote source entries).

**Step 6. Remove the AIA certificate code.**
- Delete `lib/src/aia.c`, `aia.h` and `aia_openssl.c`.
- Remove `#include "aia.h"` and the `chiaki_aia_init()` call from `chiaki_lib_init`
  (`lib/src/common.c:5`, `:108-110`).
- Remove the AIA sources and the `CHIAKI_CURL_SCHANNEL_AIA` define from `lib/CMakeLists.txt`
  (`:88-95`, `:121-122`).
- Delete `test/aia.c` and `test/aia_fixtures.inl`, and remove `aia.c` from
  `test/CMakeLists.txt` (`:21-23`).

**Step 7. Unlink curl, json-c, libevent and miniupnpc in `lib/CMakeLists.txt`.**
Remove:
- the json-c block (`:150-163`);
- the miniupnpc block (`:165-172`);
- the libevent block, including the `if(TARGET event_core_static)` branch;
- `target_link_libraries(chiaki-lib CURL::libcurl)`.

**Step 8. Remove the bundled curl.**
1. Remove the curl block in `third-party/CMakeLists.txt` (`:58-87`, from
   `if(NOT CHIAKI_USE_SYSTEM_CURL)` to its `endif()`). Keep the surrounding `if` only if
   something else needs it.
2. Run `git submodule deinit -f third-party/curl && git rm third-party/curl`. This also
   updates `.gitmodules`.

**Step 9 (optional, last, separate commit). Drop the always-`NULL` socket parameter.**
After TSK-102 step 1, `chiaki_senkusha_run`, `chiaki_stream_connection_run` and `chiaki_takion_connect`
are always called with `NULL`. Remove the parameter and the dead `else` branches
(`senkusha.h:44`, `streamconnection.h:89`, `takion.h:193`). Skip this step if time is short.

Line numbers are from `apple-fork` at the time of writing; use the names to find the code
if they have drifted.

## 3. Expected result

All of these hold on branch `remove-remote/lib`:

1. `scripts/build-macos.sh -l -b build-wsB` builds `lib/` and the tests, and reports
   **113 of 113** passing. The 12 `aia` tests are gone; every other test passes unchanged,
   including `regist/request_payload_ps4_pre10` with its original expected bytes. Any other
   count, or any failure, means the removal took something the LAN path needs: find it
   and fix it.
2. This finds nothing:
   ```sh
   grep -rniE "holepunch|rudp|stun|curl|json_object|json-c|event2|libevent|miniupnpc|chiaki_aia|regist_psn|NICKNAME_RECEIVED|EVENT_REGIST|auto_regist" \
     lib test third-party/CMakeLists.txt
   ```
3. `otool -L build-wsB/test/chiaki-unit` lists none of: curl, json-c, libevent, miniupnpc,
   libidn2, nghttp2, libpsl, libssh2.
4. `git submodule status` shows no `third-party/curl`.
5. Eight commits, TSK-102 steps 1 to 8 (nine with TSK-102 step 9), on `remove-remote/lib`. Nothing outside the
   owned files changed: `git diff --stat apple-fork -- gui cmake scripts docs PLAN.md CMakeLists.txt`
   is empty.

## 4. Report back

Report:
- the commit list;
- the test line (`113 of 113`);
- the grep and `otool` results;
- the line count removed (`git diff --shortstat apple-fork`);
- any removed symbol that turned out to be needed by the LAN path;
- any symbol you removed that is not in the contract in [README.md](README.md). Task TSK-101
  depends on that list, so stop and report rather than widening it silently.
