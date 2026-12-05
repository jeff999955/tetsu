# Task TSK-101: remove remote play from the GUI

One agent does this whole task. Read `AGENTS.md` (repo root) and
[README.md](README.md) (the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `remove-remote/gui`, from `apple-fork` |
| Worktree | `../chiaki-ng-wsA` |
| Owns (edit only these) | `gui/**` |
| Must not edit | `lib/`, `test/`, `cmake/`, any `CMakeLists.txt` outside `gui/`, `docs/`, `PLAN.md`, `scripts/` |
| Runs in parallel with | TSK-102 (lib), TSK-103 (build), TSK-104 (docs) |

## 1. Why: the problem

Remote play over the internet (PSN hole punching) does not work for the owner, and the
owner decided to drop it (PLAN §4 "Network scope"). In the GUI it is:
- a token flow with Sony;
- a list of consoles reachable only through PSN;
- a session path that hole-punches through NAT;
- a Remote settings tab;
- reminders that ask the user to connect to PSN.

The GUI also includes `lib/`'s remote headers and uses its remote API. Task TSK-102 deletes that
API, so **the GUI must stop using it first**, or the app stops building when TSK-102 merges.

One piece must survive: the **PSN login that fetches the account ID**. PS5 pairing needs it.
Its login URL currently uses a device-ID generator that lives in `lib/`'s `holepunch.c`,
which TSK-102 deletes.

## 2. What to do

One commit per step, in this order. Build after each step (`scripts/build-macos.sh -n -b build-wsA`).

**Step 1. Copy the device-ID (DUID) generator into `gui/`.**
`QmlBackend::psnLoginUrl()` (`gui/src/qmlbackend.cpp:1557-1563`) calls
`chiaki_holepunch_generate_client_device_uid`. Write a replacement in `gui/` with the same
output:
1. Take 16 bytes from `chiaki_random_bytes_crypt` (from `<chiaki/random.h>`).
2. Write the prefix `"0000000700410080"` followed by the 16 bytes as 32 lowercase hex
   characters. That is 48 characters, 49 bytes with the terminator.

Define the prefix and size as constants in `gui/`. Then stop including
`chiaki/remote/holepunch.h` for this.

**Step 2. Make `PSNAccountID` store only the account ID.**
In `gui/src/psnaccountid.cpp:30-32`, remove the calls to `SetPsnAuthToken`,
`SetPsnRefreshToken` and `SetPsnAuthTokenExpiry`. Keep `SetPsnAccountId` (`:45`).

**Step 3. Remove the PSN connection from `StreamSession`** (`gui/src/streamsession.cpp`,
`gui/include/streamsession.h`). Remove:
- the include `<chiaki/remote/holepunch.h>`;
- the members and connect-info fields `duid`, `psn_token`, `psn_account_id`, `auto_regist`,
  `holepunch_session`, and their constructor parameters (`streamsession.h:79`, `:94-96`,
  `:112-113`, `:225`; `streamsession.cpp:73-74`, `:91`, `:126-129`, `:172`);
- the lines that set `chiaki_connect_info.auto_regist`, `.holepunch_session` and
  `.psn_account_id` (`:268`, `:283`, `:327-339`);
- `InitiatePsnConnection` and `ConnectPsnConnection` (`:2134-2212`, declarations at
  `streamsession.h:262`, `:304`);
- the `!holepunch_session` term in the quit-retry condition (`:1975`);
- the `DataHolepunchProgress` signal (`streamsession.h:334`) and its emit (`:1991`);
- the event cases for `CHIAKI_EVENT_HOLEPUNCH`, `CHIAKI_EVENT_REGIST` and
  `CHIAKI_EVENT_NICKNAME_RECEIVED`.

Update every caller of the constructor.

**Step 4. Remove PSN hosts and the PSN connection worker from `QmlBackend`**
(`gui/src/qmlbackend.cpp`, `gui/include/qmlbackend.h`, `gui/include/host.h`). Remove:
- the include `chiaki/remote/holepunch.h` (`qmlbackend.cpp:8`);
- `PsnConnectionWorker` (`qmlbackend.h:47-52`, `qmlbackend.cpp:298-302`) and the
  `psnConnect` signal (`qmlbackend.h:216`, emit at `qmlbackend.cpp:1126`);
- `psn_hosts`, `psn_nickname_hosts`, `updatePsnHosts`, `updatePsnHostsThread`,
  `updating_psn_hosts`, `psn_hosts_watcher`, `psn_hosts_future` (`qmlbackend.h:270-303`,
  `:328-329`), and their uses (`qmlbackend.cpp:303`, `:357`, `:636`, `:827-847`, `:1363`,
  `:1583`, `:1660-1664`);
- the `duid` member on servers and session info (`qmlbackend.h:254-255`), and the PSN branch
  at each use (`qmlbackend.cpp:562-582`, `:784-811`, `:1103`, `:1319`, `:1408`,
  `:1459-1487`, `:1623-1652`). Keep the non-PSN side of each branch;
- the `duid` parameter of `registDialogRequested` (`qmlbackend.h:242`) and its QML handler
  argument;
- the `DataHolepunchProgress` connection (`qmlbackend.cpp:1079`);
- the lines `info.holepunch_info = nullptr;` and `info.rudp = nullptr;` (`qmlbackend.cpp:1261-1262`);
- the `PsnHost` class (`host.h:113`), if nothing else uses it after this.

**Step 5. Remove the PSN token refresh.**
- Remove `refreshPsnToken` (`qmlbackend.h:196`).
- Remove the four `PSNToken` blocks (`qmlbackend.cpp:382-435`, `:661-695`, `:1334-1345`,
  `:1502-1513`). Keep whatever non-PSN path each one guards.
- Remove `psnCredsExpired`.
- Delete `gui/src/psntoken.cpp` and `gui/include/psntoken.h`, and remove them from
  `gui/CMakeLists.txt`.

**Step 6. Remove the remote-only settings** (`gui/src/settings.cpp`, `gui/include/settings.h`,
`gui/src/qmlsettings.cpp`, `gui/include/qmlsettings.h`). Remove the getters, setters,
`Q_PROPERTY`s and change signals for:
- the PSN auth token, refresh token and token expiry (`settings.cpp:936-961`,
  `qmlsettings.h:75-77`);
- port guessing enabled, count and socket count (`settings.cpp:869-898`);
- `remotePlayAsk`.

Keep `psnAccountId` (`settings.cpp:1088-1093`, `qmlsettings.h:78`).

**Step 7. Remove the remote screens and prompts from QML** (`gui/src/qml/`).
- Delete `PSNTokenDialog.qml` and `PsnView.qml`, and remove both from `qml.qrc`.
- `SettingsDialog.qml`:
  - remove the Remote tab button (`:374-403`) and its page (from the
    `// Remote (PSN and Hole Punching)` item at `:2795` to the end of that item);
  - fix the tab-index logic and the focus-chain function that names `openPsnLogin` and
    `resetPsnTokens` (`:122-125`).
- `Main.qml`: remove `showPsnView`, `showPSNTokenDialog`, the `onShowPsnView` handler and the
  credentials-expired handler (`:146`, `:237`, `:530-539`), and the `PsnView` component
  (`:582`).
- `MainView.qml`: remove the PSN reminder (`:18-23`), the token refresh on load (`:57`), the
  Refresh PSN Hosts button and its counterpart (`:126-140`), and the PSN remote-host label
  (`:274`).
- `RemindDialog.qml` (`:29-42`) and `SteamShortcutDialog.qml` (`:20-25`): remove the chained
  PSN reminder.
- `PSNLoginDialog.qml`: remove the `remotePlayAsk` branch in `close()` (`:45`). The rest of
  this dialog, the account-ID login, stays.

QML is checked at run time, not compile time. A leftover reference builds fine and then
fails with `ReferenceError` or "Cannot read property" when its screen opens. Search every
`.qml` file for the removed names before finishing.

Line numbers are from `apple-fork` at the time of writing; use the names to find the code
if they have drifted.

## 3. Expected result

All of these hold on branch `remove-remote/gui`:

1. `scripts/build-macos.sh -b build-wsA` builds the full app against the **unchanged**
   `lib/`, and the tests report **125 of 125** passing.
2. This finds nothing in `gui/`:
   ```sh
   grep -rnE "holepunch|Holepunch|rudp|DUID_PREFIX|CHIAKI_DUID_STR_SIZE|psn_token|refresh_token|psnAuthToken|psnRefreshToken|PsnHost|PSNToken|PsnView|remotePlayAsk|portGuess|CHIAKI_EVENT_(HOLEPUNCH|REGIST|NICKNAME_RECEIVED)|auto_regist|DataHolepunch" gui
   ```
3. Run `build-wsA/gui/chiaki.app/Contents/MacOS/chiaki` and open the main screen, every
   settings tab, the add-console dialog and its PSN Login. The terminal shows **no QML
   warnings or errors**, and there is no Remote tab.
4. The PSN Login in the add-console dialog still opens the browser with a URL containing
   `duid=0000000700410080` followed by 32 hex characters. After the redirect URL is pasted,
   the account ID field fills in. (The agent can check the URL in the log; the full login
   needs the owner.)
5. Seven commits, TSK-101 steps 1 to 7, on `remove-remote/gui`, and nothing outside `gui/` changed:
   `git diff --stat apple-fork -- . ':!gui'` is empty.

## 4. Report back

Report:
- the commit list;
- the test line (`125 of 125`);
- the grep result;
- any QML warning seen;
- any place where the interface contract in [README.md](README.md) did not fit. For
  example, a removed symbol `gui/` still needs: stop and report it instead of working
  around it.
