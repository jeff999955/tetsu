# Task TSK-205: hosts, discovery and pairing

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
(the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `native-ui/hosts`, from `apple-fork` after TSK-201 is merged |
| Worktree | `../chiaki-ng-wsH` |
| Owns (edit only these) | `macos/Sources/Hosts/**`, `macos/Tests/Hosts/**` (includes TSK-201's stubs) |
| Must not edit | everything else; in particular `gui/`, `lib/`, `macos/Sources/Core/**`, `macos/Sources/Session/**` |
| Runs in parallel with | TSK-202, TSK-203, TSK-204, TSK-206 |

## 1. Why: the problem

The first screen of the app is the host list. The owner finds the PS5 on the home
network, or adds it by IP address (for example over a VPN). Then the owner pairs it with
the PIN and the PSN account ID, wakes it and starts a stream.

In the Qt app, this is `QmlBackend` (`gui/src/qmlbackend.cpp`), `DiscoveryManager`,
`PSNAccountID` and these screens: `MainView.qml`, `ManualHostDialog.qml`,
`RegistDialog.qml`, `PSNLoginDialog.qml`, `ConsolePinDialog.qml`, `AutoConnectView.qml`,
`RemindDialog.qml` and `ConfirmDialog.qml`.

## 2. What to do

One commit per step. Build after each step with `scripts/build-macos.sh -m -n -b build-wsH`.

**Step 1. Discovery** (`DiscoveryService.swift`). Port `DiscoveryManager`
(`gui/src/discoverymanager.cpp`).
1. Run `chiaki_discovery_service` with the callback pattern of contract CON-206.
2. Publish the discovered hosts as an `@Observable` list: name, address, state (ready, standby), PS4 or PS5, MAC address.
3. Turn discovery on and off (`discoveryEnabled`). Turn it off while `AppNavigating.isStreaming` is true.
4. Log a clear message when the local network permission is missing. Today this shows as "Host is down".

**Step 2. Host list** (`HostsRootView.swift`). Port `MainView.qml` and `QmlBackend::hosts` (`:554`).
1. Merge discovered hosts, manual hosts and registered hosts, as `hosts()` does.
2. Show each host as a card: name, address, state, registered or not. Hide names in `streamerMode`.
3. Actions: connect (`:1044`), wake (`:871`), delete (`:862`), hide (`:915`), set console PIN (`:895`).
4. Add the hidden hosts list with unhide (`:931-945`).
5. Port the controller and keyboard navigation of `MainView.qml` (arrow keys, Return to connect, Y to wake, N to delete).
6. Call `AppNavigating.startStream` to connect. Build `StreamConnectInfo` from the host and its registration.

**Step 3. Manual hosts** (`ManualHostView.swift`). Port `addManualHost` (`:904`) and
`ManualHostDialog.qml`. Accept an IPv4 address, an IPv6 address or a host name.

**Step 4. Wake** (`Wake.swift`). Port `wakeUpHost` (`:871`) with `chiaki_discovery_wakeup`.
Keep the wait and resend timers. Start the stream when the host is ready, if the user asked for it.

**Step 5. Pairing** (`RegistView.swift`, `Regist.swift`). Port `registerHost` (`:958`) and
`RegistDialog.qml`.
1. Fields: host, PS4 or PS5, PIN, PSN account ID (Base64), or the PSN online ID for old PS4 firmware.
2. Check that the account ID decodes to exactly 8 bytes (`CHIAKI_PSN_ACCOUNT_ID_SIZE`).
3. Run `chiaki_regist` with the callback pattern. On success, save the `RegisteredHost` in `SettingsStore`.
4. Show the errors as the Qt app does.

**Step 6. PSN login** (`PSNLogin.swift`, `PSNLoginView.swift`). Port `PSNAccountID`
(`gui/src/psnaccountid.cpp`) and `PSNLoginDialog.qml`. Use open decision 3.
1. Make the login URL with the same client ID, scope and a new device ID, as `QmlBackend::psnLoginUrl` does (`:1154`).
2. Show it in a `WKWebView` in a sheet. In `decidePolicyFor`, catch the navigation to `https://remoteplay.dl.playstation.net/remoteplay/redirect`. Cancel it. Read the `code` query value.
3. Keep the paste field: the user can open the URL in a browser and paste the redirect URL.
4. Exchange the code for a token, and the token for `user_id`, with `URLSession` (`psnaccountid.cpp:28-54`).
5. Write `user_id` as 8 bytes, little-endian, then Base64. Fill the account ID field. Save it in `SettingsStore`.
6. Store no token. Clear the web view's data store when the sheet closes.

**Step 7. Auto-connect** (`AutoConnect.swift`). Port `autoConnect` (`:624`) and
`AutoConnectView.qml`. Connect to the host with the MAC address `autoConnectMac` when it
appears. Let the user stop it (`stopAutoConnect`, `:1189`).

**Step 8. Dialogs.** Port `ConfirmDialog.qml` (delete, quit) and `RemindDialog.qml`, without
its remote-play parts.

**Step 9. Tests** (`macos/Tests/Hosts/`). Fill `HostsTests.all`.
1. Host merging: a discovered and registered host shows once, with both states.
2. The account ID: `user_id` `1234567890123456789` gives `FYHpffQQIhE=`.
3. The redirect check: a good URL gives the code, a wrong prefix and a missing code fail.
4. The login URL has the client ID, the redirect URI and a 48-character device ID with the prefix `0000000700410080`.
5. The manual host address check.

## 3. Expected result

Run each check yourself. Report the actual output lines.

1. `scripts/build-macos.sh -b build-wsH` succeeds. It prints `113 of 113 (100%) tests successful` and the macOS test line with TSK-201's count. State the count as TSK-201's count plus your new tests.
2. Start the app on the home network. The PS5 shows in the list within 10 s. If the local network prompt shows, say so. If the PS5 is not on, say so.
3. Run the app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-h` (contract CON-203). Add a manual host. Stop and start the app. The manual host is still there. Then run `defaults delete com.chiaki.ChiakiMac.test-h`.
4. `git diff --stat apple-fork -- . ':!macos/Sources/Hosts' ':!macos/Tests/Hosts'` is empty.

Not your checks: pairing with the PIN and the PSN login with a real account. They need the
owner and the PS5. The integration step does them.
