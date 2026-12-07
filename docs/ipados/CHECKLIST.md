# iPadOS app: owner acceptance checklist

Run each line on the iPad with `ChiakiPad.app` and a DualSense. Mark a line `[x]` when it
passes. Write a problem in `feedback.md` (not committed).

## 0. Spike
- [x] 0.1 `ChiakiSpike.app` decodes 1920x1080 HEVC at about 60 fps, lost 0. (2026-12-04,
  iPad Pro 11-inch M4.)

Owner result (2026-12-05, iPad Pro 11-inch M4, iPadOS 27.2): all lines pass except 3.4 (blocked, DEC-605; TSK-613 haptic sound on USB tested: not felt, now off). 3.6 is dropped (DEC-602).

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
- [ ] 3.4 Rumble and haptics. **Blocked by iPadOS 27** (DEC-605): Core Haptics fails on USB and
  Bluetooth. TSK-613's haptic sound on USB channels 3 and 4 was written (peaks 0.5 to 0.8) but not
  felt (owner, 2026-12-05); it is off unless `CHIAKI_HAPTIC_AUDIO=1`.
- [x] 3.5 Adaptive triggers in a game that uses them.
- ~~3.6 The stream menu opens with the controller combination.~~ Dropped: the controller has
  no interaction with the stream menu (DEC-602).

## 4. Life cycle
- [x] 4.1 Home gesture during a stream: the stream stops cleanly. Back in the app: reconnect works.
- [x] 4.2 Three streams in one app run: no crash; memory is freed.

## 5. Mac regression (after each wave or merge into `plan/ipados`)

The Mac-only code (`macos/Sources/Platform/macOS/`) has no iPad test. A bug there broke
Command+O and all keyboard and mouse input from task TSK-602 to 287b5347 (handover OPN-605).
Start the merged Mac build, then check:

- [x] 5.1 Command+O during a stream opens the stream menu. Command+O again closes it. (2026-12-05; again after TSK-612, 2026-12-05) Fails after a switch to another window and back: handover OPN-609.
- [x] 5.2 Settings > Keys: turn on "Keyboard as controller". A mapped key moves the game. (after TSK-612, 2026-12-05)
- [ ] 5.3 Settings > Keys: turn on "Enable Mouse Touchpad". A drag moves on the touchpad. (skipped by the owner, 2026-12-05)
- [x] 5.4 DualSense: buttons, rumble and adaptive triggers in a game. (after TSK-612, 2026-12-05)
- [x] 5.5 Settings > Keys: change one key; the change stays after the app restarts. (2026-12-07, Tetsu 1.0.0 build: passes. OPN-610 closed, not reproduced; TSK-902.) Was: FAILS after TSK-612 (2026-12-05).
- [x] 5.6 Settings > Controllers lists the DualSense (no mapping screen). (after TSK-612, 2026-12-05)
- [ ] 5.7 Sound plays on the chosen output device; the microphone works. (skipped by the owner, 2026-12-05)
- [x] 5.8 DualSense on USB: haptics felt; on Bluetooth: rumble felt. (USB haptics: pass after TSK-612, 2026-12-05)
