# TSK-903: Update check

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `release-fixes/update-check`, from `release-fixes/integration` |
| Worktree | `../chiaki-ng-TSK-903` |
| Build folder | `build-TSK-903` |
| Test settings domain | `com.chiaki.ChiakiMac.test-tsk-903` |
| Owns (edit only these) | new file `macos/Sources/Core/UpdateCheck.swift`, `macos/Sources/Hosts/HostsRootView.swift`, `macos/Sources/SettingsUI/ConfigTab.swift`, new file `macos/Tests/Core/UpdateCheckTests.swift` |
| Must not edit | Everything else. Not `SettingsStore.swift` (TSK-902 owns it). |
| Runs in parallel with | TSK-901, TSK-902 |

## 1. Why: the problem

Tetsu has no way to tell users that a new version exists. People who install 1.0.0 would stay
on it. A full updater (Sparkle) is too much for 1.0.0. A banner with a link is enough.

## 2. What to do

Follow CON-902 and CON-903 of the README exactly, and DEC-901 and DEC-902.

**Step 1. `UpdateCheck.swift` (Core, no UI).**
- A pure function that compares versions: `v1.2.3` or `1.2.3` against `TETSU_VERSION`, as three
  integers. A tag that does not parse is "not newer". Pre-release suffixes (`-beta.1`) count as
  not newer.
- A pure function that decodes the GitHub JSON (`tag_name`, `html_url`, `draft`, `prerelease`) and
  returns an optional `(version, url)`. Ignore drafts and pre-releases. `html_url` must start with
  `https://github.com/jeff999955/tetsu/`; otherwise ignore it.
- A small `@Observable` (or `ObservableObject`, as the app uses) model: `available: (version, url)?`.
  `checkIfDue(store:)` runs at most once a day: it reads `settings.check_for_updates` (default
  true) and a last-check time, both through `store.rawValue` / `setRawValue` (CON-902; put the
  last-check time under `settings.update_last_check`, a Double of seconds since 1970). It uses
  `URLSession` with a 10 s timeout and the CON-903 header. Any error: log one line
  (`AppLog.app`), show nothing.
- A version the user dismissed (`settings.update_dismissed_version`) is not shown again.
- The network call must be injectable, so tests use no network.

**Step 2. The banner in `HostsRootView.swift`.** At the top of the console list, when
`available` is set: "Tetsu <version> is available", a **Download** button (opens `html_url` with
`openURL`) and **Later** (stores the version as dismissed, hides the banner). Start the check when
the view appears. Keep the view working on the iPad if this file is shared (check
`macos/CMakeLists.txt`: which targets compile `Sources/Hosts/`).

**Step 3. The switch in `ConfigTab.swift`.** "Check for updates at launch", bound to
`settings.check_for_updates`. Put it near the About section.

**Step 4. Tests in `UpdateCheckTests.swift`.** Version compare (newer, equal, older, `v` prefix,
garbage, pre-release); JSON decode (normal, draft, prerelease, wrong `html_url`); once a day (a
second call within 24 h does not call the network); switch off (no network call); dismissed
version not shown. No real network in any test.

## 3. Expected result

1. `scripts/build-macos.sh -b build-TSK-903`: `chiaki-unit` 121 of 121; `chiaki-macos-tests`
   `M of M macOS tests passed`, M = 139 + your new tests. State M.
2. If `Sources/Hosts/` is also in the iPad target: `scripts/build-ipados.sh -b build-TSK-903-ios`
   builds (no Simulator run).
3. `git diff --name-only release-fixes/integration...HEAD` lists only files of your Owns row.
4. `grep -rn 'api.github.com' macos/Sources` shows only `UpdateCheck.swift`.

## Not your check

The real network call and the banner on screen: the owner checks them after the release
(README §9). Do not start the app against the owner's settings.
