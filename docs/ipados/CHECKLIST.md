# iPadOS app: owner acceptance checklist

Run each line on the iPad with `ChiakiPad.app` and a DualSense. Mark a line `[x]` when it
passes. Write a problem in `feedback.md` (not committed).

## 0. Spike
- [x] 0.1 `ChiakiSpike.app` decodes 1920x1080 HEVC at about 60 fps, lost 0. (2026-12-04,
  iPad Pro 11-inch M4.)

Owner result (2026-12-05, iPad Pro 11-inch M4, iPadOS 27.2): all lines pass except 3.4 and 3.6.

## 1. Setup
- [x] 1.1 Import the Mac's exported profile (Files, or drop it in with Finder). The PS5 shows in the list.
- [x] 1.2 The PS5's state (ready, standby) shows. Wake works from standby.
- [x] 1.3 The settings sheet opens. A change stays after the app restarts.

## 2. Stream
- [x] 2.1 The stream starts. Picture full screen, landscape, no status bar.
- [x] 2.2 HDR game: HDR on the iPad screen, no washed-out colours.
- [x] 2.3 Sound plays (speaker and headphones).
- [x] 2.4 Microphone: the party hears you; mute works.
- [x] 2.5 Two-finger tap opens the stream menu. Quit works.

## 3. DualSense
- [x] 3.1 Every button, both sticks, analog triggers, D-pad, PS button.
- [x] 3.2 Touchpad: touch and click.
- [x] 3.3 Motion (a game with gyro aiming).
- [ ] 3.4 Rumble and haptics: felt, roughly right. **Blocked by iPadOS 27** (2026-12-05): no
  app gets DualSense haptics. Fix attempt archived on branch `ipados/haptics` (F2).
- [x] 3.5 Adaptive triggers in a game that uses them.
- [ ] 3.6 The stream menu opens with the controller combination. **Not built** (no combination; the
  Mac app has none, native-macos-ui D4). The two-finger tap (2.5) opens the menu. Open point O1.

## 4. Life cycle
- [x] 4.1 Home gesture during a stream: the stream stops cleanly. Back in the app: reconnect works.
- [x] 4.2 Three streams in one app run: no crash; memory is freed.
