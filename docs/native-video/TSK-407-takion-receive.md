# Task TSK-407: Takion receive path

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/takion-receive`, from `plan/qt-and-native-video` (after TSK-406) |
| Worktree | `../chiaki-ng-wsT` |
| Owns (edit only these) | `lib/src/takion.c`, `lib/include/chiaki/takion.h`, `lib/src/reorderqueue.c`, `lib/include/chiaki/reorderqueue.h`, `test/takion.c`, `test/reorderqueue.c` |
| Must not edit | `macos/**`, the Takion wire format, the `a_rwnd` value sent to the PS5 |
| Runs in parallel with | nothing (run it before TSK-408) |

## 1. Why: the problem

Sony's Remote Play app gives a clean picture on the same Wi-Fi and PS5. chiaki shows many
lost frames. The owner's log (`~/chiaki-f.log`, 1080p, native pipeline) shows that chiaki
drops packets itself:

1. **The socket receive buffer is 100 KB.** `TAKION_A_RWND 0x19000` (`takion.c:41`) is also
   the `SO_RCVBUF` value (`takion.c:264`, `:352`). At 100 Mbps it is full after about 8 ms. A
   keyframe burst is several hundred KB. macOS reports
   `172733 dropped due to full socket buffers` (system-wide, since boot).
2. **The video reorder queue drops packets that arrived.** It has 64 entries
   (`TAKION_AV_VIDEO_REORDER_QUEUE_SIZE_EXP 6`, `takion.c:46`) with
   `CHIAKI_REORDER_QUEUE_DROP_STRATEGY_BEGIN` (`:1736`). The wait for a late packet is 16 ms
   (`TAKION_AV_REORDER_TIMEOUT_US`), but 64 packets arrive in about 7 ms. On overflow,
   `chiaki_reorder_queue_push` drops the oldest received packets. The log has 145
   `Takion dropping AV packet` lines; each can make `FEC failed`.
3. Not for this task, for information: the loss report to the PS5 is capped by the setting
   `settings.packet_loss_reported_max` (default 5 %). The log shows
   `Clamping reported packet loss: measured=40.8% reported_max=5.0%`. The owner tests this
   setting by hand.

The upstream commit that added the AV reorder queues is `ea32368b` (2026-03-27).

## 2. What to do

Make one commit per step.

1. **Receive buffer.** Request `SO_RCVBUF` = 4 MB, separate from `a_rwnd`. The `a_rwnd` sent
   in the init and data-ack messages stays `TAKION_A_RWND`. After `setsockopt`, read the value
   back with `getsockopt` and log it once at info level ("Takion receive buffer: N bytes").
   If the request fails, try smaller sizes (2 MB, 1 MB) before the old value.
2. **Video reorder queue.** Make it 512 entries (`SIZE_EXP 9`). A packet must not be dropped
   from the head while the head's 16 ms wait has not ended. If the queue is full before the
   timeout, flush the head as a timeout skip (count it), not as a silent drop of received
   packets behind it. Keep the audio queue as it is unless the same fault applies; if so,
   state it in the report.
3. **Drop counters.** Count, per stream:
   - packets dropped by queue overflow;
   - packets skipped by the reorder timeout;
   - packets received twice or too old.

   Log the counters once every 5 s at info level, only when one has changed:
   "Takion AV drops: overflow N, timeout-skip N, late N". Add no public API beyond what the
   counters need. Do not change `macos/`.
4. **Tests.** In `test/reorderqueue.c` and `test/takion.c`:
   - a burst of 200 packets with one late packet that arrives within 16 ms loses no packet;
   - the counters count each case once;
   - the existing tests still pass.

## 3. Expected result

- `scripts/build-macos.sh -b build-wsT` builds with no new warning in the files you own.
- Unit tests: `N of N (100%) tests successful`, N = 124 plus the tests you add.
- macOS tests: `104 of 104 macOS tests passed` (you do not touch `macos/`).
- `grep -n 'SO_RCVBUF' lib/src/takion.c` shows the new request, and the `a_rwnd` lines are unchanged.

Not your check: a real stream. The owner streams and compares with Sony's app. The owner can
check the kernel counter before and after a stream: `netstat -s -p udp | grep 'full socket'`.
