# TSK-902: Keys: a changed key stays after a restart

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `release-fixes/keymap-persist`, from `release-fixes/integration` |
| Worktree | `../chiaki-ng-TSK-902` |
| Build folder | `build-TSK-902` |
| Test settings domain | `com.chiaki.ChiakiMac.test-tsk-902` |
| Owns (edit only these) | `macos/Sources/Core/SettingsStore.swift`, `macos/Sources/Core/PreviousDomainCopy.swift`, `macos/Sources/Core/KeyNames.swift`, `macos/Sources/Platform/macOS/SettingsUI/KeysTab.swift`, new file `macos/Tests/Core/KeyMappingPersistTests.swift` |
| Must not edit | Everything else. No settings key is renamed (AGENTS.md §5). |
| Runs in parallel with | TSK-901, TSK-903 |

## 1. Why: the problem

OPN-610 (owner, 2026-12-05, `docs/ipados/CHECKLIST.md` 5.5): on the Mac, a key changed in
Settings > Keys is lost after the app restarts. It was deferred (DEC-610). New users will hit it
in 1.0.0.

## Likely causes (check them, do not trust them)

1. `SettingsStore.keyMapping` (`Core/SettingsStore.swift:297`) **reads** from
   `defaults.persistentDomain(forName: suiteName)` but **writes** with `defaults.set` and
   `defaults.removeObject`. When `defaults` is `UserDefaults.standard` (the app's own domain,
   `init` line 35), `persistentDomain` may not show values set in this run, or may differ from
   the scoped (profile) keys. The setter then removes keys it just wrote, or the getter misses them.
2. `scopedKey("keymap.")` adds a profile prefix. The getter and the setter may compute different
   prefixes, or the setter's remove loop may delete keys of the new map.
3. `PreviousDomainCopy.swift` copies `keymap.` from the old domain `com.chiaki.ChiakiMac`. If the
   copy runs again at each start (its "copy once" flag fails), it overwrites the user's change.
4. `KeysTab` may write a value the getter does not accept (`SettingsValue.string`).

## 2. What to do

**Step 1. Prove the cause with a test that fails on the current code.** In the new
`KeyMappingPersistTests.swift`, use a test suite domain (never the owner's). Write a key through
the same path as `KeysTab` (setter of `keyMapping`), make a **new** `SettingsStore` on the same
domain (as a restart does), and read it back. Also cover the profile case and the
`PreviousDomainCopy` run at start. Commit the failing test alone, and state in the commit message
which cause it proves and the failing output.

**Step 2. Fix the cause** in the files of your Owns row. The test of Step 1 passes. Keep the key
names (`keymap.<button>`, profile-scoped as today).

**Step 3. Check the other prefix readers.** `SettingsStore` reads `persistentDomain` in other places
too (lines 121, 215, 247, 256). If the same cause breaks them, fix them the same way and add one
test each. If not, write one sentence per place in your report.

## 3. Expected result

1. The Step 1 test fails on the commit before the fix (state the output) and passes after.
2. `scripts/build-macos.sh -b build-TSK-902`: `chiaki-unit` 121 of 121; `chiaki-macos-tests`
   `M of M macOS tests passed`, M = 139 + your new tests. State M.
3. `git diff --name-only release-fixes/integration...HEAD` lists only files of your Owns row.
4. `defaults read com.chiaki.ChiakiMac.test-tsk-902` after the tests: delete the domain, and
   report the `rm` command if the permission check refuses it.

## Not your check

The owner changes a key in the real app and restarts it (README §9). Never open the owner's
domains `com.yangchetseng.tetsu` or `com.chiaki.ChiakiMac`.
