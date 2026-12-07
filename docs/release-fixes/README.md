# Plan 9: fixes before Tetsu 1.0.0

Three small fixes found while testing the 1.0.0 release files (2026-12-07).
The release waits for them. Plan number 9 (plan 8 holds DEC-801, the licence decision).

## 1. Rules of this plan

- One task = one agent = one task file. Read `AGENTS.md` first.
- One wave. The three tasks run in parallel. No two tasks share a file.
- No task edits `PLAN.md`, `AGENTS.md`, `docs/` outside its own report, the build files
  (`CMakeLists.txt`, `macos/CMakeLists.txt`, `cmake/`) or `scripts/`.
  `macos/CMakeLists.txt` globs `Sources/Core/*.swift` and the test folders, so a new
  `.swift` file there needs no build-file change.

## 2. What is new

| Part | Now | After |
|---|---|---|
| PS5 on its user screen | "Connecting to …" forever, retries in a loop | The stream stops with a clear message (TSK-901) |
| Settings > Keys | A changed key is lost after a restart (OPN-610) | The change stays (TSK-902) |
| New versions | The user never hears of them | A banner in the console list (TSK-903) |

## 3. The tasks

| ID | Task | Branch | Owns |
|---|---|---|---|
| TSK-901 | [Login state 0x2: stop and tell the user](TSK-901-login-not-ready.md) | `release-fixes/login-not-ready` | `lib/src/ctrl.c`, `lib/src/session.c`, `lib/include/chiaki/session.h`, `lib/include/chiaki/ctrl.h`, `test/` (new test file only, plus its line in `test/CMakeLists.txt` and `test/main.c`), `macos/Sources/Core/Contracts.swift`, `macos/Sources/Session/StreamSession.swift`, `macos/Tests/Session/SessionTests.swift` |
| TSK-902 | [Keys: a changed key stays after a restart](TSK-902-keymap-persist.md) | `release-fixes/keymap-persist` | `macos/Sources/Core/SettingsStore.swift`, `macos/Sources/Core/PreviousDomainCopy.swift`, `macos/Sources/Core/KeyNames.swift`, `macos/Sources/Platform/macOS/SettingsUI/KeysTab.swift`, `macos/Tests/Core/` (new file `KeyMappingPersistTests.swift` only) |
| TSK-903 | [Update check](TSK-903-update-check.md) | `release-fixes/update-check` | `macos/Sources/Core/UpdateCheck.swift` (new), `macos/Sources/Hosts/HostsRootView.swift`, `macos/Sources/SettingsUI/ConfigTab.swift`, `macos/Tests/Core/UpdateCheckTests.swift` (new) |

## 5. Interface contract

- **CON-901. Quit reason.** TSK-901 adds `CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY` at the **end**
  of `ChiakiQuitReason` (after the last value), so no existing value changes. Its
  `chiaki_quit_reason_string` text: "The PS5 did not start Remote Play. If it shows the user
  screen, select your user on the PS5, then connect again." It is an error
  (`chiaki_quit_reason_is_error` returns true), but the app does not retry it.
- **CON-902. Settings.** No settings key is renamed (AGENTS.md §5). TSK-903 adds one key,
  `settings.check_for_updates` (Bool, default true), and the key
  `settings.update_dismissed_version` (String). It reads and writes them only through
  `SettingsStore.rawValue(_:)` and `setRawValue(_:_:)`, which exist today. TSK-903 does not edit
  `SettingsStore.swift` (TSK-902 owns it).
- **CON-903. Update source.** `GET https://api.github.com/repos/jeff999955/tetsu/releases/latest`,
  header `User-Agent: Tetsu/<TETSU_VERSION>`, no other data. Compare `tag_name` (`v1.2.3`) with
  `TETSU_VERSION` as three numbers. Open `html_url` in the browser. Never download a file.
- **CON-904. Public names.** Each task may add `internal` names freely. New `public` names: only
  those listed in its task file.

## 6. Merge order and integration checks

1. Any order. The file sets are disjoint.
2. After each merge: `scripts/build-macos.sh -b build-int-901` (full build and tests).
3. Expected after all three: `chiaki-unit` count = 121 + the tests TSK-901 adds;
   `chiaki-macos-tests` count = 139 + the tests the three tasks add. Each task report states
   its own added count.

## 7. Owner decisions

| ID | Decision |
|---|---|
| DEC-901 | (owner, 2026-12-07) The update check is **on** by default, at most once a day, at launch. Settings > Config has a switch to turn it off. |
| DEC-902 | (owner, 2026-12-07) The banner shows "Tetsu <version> is available" with **Download** (opens the release page) and **Later** (hides this version). |

## 9. Checks that only the owner can do

- TSK-901: turn the PS5 fully off, turn it on, connect from Tetsu before you select a user.
  Expect the message within about 15 seconds, and no loop.
- TSK-902: change a key in Settings > Keys, quit Tetsu, start it again. The change stays.
- TSK-903: after the 1.0.0 release, nothing shows. With a test build that says 0.9.0, the banner shows.

## 10. IDs

| ID | Meaning |
|---|---|
| TSK-901 | Login state 0x2: stop with a message |
| TSK-902 | OPN-610: key map lost after a restart. Closed: not reproduced; 4 regression tests (owner retest passes, 2026-12-07) |
| TSK-903 | Update check |
| CON-901 – CON-904 | Contract items above |
| DEC-901, DEC-902 | Update check defaults |
| OPN-901 | A banner that was not dismissed stays hidden until the next daily check. Later. |
