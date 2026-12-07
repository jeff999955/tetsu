# TSK-901: Login state 0x2: stop and tell the user

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `release-fixes/login-not-ready`, from `release-fixes/integration` |
| Worktree | `../chiaki-ng-TSK-901` |
| Build folder | `build-TSK-901` |
| Owns (edit only these) | `lib/src/ctrl.c`, `lib/src/session.c`, `lib/include/chiaki/session.h`, `lib/include/chiaki/ctrl.h`, one new file `test/ctrl_login.c` plus its lines in `test/CMakeLists.txt` and `test/main.c`, `macos/Sources/Core/Contracts.swift`, `macos/Sources/Session/StreamSession.swift`, `macos/Tests/Session/SessionTests.swift` |
| Must not edit | Everything else. Build files other than `test/CMakeLists.txt`. |
| Runs in parallel with | TSK-902, TSK-903 |

## 1. Why: the problem

When the PS5 has just been turned on, it shows its user screen ("Who is using this
controller?"). No user is signed in. Tetsu then shows "Connecting to <ip>" forever.

The owner's log (2026-12-07 16:14, PS5 on the user screen):

```
Session request successful
Ctrl connected
Ctrl received Login message with state: 0x2
Ctrl did not receive session id                      (10 s later)
Ctrl set fallback session Id ...
Takion recv failed: Connection refused                (the PS5 does not listen on UDP 9296)
Senkusha failed, but we still try to connect with fallback values
Takion failed to receive init ack
Takion failed to send raw: Bad file descriptor        (repeated)
Ctrl received Login message with state: 0x2           (the app retried; the loop repeats)
```

A good session receives "Ctrl received valid Session Id" about 2 s after "Ctrl connected", and
no Login message with state 0x2. `lib/src/ctrl.c` knows only state 0x0 (success) and 0x1 (PIN
incorrect). Upstream chiaki-ng (commit `43728af`) has the same two values. The meaning of 0x2 is
not documented. It was seen only with the PS5 on its user screen.

## 2. What to do

**Step 1. Record the login state in Ctrl.** In `lib/src/ctrl.c`, add `CTRL_LOGIN_STATE_NOT_READY
= 0x2` (comment: seen with the PS5 on its user screen, 2026-12-07). When it arrives, log
"Ctrl received Login message: console not ready (no user signed in?)" and store that the state
arrived, under the session's `state_mutex` as the PIN code does. If a field is needed in
`ChiakiCtrl` or `ChiakiSession`, add it in `ctrl.h` / `session.h` (internal use).

**Step 2. Quit instead of the fallback.** In `lib/src/session.c`, where "Ctrl did not receive
session id" is logged: if the not-ready state arrived, do not set the fallback session ID. Set
`quit_reason = CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY` and quit as the `ctrl_failed` path does.
If the state did not arrive, keep the current fallback path unchanged.
Add the enum value at the end of `ChiakiQuitReason` and its text in `chiaki_quit_reason_string`
(CON-901, exact text in README §5).

**Step 3. A unit test in `test/`.** Prove the parsing: feed the Login message handler a payload
with state 0x2 and check that the not-ready flag is set; with 0x0 it is not set. If the handler
is `static`, test through the smallest seam that needs no other file (for example a small
`CHIAKI_EXPORT` helper in `ctrl.h`, `chiaki_ctrl_login_state_is_not_ready(uint8_t)`; this is the
only new public C name allowed). Check also that `chiaki_quit_reason_string` returns the CON-901
text and that `chiaki_quit_reason_is_error` is true for the new value.

**Step 4. The app does not retry it.** In `StreamSession.swift`, `Session.RetryPolicy.shouldRetry`
returns false for `CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY`. The app shows the reason text as it
shows other quit reasons (find how; change `Contracts.swift` only if the description comes from
there). Add a test in `SessionTests.swift`: `shouldRetry` is false for the new reason, still true
for `CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN` within 20 s.

## Likely causes (check them, do not trust them)

- A Swift `switch` over `ChiakiQuitReason` without `default` fails to compile after the new value.
  Search `macos/` for such switches. If one is outside your Owns row, stop and report.

## 3. Expected result

1. `scripts/build-macos.sh -b build-TSK-901` builds with no new warning in the files you edited.
2. `chiaki-unit` prints `N of N (100%) tests successful`, N = 121 + your new tests. State N.
3. `chiaki-macos-tests` prints `M of M macOS tests passed`, M = 139 + your new tests. State M.
4. `git diff --name-only release-fixes/integration...HEAD` lists only files of your Owns row.
5. `grep -n CTRL_LOGIN_NOT_READY lib/include/chiaki/session.h` shows it as the last enum value.

## Not your check

The owner tests with the real PS5 on its user screen (README §9). Never connect to a PS5.
