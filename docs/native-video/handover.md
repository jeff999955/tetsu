# Handover: Qt removal and native video (Steps 4b and 4c)

Date: 2026-12-04. Branch: `plan/qt-and-native-video` (not pushed). Both plans run on this one
branch. Task agents branch from it, the coordinator merges back. One PR to `apple-fork` at the end.

## 1. State

| Plan | Tasks | State |
|---|---|---|
| Remove Qt (`docs/remove-qt/`) | Q1, Q2, Q3 | Done, merged. The owner tested a stream. |
| Native video (`docs/native-video/`) | V0, U, M, D, P, F | Done, merged. |
| | **T** (Takion receive path) | Planned: [T-takion-receive.md](T-takion-receive.md). Not started. |
| | **X** (remove the old path) | Planned: [X-remove-old-path.md](X-remove-old-path.md). Starts after T and the checklist. |

Test counts at `24571b70` (build `build-plan-f`):
- unit tests: `124 of 124 (100%) tests successful`;
- macOS tests: `104 of 104 macOS tests passed`;
- `chiaki-render-test` and `chiaki-metal-render-test` pass.

App for owner tests: `build-plan-f/macos/ChiakiMac.app`. Start it with a log file:

```sh
open --env CHIAKI_MAC_VIDEO_PIPELINE=native --stdout ~/chiaki-x.log --stderr ~/chiaki-x.log \
  /Users/nl/Documents/chiaki-ng/build-plan-f/macos/ChiakiMac.app
```

The pipeline setting applies at the next stream. Metal renderer settings apply live.

## 2. Next steps

1. Owner: check task F. Checklist line 2.3 (new sliders), the double-click reset on a
   slider and on its value text, and "Reset to Neutral".
2. Start task T. Then the owner streams and compares with Sony's Remote Play app.
3. Owner: test "Wi-Fi packet loss" (`settings.packet_loss_reported_max`) at 100 %. If it helps,
   plan a default change.
4. Start task X when the checklist passes.
5. Owner: one last stream (SDR, HDR, reconnect).
6. Coordinator: update README §6 counts, this file, and `PLAN.md` (Steps 4b and 4c done).
7. Ask the owner, then push the branch and open one PR to `apple-fork`.

## 3. Findings from the owner's tests

- Native is about equal to Placebo in SDR. Native HDR (Metal EDR, PQ) is much better.
  MetalFX is better than Placebo's scaler. Latency is equal. Memory is freed after each stream
  (under 1 GB, about 10 % GPU at 1080p60 HDR).
- After a lost frame, VideoToolbox decodes the repaired frame without an error (broken pixels).
  FFmpeg HEVC skips frames until a keyframe (freeze). "Request IDR Frame on FEC Failure" fixes
  both; F made it the default. All keyframe requests in the logs were answered.
- chiaki drops packets itself: a 100 KB socket buffer and a 64-entry video reorder queue.
  Task T fixes this. The loss report to the PS5 is capped at 5 %.
- Error concealment (hole filling) is the owner's own work, after this plan (README T-2).

## 4. Owner decisions not yet taken

- Snap band of the colour sliders (2 % of the range). It hides values near neutral.
- Default of "Wi-Fi packet loss" after the owner's test.

## 5. Leftovers

- Worktrees: `../chiaki-ng-ws{D,F,M,P,Q1,Q2,Q3,U,V0,V0t}`. Remove them after the PR.
- Build folders: `build-plan*`, and `build-wsF-clean` in `../chiaki-ng-wsF`.
- Test settings files: `~/Library/Preferences/com.chiaki.ChiakiMac.test-*.plist` and
  `com.chiaki.ChiakiMac.unit-tests.*.plist`. The coordinator may not delete them; the owner can.
- `third-party/cpp-steam-tools` (untracked) and `.git/modules/third-party/cpp-steam-tools`:
  the submodule was removed in Q1. The owner can delete both.
- Owner logs: `~/chiaki-*.log`.

## 6. Rules to keep

- Never read or write the owner's real settings domain `com.chiaki.ChiakiMac`.
- Agents never pair, wake, sign in or stream.
- Commit without asking. Ask before a push.
