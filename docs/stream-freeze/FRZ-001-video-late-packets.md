# FRZ-001: Video: wait for late packets

| | |
|---|---|
| Plan | [FRZ](README.md) |
| Branch | `stream-freeze/video-late`, from `apple-fork` |
| Worktree | `/Users/nl/Documents/chiaki-ng-FRZ-001` |
| Build folder | `build-FRZ-001` |
| Owns | `lib/src/takion.c`, `lib/include/chiaki/takion.h`, `test/takion.c`, `test/reorderqueue.c` |
| Depends on | Decision FRZ-005 (the owner fills it in before the task starts) |

## Why

`takion_av_queue_flush_with_timeout` in `lib/src/takion.c` waits `TAKION_AV_REORDER_TIMEOUT_US`
(16 ms) for a missing head packet. Then it skips to the next packet it has.

On Wi-Fi, a Mac often has gaps of 20–100 ms: AWDL, and Bluetooth in call mode. During a gap the
packets are delayed, not lost. They arrive after the skip. Then:

1. The `late` counter of `Takion AV drops` grows, and the packet is thrown away.
2. GKCrypt logs "Requested key stream … not in the buffer". It still decrypts, more slowly.
3. The frame misses units. FEC fails. The app waits for an IDR frame and the picture freezes.

Logs of 2026-12-07: 16 `FEC failed` in 30 minutes, in bursts at the same second as `AWDL enable`.

## What to do

### Step 1. Measure the lateness

- Record how late each packet is when it fills a gap: the time from the start of the wait to its arrival.
- Keep a short history (for example the last 5 s) as a cheap percentile or a peak with a decay.
- Count the packets that arrive after their skip (the existing `late` counter).
- Unit tests: feed arrival times, check the values.

### Step 2. Make the wait follow decision FRZ-005

- Replace the fixed 16 ms with the wait from FRZ-005.
- The recommended rule (option c): `wait = clamp(2 × recent lateness, 16 ms, 100 ms)`. With no
  late packets in the history, the wait goes back to 16 ms.
- Keep the existing "one timeout per burst" rule (`head_wait_seq_num`).
- Check that a full queue (512 entries) still releases the head in order. A long wait must not
  overflow the queue at 100 Mbps: 512 entries are about 55 ms. If the wait can be longer than the
  queue holds, report it. Do not change `TAKION_AV_VIDEO_REORDER_QUEUE_SIZE_EXP` without a note
  in the report.
- Unit tests:
  - a 40 ms gap with all packets late: no skip after the wait has adapted;
  - a lost packet: one skip after the wait, as before;
  - a good network: the wait stays 16 ms.

### Step 3. Log

- Add the current wait to the existing `Takion AV drops` line, at most every 10 s (FRZ-004).

## Expected result

- `scripts/build-macos.sh -l -b build-FRZ-001` prints `N of N (100%) tests successful`, with N = 123 + your new tests.
- `scripts/build-macos.sh -b build-FRZ-001` prints `153 of 153 macOS tests passed`.
- `grep -n 'TAKION_AV_REORDER_TIMEOUT_US' lib/src/takion.c` shows it only as the minimum wait.
- No new `CHIAKI_EXPORT` (FRZ-003): `git diff apple-fork -- lib/include | grep CHIAKI_EXPORT` prints nothing.
- The report states the wait you chose and the queue limit check from Step 2.
