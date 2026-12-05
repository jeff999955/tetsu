# Handover: Qt removal and native video (Steps 4b and 4c)

Date: 2026-12-04. Branch: `plan/qt-and-native-video` (not pushed). Both plans run on this one
branch. Task agents branch from it, the coordinator merges back. One PR to `apple-fork` at the end.

## 1. State

| Plan | Tasks | State |
|---|---|---|
| Remove Qt (`docs/remove-qt/`) | TSK-301, TSK-302, TSK-303 | Done, merged. The owner tested a stream. |
| Native video (`docs/native-video/`) | TSK-401, TSK-404, TSK-403, TSK-402, TSK-405, TSK-406 | Done, merged. |
| | **TSK-407** (Takion receive path) | Done, merged (`06909167`). The owner has not streamed with it yet. |
| | **TSK-408** (remove the old path) | Done, merged (`02b29e35`). |

Test counts at `02b29e35` (fresh build `build-plan-x`):
- unit tests: `121 of 121 (100%) tests successful` (124, plus 4 from TSK-407, minus 7 FFmpeg tests);
- macOS tests: `85 of 85 macOS tests passed` (104, minus 21 placebo/pipeline tests, plus 2);
- `ctest -R render`: only `chiaki-metal-render-test`, passes;
- `otool -L` shows no libav*, libplacebo, Vulkan or MoltenVK.

App for owner tests: `build-plan-x/macos/ChiakiMac.app`. Native is the only pipeline now:

```sh
open --stdout ~/chiaki-x.log --stderr ~/chiaki-x.log \
  /Users/nl/Documents/chiaki-ng/build-plan-x/macos/ChiakiMac.app
```

Metal renderer settings apply live.

## 2. Next steps

1. Done (2026-12-04): the owner tested task TSK-406. Checklist line 2.3 passes.
2. Done: TSK-407 merged. Owner: stream and compare with Sony's Remote Play app. Run
   `netstat -s -p udp | grep 'full socket'` before and after. Read `Takion AV drops` in the log. Then the owner streams and compares with Sony's Remote Play app.
3. Not needed now (the owner did not change it; loss after TSK-407 is very low). Owner: test "Wi-Fi packet loss" (`settings.packet_loss_reported_max`) at 100 %. If it helps,
   plan a default change.
4. Done: TSK-408 merged (ran in parallel with TSK-407; disjoint files).
5. Done: the owner's last stream: "all good, all smooth, all high quality".
6. Done: README §6 counts, this file, `PLAN.md` (Steps 4b and 4c done).
7. Ask the owner, then push the branch and open one PR to `apple-fork`.

## 3. Findings from the owner's tests

- TSK-407 stream (2026-12-04, `~/chiaki-x.log`, build `build-plan-x`): the owner says "very good".
  Receive buffer 4194304 bytes. 0 `dropping AV`, 0 `FEC failed`, 1 corrupt frame (FEC repaired
  it), `Takion AV drops: overflow 0, timeout-skip 8, late 0`. The TSK-406 log (`~/chiaki-f.log`, about
  8 times shorter) had 145 drops, 79 FEC failures, 298 corrupt-frame reports.
  At start, 19 "Remote is already in use" answers, 1 s apart (TSK-406 step 3), then the session started.

- Decided (2026-12-04, coordinator's pick at the owner's request): TSK-407 keeps an early skip of a
  missing packet, made because the queue was full, in `overflow`. `timeout-skip` counts only
  skips after the full 16 ms. So `overflow` > 0 means the queue is too small; `timeout-skip`
  means the packet was really lost on the network.

- Native is about equal to Placebo in SDR. Native HDR (Metal EDR, PQ) is much better.
  MetalFX is better than Placebo's scaler. Latency is equal. Memory is freed after each stream
  (under 1 GB, about 10 % GPU at 1080p60 HDR).
- After a lost frame, VideoToolbox decodes the repaired frame without an error (broken pixels).
  FFmpeg HEVC skips frames until a keyframe (freeze). "Request IDR Frame on FEC Failure" fixes
  both; TSK-406 made it the default. All keyframe requests in the logs were answered.
- chiaki drops packets itself: a 100 KB socket buffer and a 64-entry video reorder queue.
  Task TSK-407 fixes this. The loss report to the PS5 is capped at 5 %.
- Error concealment (hole filling) is the owner's own work, after this plan (README DEC-417).

## 4. Owner decisions not yet taken

- Optional follow-up after TSK-408: `ConnectConfig.swift` (not in TSK-408's set) still uses small shims
  (`VideoPipeline.native`, `requestedVideoPipeline`, `settings.hw_decoder`, a fixed
  `availableDecoders`) and old comments. `scripts/build-macos.sh` still says "113 of 113".
  `lib/config.h.in` keeps the FFmpeg/Pi decoder lines (always 0).

- Snap band of the colour sliders (2 % of the range). It hides values near neutral.
- Default of "Wi-Fi packet loss" after the owner's test.

## 5. Leftovers

- Worktrees: `../chiaki-ng-ws{D,F,M,P,TSK-301,TSK-302,TSK-303,U,TSK-401,V0t}`. Remove them after the PR.
- Build folders: `build-plan*`, and `build-wsF-clean` in `../chiaki-ng-wsF`.
- Test settings files: `~/Library/Preferences/com.chiaki.ChiakiMac.test-*.plist` and
  `com.chiaki.ChiakiMac.unit-tests.*.plist`. The coordinator may not delete them; the owner can.
- `third-party/cpp-steam-tools` (untracked) and `.git/modules/third-party/cpp-steam-tools`:
  the submodule was removed in TSK-301. The owner can delete both.
- Owner logs: `~/chiaki-*.log`.

## 6. Rules to keep

- Never read or write the owner's real settings domain `com.chiaki.ChiakiMac`.
- Agents never pair, wake, sign in or stream.
- Commit without asking. Ask before a push.
