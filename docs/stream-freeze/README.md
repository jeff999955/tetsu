# Plan FRZ: fewer freezes and sound skips on unstable Wi-Fi

Topic code **FRZ** (freeze). Plan 10 in order; the first plan with topic IDs (`docs/PROCESS.md` §2a).
Status: **planned, not started**. The owner decides the open decisions (§7) before Phase 3.

## 1. Why

The owner tested the 1.0.0 build on Wi-Fi (2026-12-07). The stream froze or the sound skipped
a few times each hour. The logs show three causes of short network gaps:

- **AWDL** (AirDrop): a nearby Apple device asked for AWDL, and the Wi-Fi chip left the channel.
  Three big freezes started in the same second as `AWDL enable`.
- **Bluetooth call mode**: Discord used the AirPods microphone. The AirPods went to HFP, and
  Bluetooth took a fixed share of the radio time.
- **Changing networks** (not in scope): the Mac joined another network.

In these gaps most packets were **late, not lost**. Tetsu treats them as lost too quickly:

| Part | What Tetsu does now | Result |
|---|---|---|
| Video | Waits 16 ms for a missing packet (`TAKION_AV_REORDER_TIMEOUT_US`), then skips it. The late packet arrives later and is thrown away (`late` counter, "key stream not in the buffer"). | FEC fails. The picture freezes until a new IDR frame arrives. |
| Sound | Clears the queue when it is more than 3 buffers (150 ms at 50 ms) behind, and keeps 1 buffer. | An audible skip. 17 clears in one second at 21:39:09 (AirPods in call mode). |

Tetsu cannot stop AWDL, Discord or Bluetooth. Users will not change their settings (owner,
2026-12-07: "that is impossible to ask the user"). So the app must survive short gaps.

## 2. Goal

| Gap | Now | After this plan |
|---|---|---|
| 20–100 ms, packets late | Freeze of 0.1–1 s (wait for IDR) and a sound skip | A short hitch. No freeze, no skip. |
| Real packet loss | FEC or IDR, as now | Unchanged |
| Good network | Low latency | Unchanged: no extra delay when nothing is late |

## 3. Rules of this plan

- One task = one agent = one task file. Read `AGENTS.md` first.
- One wave. The two tasks run in parallel. No two tasks share a file.
- No task edits `PLAN.md`, `AGENTS.md`, `docs/` outside its own report, the build files or `scripts/`.
- Tests: no PS5, no stream, no iOS Simulator. Unit tests with simulated packet and sample timing.

## 4. The tasks

| ID | Task | Branch | Owns |
|---|---|---|---|
| FRZ-001 | [Video: wait for late packets](FRZ-001-video-late-packets.md) | `stream-freeze/video-late` | `lib/src/takion.c`, `lib/include/chiaki/takion.h`, `test/takion.c`, `test/reorderqueue.c` |
| FRZ-002 | [Sound: catch up without a skip](FRZ-002-audio-catch-up.md) | `stream-freeze/audio-catch-up` | `macos/Sources/Session/AVAudio/AVAudioOutput.swift`, `macos/Sources/Session/AVAudio/AVAudioRing.swift`, `macos/Tests/Session/AVAudio/AVAudioTests.swift` |

## 5. Interface contract

- **FRZ-003. No public change.** No new `CHIAKI_EXPORT` function, no settings key, no change
  to `ChiakiQuitReason`. Internal names are free. The Audio Buffer Size setting keeps its
  key (`settings.audio_buffer_size`) and its unit (bytes, 192 per ms).
- **FRZ-004. Logs.** Each task logs one summary line per stream at most every 10 s (no line per
  packet). FRZ-001 keeps the existing `Takion AV drops: overflow …, timeout-skip …, late …`
  line. FRZ-002 adds `Audio catch-up: …` with the time played faster and the clears.

## 6. Merge order and integration checks

1. Any order. The file sets are disjoint.
2. After each merge: `scripts/build-macos.sh -b build-int-frz`.
3. Expected: `chiaki-unit` = 123 + the tests FRZ-001 adds; `chiaki-macos-tests` = 153 + the
   tests FRZ-002 adds. Each report states its count.

## 7. Open decisions (the owner decides before Phase 3)

| ID | Question | Options | Recommendation |
|---|---|---|---|
| FRZ-005 | How long may video wait for a late packet? | (a) fixed 50 ms; (b) fixed 80 ms; (c) adaptive: from the measured packet delay of the last seconds, from 16 ms to 100 ms | (c). It stays at 16 ms on a good network and grows only while the network is late. |
| FRZ-006 | How does the sound catch up? | (a) play faster (about 5%, pitch kept) until the backlog is normal; (b) drop very short pieces (5 ms) with a cross-fade; (c) as now, but clear at a higher limit | (a). It cannot be heard. Clear only above a hard limit (ring almost full). |
| FRZ-007 | Does the Audio Buffer Size setting stay? | (a) keep it as the target delay; (b) remove it, the app picks the target | (a) for 1.x. The catch-up makes the default good for most users. |
| FRZ-008 | Before or after 1.0.0? | (a) before; (b) 1.0.1 | Owner: not decided now (2026-12-08). |

## 8. Risks

| ID | Risk | Mitigation |
|---|---|---|
| FRZ-009 | A longer video wait adds delay when a packet is really lost. | Wait longer only when recent packets came late (FRZ-005 c). Cap at 100 ms. |
| FRZ-010 | Faster sound moves the echo reference of the microphone (echo cancellation). | FRZ-002 keeps the echo reference in step with the sound that plays, and tests it. |
| FRZ-011 | AWDL gaps longer than the cap still freeze. | Accepted. The README tip (`sudo ifconfig awdl0 down`) stays. |

## 9. Checks that only the owner can do

1. Stream on Wi-Fi with AirDrop on, for 30 minutes. Count freezes. Read the log:
   ```sh
   /usr/bin/log show --last 1h --predicate 'eventMessage CONTAINS "Sending AWDL" OR (subsystem == "com.yangchetseng.tetsu" AND (eventMessage CONTAINS "FEC failed" OR eventMessage CONTAINS "Audio catch-up" OR eventMessage CONTAINS "Takion AV drops"))' --style compact
   ```
   Expect: after `AWDL enable`, few or no `FEC failed` lines, and a non-zero wait in the drops line.
2. Stream with Discord in a voice call on the AirPods microphone. Expect no sound skips.
3. Stream on a cable. Expect the same feel and delay as before.

## 10. IDs

| ID | Kind | Meaning |
|---|---|---|
| FRZ-001 | Task | Video: wait for late packets |
| FRZ-002 | Task | Sound: catch up without a skip |
| FRZ-003 | Contract | No public change |
| FRZ-004 | Contract | Log lines |
| FRZ-005 | Decision (open) | Video wait length |
| FRZ-006 | Decision (open) | Sound catch-up method |
| FRZ-007 | Decision (open) | Audio Buffer Size setting |
| FRZ-008 | Decision (open) | Before or after 1.0.0 |
| FRZ-009 – FRZ-011 | Risk | §8 |
