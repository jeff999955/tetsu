# FRZ-002: Sound: catch up without a skip

| | |
|---|---|
| Plan | [FRZ](README.md) |
| Branch | `stream-freeze/audio-catch-up`, from `apple-fork` |
| Worktree | `/Users/nl/Documents/chiaki-ng-FRZ-002` |
| Build folder | `build-FRZ-002` |
| Owns | `macos/Sources/Session/AVAudio/AVAudioOutput.swift`, `macos/Sources/Session/AVAudio/AVAudioRing.swift`, `macos/Tests/Session/AVAudio/AVAudioTests.swift` |
| Depends on | Decisions FRZ-006 and FRZ-007 (the owner fills them in before the task starts) |

## Why

`Session.AVAudioOutput.Stream.render` calls `ring.trim(above: latencyLimit, keep: latencyKeep)`.
`latencyLimit` is 3 × the buffer (150 ms at the default 50 ms) and `latencyKeep` is 1 × the buffer.
When sound arrives in a burst after a network gap, the backlog passes the limit. The render
block drops all but one buffer at once. The user hears a skip.

Logs of 2026-12-07: 17 "Audio queue exceeded latency threshold" lines in one second at
21:39:09, with the AirPods in call mode (Discord used their microphone).

There is no other way to catch up now. A larger setting gives fewer skips, but then the sound
stays behind the picture until the next clear.

## What to do

### Step 1. Catch up slowly (decision FRZ-006)

- The recommended method (option a): when the backlog is above the target, play slightly
  faster (about 5%, pitch kept) until it is back at the target. Then play at normal speed again.
- The target is the Audio Buffer Size setting (FRZ-007 a). Also count the output latency of the
  device: AirPods in call mode have a large one.
- Keep a hard clear only above a high limit (for example when the ring is almost full, 8 × the
  buffer). Log it as now.
- Work on the render thread: no lock, no allocation, as the code does now.

### Step 2. Keep the microphone echo reference correct (risk FRZ-010)

- `push(_:frames:volume:echo:)` gives the microphone the sound that plays, for echo cancellation.
- If the sound plays faster, the echo reference must match the sound that really plays. Check
  the code, then test it.

### Step 3. Log

- One `Audio catch-up: …` line at most every 10 s while it works: the time played faster, the
  hard clears (FRZ-004). Keep the existing overflow line.

### Step 4. Unit tests

- A burst of 300 ms after a 300 ms gap: no clear. The backlog goes back to the target in a few seconds.
- A steady stream: the speed stays 1.0.
- A backlog above the hard limit: one clear, as now.
- The echo reference length matches the frames rendered.

## Expected result

- `scripts/build-macos.sh -b build-FRZ-002` prints `123 of 123 (100%) tests successful` and
  `N of N macOS tests passed`, with N = 153 + your new tests.
- The settings key `settings.audio_buffer_size` is unchanged:
  `git diff apple-fork -- macos/Sources/Core` prints nothing.
- The report states the method, the speed, the target and the hard limit you chose.
- Not possible for the agent: a listening test. The owner does it (README §9).
