# Plan: remove remote play over the internet

Written 2026-12-03. Decision: HANDOVER §4 "Network scope" and `ARCHITECTURE.md` §4.2. The
fork targets the home network only. Players outside the home use their own VPN (for
example Tailscale) and add the console as a manual host.

Every reference below was found with `grep` on branch `apple-fork` at `3a1c5e3d`. Line
numbers drift as commits land; the function and file names are the stable anchors.

## 0. Summary

### Why: the problem

- **The feature does not work for the owner.** Remote play over the internet (PSN hole
  punching) has never connected reliably for the owner, and the owner plays at home.
- **It is the largest and most tangled part of the code.** About 9,100 lines in `lib/`
  (`holepunch.c` alone is 6,348), plus RUDP branches woven through the session, control and
  registration code, plus a token flow, a host list, a settings tab and reminders in `gui/`.
- **It carries four libraries nothing else needs:** curl (with four more libraries it pulls
  in: libidn2, nghttp2, libpsl, libssh2), json-c, libevent and miniupnpc, plus the AIA
  certificate code that exists only for curl's connections to PSN.
- **It blocks the Apple-native goal.** These libraries must each be built for iOS (Step 5),
  and `holepunch.c` is the one part with no cheap native replacement (`ARCHITECTURE.md`
  §4.2). Every other dependency has an Apple framework waiting.
- **A VPN already solves the use case.** Tailscale or similar puts a remote client on the
  home network, where the normal LAN path works with a manual host.

### What to do

Delete remote play end to end, keeping every home-network feature:

1. `gui/`: remove PSN tokens, PSN remote hosts, the Remote settings tab, the PSN reminders
   and all holepunch calls. Keep the PSN login that fetches the account ID (PS5 pairing
   needs it).
2. `lib/`: remove the hole punching, RUDP and STUN code, PSN auto-registration and the AIA
   code; keep only the home-network side of every branch.
3. Build: drop curl, json-c, libevent and miniupnpc and their options and modules.
4. Docs: record the new state.

The four run in parallel in separate worktrees (§6).

### Expected result

| | Before | After |
|---|---|---|
| Home-network play: discover or add the PS5, pair with the PIN, stream, controller, audio | works | **works, unchanged** |
| PSN login for the account ID | works | **works** |
| Remote play over the internet through PSN | in the code, does not work for the owner | **gone**; use a VPN and a manual host |
| Lines in `lib/` | 31,800 approx. | about 9,100 fewer |
| Libraries linked | includes curl, json-c, libevent, miniupnpc, libidn2, nghttp2, libpsl, libssh2 | **none of these** |
| Unit tests | 61 functions, 125 runs, all pass | **49 functions, 113 runs, all pass** (the 12 AIA tests go with the AIA code) |
| Libraries left to build for iOS in Step 5 | 4 more | 4 fewer |

## 1. Scope

### 1.1 Goes

| Feature | Where |
|---|---|
| PSN hole punching, STUN, UPnP port mapping, port guessing | `lib/src/remote/holepunch.c` (6,348), `stun.h` |
| RUDP (ctrl and HTTP over the punched UDP socket) | `lib/src/remote/rudp.c`, `rudpsendbuffer.c`, `lib/include/chiaki/remote/*.h` |
| PSN auto-registration (registers through PSN instead of the PIN) | `session.c`, `regist.c`, `rpcrypt.c` (`chiaki_rpcrypt_init_regist_psn`) |
| PSN tokens (access, refresh, expiry), the token dialog, token refresh, PSN remote hosts | `gui/` (§3) |
| The Remote settings tab (PSN login/reset, port guessing) | `SettingsDialog.qml` |
| The "Would you like to connect to PSN?" reminders | `MainView.qml`, `RemindDialog.qml`, `SteamShortcutDialog.qml` |
| AIA certificate fetching (exists only for curl's TLS to PSN) | `lib/src/aia.c`, `aia.h`, `aia_openssl.c`, `test/aia.c`, `test/aia_fixtures.inl` |
| curl (bundled submodule), json-c, libevent, miniupnpc | `third-party/curl`, CMake (§4) |
| Go helper scripts for PSN tokens | `scripts/holepunch/` (5 tracked files) |

### 1.2 Stays

| Feature | Why it is unaffected |
|---|---|
| LAN discovery, wake, manual hosts | `discovery.c`, `discoveryservice.c`: plain UDP, no remote code. |
| PIN registration | `regist.c` without the `holepunch_info` branches: plain TCP. |
| Streaming | `session.c` without the `rudp` branches; `senkusha.c`, `streamconnection.c` and `takion.c` already handle a NULL socket by opening their own. |
| **PSN login for the account ID** | PS5 registration needs the account ID. `PSNLoginDialog.qml` and `psnaccountid.cpp` stay, with two changes (§3.2). |
| Tailscale and other VPNs | A manual host address, wake and streaming are unicast. Only broadcast discovery fails across most VPNs, and it is not needed with a manual host. |

## 2. `lib/` inventory

### 2.1 `session.h` and `session.c`

| Item | Location | Action |
|---|---|---|
| `#include "remote/holepunch.h"`, `"remote/rudp.h"` | `session.h:17-18` | Remove. Check that nothing else relied on these headers' transitive includes. |
| `ChiakiConnectInfo.holepunch_session`, `.rudp_sock`, `.auto_regist` | `session.h:86-88` | Remove. |
| `ChiakiConnectInfo.psn_account_id` and the session's copy | `session.h:89`; `session.c:224-226` | Remove. Only copied inside `if(session->holepunch_session)` and read only by PSN registration (`session.c:472`). `ChiakiRegistInfo.psn_account_id` **stays**: PIN registration of a PS5 sends it (`regist.c:211`). |
| `CHIAKI_EVENT_HOLEPUNCH` and `data_holepunch` in the event union | `session.h:159`, `:195` | Remove. |
| `CHIAKI_EVENT_REGIST` | `session.h:160` | Fired only by `regist_cb` for auto-registration (`session.c:1112`). Remove, with its handler in `gui/`. |
| `CHIAKI_EVENT_NICKNAME_RECEIVED` | `session.h`; `session.c:1124` | Remove. Its only source is `regist_cb`, which only runs for PSN registration. |
| `ChiakiSession.holepunch_session`, `.rudp`, `.auto_regist` | `session.h:260`, `:273-274` | Remove. |
| Init, fini and error-path cleanup of both | `session.c:182-184`, `:224`, `:279-280`, `:295-298` | Remove. |
| RUDP init at session start | `session.c:450-459` | Remove. |
| PSN registration block (`if(session->rudp)`) and the `auto_regist` quit | `session.c:461-486` | Remove, with `regist_cb` and `session_check_state_pred_regist` if nothing else uses them. |
| Data-connection hole punch, `data_sock` | `session.c:568-595` | Remove the block; pass `NULL` to `chiaki_senkusha_run` and `chiaki_stream_connection_run`. |
| Switch-to-stream-connection message | `session.c:648-655` | Remove. |
| RUDP handshake in the session request thread | `session.c:764-786` | Remove. |
| Host address and ctrl port from the holepunch session | `session.c:936-940` | Remove; always use the configured host and `SESSION_PORT`. |
| `if(!session->rudp)` guards and the RUDP HTTP path | `session.c:956`, `:983-984`, `:1007-1015`, `:1094` | Keep the non-RUDP side of each branch only. |
| `chiaki_session_set_stream_connection_switch_received` | `session.h:294` | Remote-only (RUDP switch message). Remove, with its callers. |
| `chiaki_socket_t *` parameter of `chiaki_senkusha_run`, `chiaki_stream_connection_run`, `chiaki_takion_connect` | `senkusha.h:44`, `streamconnection.h:89`, `takion.h:193` | Optional cleanup: after the removal it is always `NULL` (both functions open their own socket then; verified at `senkusha.c:136`, `streamconnection.c:154`). Drop the parameter and the `else` branches, in a separate commit after commit 2, if wanted. |

### 2.2 `ctrl.c` and `ctrl.h`

| Item | Location | Action |
|---|---|---|
| `CTRL_RUDP_*` constants | `ctrl.c:39-45` | Remove. |
| `rudp_packet_type_data_offset` | `ctrl.c:114` | Remove. |
| RUDP heartbeat timing in the ctrl loop | `ctrl.c:437`, `:478-495` | Remove; keep the TCP wait (`chiaki_stop_pipe_select_single`). |
| RUDP receive path | `ctrl.c:546-650` | Remove the `if(ctrl->session->rudp)` branch; keep the TCP `recv` branch. |
| RUDP-only branches in message handling and send | `ctrl.c:671`, `:701`, `:724-735` | Keep the TCP side. |
| RUDP handshake in ctrl connect | `ctrl.c:1216-1238` | Remove. |
| Ctrl port from the holepunch session | `ctrl.c:1351` | Always `SESSION_CTRL_PORT`. |
| RUDP HTTP request and ack | `ctrl.c:1371-1450` | Keep the TCP side. |
| `if(!ctrl->session->rudp)` | `ctrl.c:1532` | Keep the body unconditionally. |
| `rudp_recv_buf[520]` | `ctrl.h:55` | Remove. |

### 2.3 `regist.c` and `regist.h`

| Item | Location | Action |
|---|---|---|
| `#include "remote/holepunch.h"`, `"remote/rudp.h"` | `regist.h:11-12` | Remove. |
| `ChiakiRegistInfo.holepunch_info`, `.rudp` | `regist.h:42`, `:46` | Remove. |
| `holepunch_info` parameter of `chiaki_regist_request_payload_format` | `regist.h:96`, `regist.c:168-190` | Remove the parameter and the PSN branch. **Public API change:** callers are `regist.c:254` and `test/regist.c:56` (passes `NULL`). |
| PSN-registration branches | `regist.c:43`, `:239-301`, `:688-711`, `:765` | Keep the PIN/TCP side only. |
| `chiaki_rpcrypt_init_regist_psn` | `rpcrypt.h:33`, `rpcrypt.c:2101` | Remove; its only caller is the PSN branch. No test covers it. |

### 2.4 `http.c`, `http.h`, `thread.h`

| Item | Location | Action |
|---|---|---|
| `chiaki_send_recv_http_header_psn` and `#include <chiaki/remote/rudp.h>` | `http.h:8`, `:41`; `http.c:7`, `:221-254` | Remove. The plain HTTP functions stay; `test/http.c` covers them. |
| `CHIAKI_THREAD_NAME_RUDP_SEND` | `thread.h:30` | Remove, with its entry in `thread.c` if the names are listed there. |

### 2.5 AIA and library init

| Item | Location | Action |
|---|---|---|
| `aia.c`, `aia.h`, `aia_openssl.c` | `lib/src/` | Delete. Callers: `holepunch.c` and `common.c` only. |
| `chiaki_aia_init()` in `chiaki_lib_init` | `common.c:5`, `:108-110` | Remove. |
| `CHIAKI_CURL_SCHANNEL_AIA` | `lib/CMakeLists.txt:121-122` | Remove (Windows leftover). |

### 2.6 Files deleted outright

`lib/src/remote/` (holepunch.c, holepunch-test.c, rudp.c, rudpsendbuffer.c, stun.h),
`lib/include/chiaki/remote/` (holepunch.h, rudp.h, rudpsendbuffer.h), `lib/src/aia*.{c,h}`.
About 9,100 lines.

## 3. `gui/` inventory

### 3.1 C++

| Item | Location | Action |
|---|---|---|
| `#include "chiaki/remote/holepunch.h"` | `qmlbackend.cpp:8`, `streamsession.cpp:9` | Remove. |
| `PsnConnectionWorker` and the `psnConnect` signal | `qmlbackend.h:47-52`, `:216`; `qmlbackend.cpp:298-302`, `:1126` | Remove. |
| PSN host list: `psn_hosts`, `psn_nickname_hosts`, `updatePsnHosts*`, the watcher and future | `qmlbackend.h:270-303`, `:328-329`; `qmlbackend.cpp:303`, `:357`, `:636`, `:827-847`, `:1363`, `:1583`, `:1660-1664` | Remove. |
| `PsnHost` class | `host.h:113` | Remove if nothing else uses it. |
| `duid` on servers and session info (selects the PSN path) | `qmlbackend.h:254-255`; `qmlbackend.cpp:562-582`, `:784-811`, `:1103`, `:1319`, `:1408`, `:1459-1487`, `:1623-1652`; `registDialogRequested(…, duid)` | Remove the field and the PSN branch at each site. |
| `refreshPsnToken` and the four `PSNToken` call sites | `qmlbackend.h:196`; `qmlbackend.cpp:382-435`, `:661-695`, `:1334-1345`, `:1502-1513` | Remove; keep the non-PSN path at each site. |
| `psnCredsExpired` | `qmlbackend.cpp`, `Main.qml:530-539` | Remove. |
| `DataHolepunchProgress` signal and handler | `streamsession.h:334`; `streamsession.cpp:1991`; `qmlbackend.cpp:1079` | Remove. |
| `QmlRegist` setting `holepunch_info`, `rudp` to NULL | `qmlbackend.cpp:1261-1262` | Remove the two lines (the fields no longer exist). |
| `StreamSession` PSN members: `duid`, `psn_token`, `psn_account_id`, `auto_regist`, `holepunch_session` | `streamsession.h:79`, `:94-96`, `:112-113`, `:225`; `streamsession.cpp:73-74`, `:91`, `:126-129`, `:172`, `:268`, `:283`, `:327-339` | Remove; drop the constructor parameters. |
| `InitiatePsnConnection`, `ConnectPsnConnection` | `streamsession.h:262`, `:304`; `streamsession.cpp:2134-2212` | Remove. |
| Quit-retry check on `holepunch_session` | `streamsession.cpp:1975` | Drop the `!holepunch_session` term. |
| `psntoken.cpp`, `psntoken.h` | `gui/` | Delete; remove from `gui/CMakeLists.txt`. |
| Settings: PSN auth token, refresh token, expiry; port guessing enabled, count, socket count | `settings.h:421-428` and around; `settings.cpp:869-898`, `:936-961` | Remove getters, setters and the `QmlSettings` properties. Old keys in existing settings files are ignored (QSettings keeps unknown keys harmlessly). |
| `remotePlayAsk` setting | `qmlsettings`, `settings` | Remove. |

### 3.2 Kept, but changed

| Item | Change |
|---|---|
| `QmlBackend::psnLoginUrl()` (`qmlbackend.cpp:1557-1563`) | It calls `chiaki_holepunch_generate_client_device_uid` from `holepunch.c`. Move that generator first: 16 random bytes from `chiaki_random_bytes_crypt`, hex, behind the `DUID_PREFIX` `"0000000700410080"`, 49 chars. Recommended home: `gui/` (its only caller). |
| `PSNAccountID` (`psnaccountid.cpp:30-32`) | It stores the access token, refresh token and expiry as a side effect. Drop those three lines; keep `SetPsnAccountId`. |

### 3.3 QML

| File | Action |
|---|---|
| `PSNTokenDialog.qml` (428 lines), `PsnView.qml` (246 lines) | Delete; remove from `qml.qrc`. |
| `SettingsDialog.qml` Remote tab | Remove the tab button (`:374-403`) and its page (`:2795` onward: PSN login/reset, port guessing). Fix the tab indices and the focus-chain function that refers to `openPsnLogin` and `resetPsnTokens` (`:122-125`). |
| `Main.qml` | Remove `showPsnView`, `showPSNTokenDialog`, the `onShowPsnView` and creds-expired handlers, and the `PsnView` component. |
| `MainView.qml` | Remove the PSN reminder (`:18-23`), the token refresh on load (`:57`) and the Refresh PSN Hosts button (`:126-140`); PSN remote host entries in the host list (`:274`). |
| `RemindDialog.qml`, `SteamShortcutDialog.qml` | Remove the chained PSN reminder. |
| `PSNLoginDialog.qml` | Remove the `remotePlayAsk` branch in `close()` (`:45`). The account-ID flow stays. |

## 4. Build system

| Item | Location | Action |
|---|---|---|
| `CHIAKI_ENABLE_RUDP` | `CMakeLists.txt:22` | Remove. It is declared and never read. |
| `CHIAKI_USE_SYSTEM_CURL` and the `find_package(CURL …)` block | `CMakeLists.txt:37`, `:73-79` | Remove. |
| `CHIAKI_LIB_JSONC_EXTERNAL_PROJECT`, `CHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT` and their includes | `CMakeLists.txt:38-39`, `:158-163` | Remove. |
| json-c, miniupnpc, libevent, `CURL::libcurl` linking | `lib/CMakeLists.txt` (around `:150-190`) | Remove. |
| Remote and AIA sources, `holepunch-test` target | `lib/CMakeLists.txt:43`, `:88-95`, `:233-234` | Remove. |
| libevent in `cmake/Dependencies.cmake` | the `CPMAddPackage(NAME libevent …)` block and the `CMAKE_POLICY_VERSION_MINIMUM` line | Remove. opus stays. |
| `cmake/FindCURL.cmake`, `JsoncExternalProject.cmake`, `MiniupnpcExternalProject.cmake` | `cmake/` | Delete. |
| Bundled curl | `third-party/CMakeLists.txt:58-87`; `.gitmodules` entry; `third-party/curl` | Remove the block, then `git submodule deinit -f third-party/curl && git rm third-party/curl`. |
| `test/aia.c` | `test/CMakeLists.txt:21-23` | Remove. |
| `scripts/build-macos.sh` | the `-l` path that adds `CHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT` | Remove. |

After this, Homebrew needs fewer packages: `json-c`, `libevent` and `miniupnpc` drop out of
the prerequisites; `libidn2`, `nghttp2`, `libpsl` and `libssh2` stop being linked (they came
in through curl).

## 5. Tests: expected result

| | Before | After |
|---|---|---|
| Test functions | 61 | **49** |
| Runs | 125 | **113** |

The 12 `aia` tests go with the AIA code. No other test touches remote code. `test/regist.c`
changes one call (the dropped `holepunch_info` argument) and must still pass with the same
expected bytes. Every other test must pass unchanged. A different count, or any failure,
means the removal took something the LAN path needs.

## 6. Parallel execution in worktrees

The work splits into four workstreams that run at the same time, each in its own git
worktree and branch. They can run in parallel because:

1. **Each file belongs to exactly one workstream** (§6.2), so merges cannot conflict.
2. **The interface between `gui/` and `lib/` is fixed up front** (§6.1), so neither side
   waits for the other.
3. **Each workstream has its own standalone check** (§6.3), and one integration check runs
   after all merges (§6.5).

### 6.1 Interface contract (fixed before any work starts)

These `lib/` public symbols are **removed** by workstream B. After workstream A, `gui/`
must not refer to any of them. Counts are current `gui/` references.

| Symbol | `gui/` refs | Notes |
|---|---|---|
| `#include <chiaki/remote/holepunch.h>`, `<chiaki/remote/rudp.h>` | 2 | |
| All `chiaki_holepunch_*` functions, `ChiakiHolepunch*` types | 12 + 4 | Includes `chiaki_holepunch_generate_client_device_uid`; A copies it into `gui/` (§3.2). |
| `CHIAKI_DUID_STR_SIZE`, `DUID_PREFIX` | 1 | A defines its own constants in `gui/`. |
| `ChiakiConnectInfo.holepunch_session`, `.rudp_sock`, `.auto_regist`, `.psn_account_id` | (in 19 / 7 / 8 refs) | `gui/` stops setting them. Safe against the current `lib/` because `streamsession.cpp:259` zero-initialises the struct (`= {}`). |
| `ChiakiRegistInfo.holepunch_info`, `.rudp` | 2 | `qmlbackend.cpp:1261-1262`; also zero-initialised (`:1254`). `ChiakiRegistInfo.psn_account_id` stays. |
| `CHIAKI_EVENT_HOLEPUNCH`, `data_holepunch` | 1 + 1 | Event handler cases in `streamsession.cpp`. |
| `CHIAKI_EVENT_REGIST`, `CHIAKI_EVENT_NICKNAME_RECEIVED` | 1 + 1 | Same. |
| `chiaki_session_set_stream_connection_switch_received` | 0 | |

Everything else in `lib/`'s public API stays exactly as it is. In particular
`chiaki_regist_request_payload_format` loses its last parameter, but `gui/` does not call it.
Nothing in `cli/` uses any removed symbol.

### 6.2 Workstreams and file ownership

| WS | Branch | Owns (only this workstream edits these) | Content |
|---|---|---|---|
| **A: GUI** | `remove-remote/gui` | `gui/**` | §3 entirely, including the DUID generator copy and the `PSNAccountID` change. |
| **B: lib** | `remove-remote/lib` | `lib/**` (incl. `lib/CMakeLists.txt`), `test/**`, `third-party/CMakeLists.txt`, `.gitmodules`, `third-party/curl` | §2 entirely; `lib/CMakeLists.txt` sources and linking (curl, json-c, miniupnpc, libevent, `holepunch-test`, AIA); `test/regist.c` call; delete `test/aia*`; remove the bundled curl block and submodule. |
| **C: build** | `remove-remote/build` | root `CMakeLists.txt`, `cmake/**`, `scripts/build-macos.sh` | Root options (`CHIAKI_ENABLE_RUDP`, `CHIAKI_USE_SYSTEM_CURL` and its `find_package`, `CHIAKI_LIB_JSONC_EXTERNAL_PROJECT`, `CHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT` and their includes); delete `cmake/FindCURL.cmake`, `JsoncExternalProject.cmake`, `MiniupnpcExternalProject.cmake`; remove libevent from `cmake/Dependencies.cmake`; drop the miniupnpc branch and the json-c, libevent, miniupnpc prerequisites from the build script. |
| **D: docs** | `remove-remote/docs` | `docs/**`, `HANDOVER.md`, `scripts/holepunch/` | §6 step 4 content below; delete `scripts/holepunch/`. |

**Why the split is buildable:** C only removes options and modules that become unused, and
it never removes something `lib/` still needs. With C alone, `lib/` still links json-c and
libevent through pkg-config (the fallback branches stay in B's file until B removes them),
and the bundled curl still builds (that block belongs to B). B removes code and its build
wiring together, inside files B owns.

### 6.2a Task list: why, what, expected result

Each task is one commit on its workstream's branch, in the order listed. "Where" points to
the inventory rows in §2-§4 that hold the exact locations.

#### Workstream A: GUI (`remove-remote/gui`)

**A1. Copy the device-ID (DUID) generator into `gui/`**
- *Why:* the PSN login for the account ID builds its URL with
  `chiaki_holepunch_generate_client_device_uid`, which lives in `holepunch.c`. B deletes that
  file; without a copy, PS5 pairing loses its account-ID login.
- *What:* a small function in `gui/` (next to `QmlBackend::psnLoginUrl`) that takes 16 bytes
  from `chiaki_random_bytes_crypt` and writes `"0000000700410080"` plus 32 hex characters
  (49 bytes with the terminator). `psnLoginUrl` calls it. Drop the `CHIAKI_DUID_STR_SIZE` use.
  Where: §3.2.
- *Expected:* the login URL has the same shape as before (`duid=` + 16-char prefix + 32 hex);
  `gui/` no longer calls `chiaki_holepunch_generate_client_device_uid`; the account-ID login
  still completes.

**A2. Make `PSNAccountID` store only the account ID**
- *Why:* it also stores the access token, refresh token and expiry, which only remote play
  uses. Left in, the app keeps writing dead secrets to its settings.
- *What:* remove the three token setters in `psnaccountid.cpp:30-32`; keep
  `SetPsnAccountId`. Where: §3.2.
- *Expected:* after a PSN login, the settings file gains `psn_account_id` and no token keys.

**A3. Remove the PSN connection from `StreamSession`**
- *Why:* it is the code that starts a hole-punched session, and it uses most of the §6.1
  symbols (`holepunch_session`, `chiaki_holepunch_*`, the three events).
- *What:* remove the members `duid`, `psn_token`, `psn_account_id`, `auto_regist`,
  `holepunch_session` and their constructor parameters; `InitiatePsnConnection`,
  `ConnectPsnConnection`; setting the remote connect-info fields; the `!holepunch_session`
  term in the quit-retry check; `DataHolepunchProgress`; the `CHIAKI_EVENT_HOLEPUNCH`,
  `CHIAKI_EVENT_REGIST` and `CHIAKI_EVENT_NICKNAME_RECEIVED` cases; the `holepunch.h`
  include. Where: §3.1 rows for `StreamSession`.
- *Expected:* `streamsession.cpp` and `.h` contain no §6.1 symbol; a LAN stream still starts.

**A4. Remove PSN hosts and the PSN connection worker from `QmlBackend`**
- *Why:* PSN hosts are consoles reachable only through PSN, and choosing one is what starts
  a remote session. With remote play gone they can never connect.
- *What:* remove `PsnConnectionWorker` and `psnConnect`; `psn_hosts`,
  `psn_nickname_hosts`, `updatePsnHosts*` with the watcher and future; the `duid` field on
  servers and session info and the PSN branch at each use; the `duid` parameter of
  `registDialogRequested`; the `DataHolepunchProgress` handler; the `holepunch_info` and
  `rudp` lines in `registerHost`; the `PsnHost` class in `host.h` if nothing else uses it;
  the `holepunch.h` include. Where: §3.1 rows for `QmlBackend`.
- *Expected:* the host list holds discovered, manual and registered consoles only;
  `qmlbackend.*` and `host.h` contain no §6.1 symbol.

**A5. Remove the PSN token refresh**
- *Why:* the tokens exist only to talk to PSN's remote-play servers. Refreshing them
  makes network calls to Sony at every start for nothing.
- *What:* remove `refreshPsnToken` and the four `PSNToken` call sites (keep the non-PSN path
  at each), `psnCredsExpired`; delete `psntoken.cpp` and `psntoken.h` and take them out of
  `gui/CMakeLists.txt`. Where: §3.1.
- *Expected:* no `PSNToken` anywhere; starting the app makes no request to Sony's token
  endpoint (visible in the terminal log).

**A6. Remove the remote-only settings**
- *Why:* PSN tokens, port guessing and `remotePlayAsk` configure only remote play.
- *What:* remove from `Settings` and `QmlSettings`: PSN auth token, refresh token, expiry;
  port guessing enabled, count and socket count; `remotePlayAsk`. Keep `psnAccountId`.
  Where: §3.1 last two rows.
- *Expected:* `QmlSettings` exposes `psnAccountId` as its only PSN property; existing
  settings files still load (QSettings ignores the old keys).

**A7. Remove the remote-play screens and prompts from QML**
- *Why:* they show removed features, and they read the properties A5 and A6 remove. QML is
  checked at run time, not compile time: a stale reference builds fine and then fails with
  a `ReferenceError` or "Cannot read property" when the screen opens.
- *What:* delete `PSNTokenDialog.qml` and `PsnView.qml` and their `qml.qrc` entries; remove
  the Remote tab and its page from `SettingsDialog.qml` and fix the tab indices and the
  focus-chain function; remove `showPsnView`, `showPSNTokenDialog` and their handlers from
  `Main.qml`; remove the PSN reminder, the token refresh and the Refresh PSN Hosts button
  from `MainView.qml`; remove the chained reminders from `RemindDialog.qml` and
  `SteamShortcutDialog.qml`; remove the `remotePlayAsk` branch from `PSNLoginDialog.qml`.
  Where: §3.3.
- *Expected:* the terminal log shows no QML warnings while you open the main screen, every
  settings tab, the add-console dialog and the PSN login; Settings has no Remote tab.

#### Workstream B: lib (`remove-remote/lib`)

**B1. Strip the remote paths from `session.h` and `session.c`**
- *Why:* the session thread interleaves RUDP and hole punching with the LAN flow at every
  stage (start, registration, data socket, switch message, request, ctrl port).
- *What:* remove the remote includes, connect-info and session fields, the two events,
  `chiaki_session_set_stream_connection_switch_received`, the PSN registration block with
  `regist_cb`, and every `if(session->rudp)` / `holepunch_session` branch, keeping the LAN
  side; pass `NULL` as the data socket. Add direct includes where the old headers supplied
  them transitively. Where: §2.1.
- *Expected:* `lib/` builds; the session thread runs request → ctrl → Senkusha → stream
  connection with no remote branch left.

**B2. Strip RUDP from `ctrl.c` and `ctrl.h`**
- *Why:* the control channel has a second receive loop, heartbeat timer, send path and
  handshake for RUDP alongside the TCP ones.
- *What:* remove the `CTRL_RUDP_*` constants, `rudp_packet_type_data_offset`, the RUDP
  receive branch, heartbeat timing, send branch, handshake and HTTP path; always use
  `SESSION_CTRL_PORT`; drop `rudp_recv_buf`. Where: §2.2.
- *Expected:* `ctrl.c` holds only the TCP control channel; `lib/` builds.

**B3. Strip PSN registration from `regist.c`, `regist.h` and `rpcrypt.c`**
- *Why:* registration has a PSN variant (over RUDP, with PSN-specific crypto) next to the PIN
  variant over TCP. Only the PIN variant remains reachable.
- *What:* remove `holepunch_info` and `rudp` from `ChiakiRegistInfo`, the PSN branches in
  `regist.c`, the `holepunch_info` parameter of `chiaki_regist_request_payload_format`, and
  `chiaki_rpcrypt_init_regist_psn`; update the one call in `test/regist.c`. Keep
  `ChiakiRegistInfo.psn_account_id`. Where: §2.3.
- *Expected:* `regist/request_payload_ps4_pre10` still passes with the same expected bytes;
  PIN registration code is unchanged apart from the removed branches.

**B4. Remove the RUDP HTTP helper and thread name**
- *Why:* `chiaki_send_recv_http_header_psn` and `CHIAKI_THREAD_NAME_RUDP_SEND` serve only RUDP.
- *What:* remove them from `http.c`, `http.h` and `thread.h` (and `thread.c` if it lists
  names). Where: §2.4.
- *Expected:* the `http` tests still pass (they cover the plain HTTP functions).

**B5. Delete the remote sources**
- *Why:* after B1-B4 nothing calls into them.
- *What:* delete `lib/src/remote/` and `lib/include/chiaki/remote/`; remove them and the
  `holepunch-test` target from `lib/CMakeLists.txt`. Where: §2.6, §4.
- *Expected:* about 8,150 lines gone; `lib/` builds.

**B6. Remove the AIA certificate code**
- *Why:* it completes TLS certificate chains for curl's connections to PSN; with
  `holepunch.c` gone its only remaining caller is library init.
- *What:* delete `aia.c`, `aia.h`, `aia_openssl.c`; remove `chiaki_aia_init` from
  `common.c`; remove them and `CHIAKI_CURL_SCHANNEL_AIA` from `lib/CMakeLists.txt`; delete
  `test/aia.c` and `test/aia_fixtures.inl` and their line in `test/CMakeLists.txt`.
  Where: §2.5.
- *Expected:* tests drop from 125 to **113 runs** (the 12 `aia` tests), all passing.

**B7. Unlink curl, json-c, libevent and miniupnpc from `lib/`**
- *Why:* after B5 and B6 no `lib/` code includes them.
- *What:* remove their `find`/`pkg_search_module` blocks and `target_link_libraries`
  entries from `lib/CMakeLists.txt`, including the `event_core_static` branch added for
  CPM. Where: §4.
- *Expected:* `otool -L build-wsB/test/chiaki-unit` lists none of them, nor libidn2,
  nghttp2, libpsl or libssh2.

**B8. Remove the bundled curl**
- *Why:* nothing links curl after B7, and the submodule is a large checkout.
- *What:* remove the curl block in `third-party/CMakeLists.txt`; then
  `git submodule deinit -f third-party/curl && git rm third-party/curl` (also removes the
  `.gitmodules` entry). Where: §4.
- *Expected:* configure no longer builds curl; `git submodule status` lists no curl;
  tests 113 of 113.

**B9. (Optional, separate commit) Drop the always-`NULL` socket parameter**
- *Why:* after B1, `chiaki_senkusha_run`, `chiaki_stream_connection_run` and
  `chiaki_takion_connect` are always called with `NULL` and keep an unused `else` branch.
- *What:* remove the parameter and the branch. Where: §2.1 last row.
- *Expected:* simpler signatures; tests 113 of 113. Skip if B runs late; nothing depends on it.

#### Workstream C: build (`remove-remote/build`)

**C1. Remove the remote-only root CMake options**
- *Why:* `CHIAKI_ENABLE_RUDP` is already read by nothing; the curl, json-c and miniupnpc
  options only choose how to supply libraries that B removes.
- *What:* in the root `CMakeLists.txt`, remove `CHIAKI_ENABLE_RUDP`,
  `CHIAKI_USE_SYSTEM_CURL` with its `find_package(CURL …)` block,
  `CHIAKI_LIB_JSONC_EXTERNAL_PROJECT` and `CHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT` with their
  `include()`s. Where: §4.
- *Expected:* full build still works on C alone (lib falls back to pkg-config for json-c,
  and the bundled curl block is still in B's file); tests 125 of 125.

**C2. Delete the unused CMake modules**
- *Why:* after C1 nothing includes them.
- *What:* delete `cmake/FindCURL.cmake`, `cmake/JsoncExternalProject.cmake`,
  `cmake/MiniupnpcExternalProject.cmake`. Where: §4.
- *Expected:* configure and build unchanged.

**C3. Stop fetching libevent**
- *Why:* libevent was pinned in `cmake/Dependencies.cmake` only because `holepunch.c` uses it.
- *What:* remove its `CPMAddPackage` block and the `CMAKE_POLICY_VERSION_MINIMUM` line; keep
  opus and the availability-check flags. Where: §4.
- *Expected:* configure prints only `CPM: Adding package opus@1.6.1`. On C alone, `lib/`
  links Homebrew's libevent through the pkg-config fallback until B7 lands.

**C4. Update the build script**
- *Why:* it still forces the miniupnpc external project for `-l` builds and lists the
  removed libraries as prerequisites.
- *What:* in `scripts/build-macos.sh`, remove the miniupnpc branch and drop `json-c`,
  `libevent` and `miniupnpc` from the prerequisite list. Where: §4.
- *Expected:* the help text no longer mentions them; `-l` and full builds still work.

#### Workstream D: docs (`remove-remote/docs`)

**D1. Add an "after removal" note to `BASELINE.md`**
- *Why:* the baseline is the record of test results; a drop from 125 to 113 runs needs a
  stated cause, or it looks like lost tests.
- *What:* a short section: 49 functions, 113 runs, the 12 `aia` tests removed with the AIA
  code, the libraries that left. The original table stays.
- *Expected:* someone comparing a later run with the baseline knows 113 is correct.

**D2. Update `ARCHITECTURE.md`**
- *Why:* it lists `remote/`, curl, json-c, libevent, miniupnpc and AIA as present.
- *What:* remove them from the §1 diagram and table and the §4 dependency map; mark §4.2
  as done.
- *Expected:* the document matches the merged tree.

**D3. Shorten HANDOVER Step 3's deferred library list**
- *Why:* json-c, miniupnpc and curl's extra libraries no longer need iOS builds.
- *What:* remove them from the Step 3 status paragraph.
- *Expected:* Step 5's library work lists only what the code still uses.

**D4. Delete `scripts/holepunch/`**
- *Why:* the Go helpers fetch PSN tokens for remote play.
- *What:* `git rm -r scripts/holepunch` (5 tracked files). Untracked files there are left alone.
- *Expected:* no token tooling remains; `scripts/psn-account-id.*` (account ID) stays.

### 6.3 Standalone checks (each workstream, before it is merged)

| WS | Build | Tests | Extra |
|---|---|---|---|
| A | Full build with the GUI, against the **current** `lib/`: `scripts/build-macos.sh -b build-wsA` | 125 of 125 (lib unchanged) | `grep -rnE "holepunch\|rudp\|DUID_PREFIX\|psn_token\|refresh_token\|PsnHost\|CHIAKI_EVENT_(HOLEPUNCH\|REGIST\|NICKNAME_RECEIVED)" gui` finds nothing. The app starts from the terminal; Settings has no Remote tab; the account-ID PSN login works. |
| B | **lib and tests only**: `scripts/build-macos.sh -l -b build-wsB`. The GUI is expected **not** to build on B alone: it still includes the removed headers until A is merged. | **113 of 113** | `grep` for the §7 pattern in `lib test third-party/CMakeLists.txt` finds nothing. `otool -L build-wsB/test/chiaki-unit` shows no curl, json-c, libevent or miniupnpc. |
| C | Full build: `scripts/build-macos.sh -b build-wsC` | 125 of 125 | Configure output no longer mentions the removed options. |
| D | none | none | Links between docs resolve; numbers match §5. |

### 6.4 Merge order

Into `apple-fork`, as separate merges (or fast-forwards after rebasing):

1. **A** first: `gui/` stops using the removed symbols, so B can follow.
2. **C** next: independent of A and B.
3. **B** after A. **B must not be merged before A**, or the GUI stops building.
4. **D** last: it describes the merged result.

The file sets are disjoint, so no merge can conflict. If a workstream finishes early it
waits; it does not take on files outside its set.

### 6.5 Integration check (after all four merges)

On `apple-fork`, in a fresh build folder: full build with the GUI, 113 of 113 tests, the
§7 grep over the whole tree, then the owner's stream test (§7.3).

If the integration build fails, the failure is in the boundary: either A left a reference
listed in §6.1, or B removed something not listed there. Fix it on `apple-fork` directly as
one small commit, and add the item to §6.1 for the record.

### 6.6 Worktree setup

From the main checkout, once per workstream (example for A):

```sh
git worktree add ../chiaki-ng-wsA -b remove-remote/gui apple-fork
cd ../chiaki-ng-wsA
git submodule update --init --recursive   # each worktree needs its own submodule checkouts
scripts/build-macos.sh -b build-wsA       # creates its own .venv on first run
```

- Downloads in `~/.cache/CPM` are shared between worktrees, so opus is not fetched four times.
- Each worktree builds in its own folder. Do not share a build folder between worktrees.
- When an agent runs a workstream, the Agent tool's `isolation: "worktree"` gives the same
  separation; the agent works only on its branch and only inside its owned files.
- After the merges: `git worktree remove ../chiaki-ng-wsA` (and B, C, D), then delete the
  merged branches.

### 6.7 Workstream D content

D can be written in parallel because its numbers are fixed by this plan:

- `BASELINE.md`: an "After removing remote play" note: 49 test functions, 113 runs, the 12
  `aia` tests removed with the AIA code, and the libraries that left. The baseline table
  stays as the historical record.
- `ARCHITECTURE.md`: dependency map without curl, json-c, libevent, miniupnpc and AIA;
  §1 diagram without `remote/`; §4.2 "removed" instead of "dropped".
- HANDOVER Step 3's deferred list: remove json-c, miniupnpc and curl's extra libraries.
- Delete `scripts/holepunch/` (5 tracked files).

## 7. Acceptance

1. Tests: 113 of 113 on `apple-fork` after all merges (§6.5).
2. `grep -rniE "holepunch|rudp|psn_token|refresh_token|curl|json_object|event2|miniupnpc" lib gui cli test cmake CMakeLists.txt`
   finds nothing outside comments that say why something was removed.
3. The owner, on the terminal-run app: adds the PS5 (discovered, or as a manual host),
   registers with the PIN (PSN login for the account ID still works), and streams with the
   controller and audio working. This is the Step 4 check again.

## 8. Risks and checks during implementation

| Risk | Check |
|---|---|
| A LAN path hidden inside an `if(session->rudp)` else-branch gets deleted with the branch. | Remove branches one function at a time, keeping the non-RUDP side; build after each file. Commit 2's 113-run test and the owner's stream test catch mistakes. |
| `session.h` stops including `remote/*.h`, and code that relied on their transitive includes (sockets, `stdbool`) fails to build. | Add the direct includes where the build complains. |
| Existing settings files contain the removed keys. | No action: QSettings ignores keys nothing reads. The owner can clear them with a fresh profile. |
| The curl submodule removal leaves a stale checkout in `.git/modules/third-party/curl`. | Harmless. Remove it with `rm -rf .git/modules/third-party/curl` only if the owner wants the space back. |
