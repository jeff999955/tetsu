# Task TSK-610 report: Mac controllers on GameController, DualSense output over raw HID

Branch `ipados/mac-controllers`, from `plan/ipados`. Written 2026-12-05.
macOS 27.2.1 (26B131), Apple Silicon.

## 1. Probe (step 1)

Command (the DualSense was connected by USB):

```sh
cd /Users/nl/Documents/chiaki-ng-wsWI && \
  CHIAKI_CONTROLLER_PROBE=1 build-wsWI/macos/chiaki-macos-tests macos/Tests/Fixtures | grep PROBE
```

### 1.1 USB

```text
PROBE GC controllers: 1
PROBE GC controller: name="DualSense Wireless Controller" category="DualSense" dualSense=true haptics=true
PROBE GC haptics localities: ["All", "Default", "Handles", "Left Handle", "Right Handle"]
PROBE GC engine Default: createEngine ok, start() ok, 0.3 s player ok
PROBE GC engine All: createEngine ok, start() ok, 0.3 s player ok
PROBE GC engine Handles: createEngine ok, start() ok, 0.3 s player ok
PROBE GC engine Left Handle: createEngine ok, start() ok, 0.3 s player ok
PROBE GC engine Right Handle: createEngine ok, start() ok, 0.3 s player ok
PROBE GC engine Triggers: createEngine nil
PROBE GC engine Left Trigger: createEngine nil
PROBE GC engine Right Trigger: createEngine nil
PROBE HID: GameController has the controller: true
PROBE HID: IOHIDManagerOpen 0x00000000
PROBE HID: DualSense devices found: 1
PROBE HID device: "DualSense Wireless Controller" product=0x0ce6 transport=USB maxOutputReport=48 usage=1/5
PROBE HID: IOHIDDeviceOpen (not seized) 0x00000000
PROBE HID: IOHIDDeviceGetReport feature 0x20 0x00000000, 64 bytes, firmware 0x0630
PROBE HID: IOHIDDeviceSetReport output 0x02 (48 bytes, rumble 0) 0x00000000
PROBE Audio devices: 7
PROBE Audio output: "LG ULTRAGEAR+" uid="1E6D565C-0000-0000-0621-0103803C2278" channels=2 rate=48000 rates=["32000", "44100", "48000"]
PROBE Audio output: "DualSense Wireless Controller" uid="AppleUSBAudioEngine:Sony Interactive Entertainment:DualSense Wireless Controller:1100000:1" channels=4 rate=48000 rates=["48000"] <- DualSense
PROBE Audio output: "MacBook Pro Speakers" uid="BuiltInSpeakerDevice" channels=2 rate=48000 rates=["44100", "48000", "88200", "96000"]
```

Findings on USB:

- GameController: every Core Haptics engine on the DualSense starts on macOS 27. The
  iPadOS 27 fault (DEC-605) does not occur on the Mac.
- IOKit HID: the manager finds the DualSense while GameController uses it. A shared open
  (not seized) succeeds. A 48-byte output report 0x02 succeeds (`kIOReturnSuccess`).
- IOKit HID: feature report 0x20 reads (64 bytes). Firmware 0x0630, so
  `DualSenseEffect.rumble` uses the new rumble bits (firmware >= 0x0224). GameController
  does not give the firmware version: the HID path reads it here.
- TCC: no prompt was seen. The unified log shows only `kTCCServiceListenEvent` queries
  with `preflight=yes` for `chiaki-macos-tests`, no prompt and no denial. Open point: TCC
  charges the terminal app for a test run, not `ChiakiMac.app`. The app's first HID open
  can still ask for Input Monitoring. The owner checks this after TSK-612.
- Core Audio: the DualSense is "DualSense Wireless Controller", 4 output channels, 48 kHz
  only.

### 1.2 Bluetooth

Not measured. The controller was connected by USB during the probe. The agent does not
pair or reconnect a controller. The controller is already paired with this Mac. Owner steps:

1. Disconnect the USB cable from the DualSense.
2. Push the PS button. Wait until the light bar is on.
3. Make sure that the transport is Bluetooth:
   `ioreg -r -c IOHIDDevice -l | grep -A3 '"VendorID" = 1356' | grep Transport`
4. Run the probe:
   `cd /Users/nl/Documents/chiaki-ng-wsWI && CHIAKI_CONTROLLER_PROBE=1 build-wsWI/macos/chiaki-macos-tests macos/Tests/Fixtures | grep PROBE`
5. Copy the `PROBE` lines into this section.

The rumble-0 report changes nothing that you can feel.

## 2. Decision (step 2)

The owner decided on 2026-12-05: no Bluetooth probe run. The coordinator gave the rules.

| Controller | Output | Why |
|---|---|---|
| DualSense, USB and Bluetooth | Rumble and triggers: IOKit HID output reports (DEC-607). USB: report 0x02, 48 bytes. Bluetooth: report 0x31, 78 bytes, sequence, tag 0x10, CRC32 (SDL framing). | USB measured: open and `SetReport` give `kIOReturnSuccess`. Bluetooth is not measured. |
| DualSense, HID fails | GameController: Core Haptics rumble, `GCDualSenseAdaptiveTrigger` for triggers. Log once with the IOReturn code. | Guard for the unmeasured Bluetooth path. Lost: raw trigger effects that have no GameController mode (risk RSK-603). |
| DualSense haptics, USB | The PS5 haptic sound to the Core Audio device "DualSense Wireless Controller", channels 3 and 4, 48 kHz. | Measured: 4 channels, 48 kHz. |
| DualSense haptics, Bluetooth | Haptics to rumble (`Input.hapticRumbleStrength`), as today. | Bluetooth has no audio device. |
| Other controllers | GameController rumble through Core Haptics. If the engine fails, log once and go on. | Measured: Core Haptics engines start on macOS 27. |

Rumble firmware rule: the firmware comes from HID feature report 0x20 (USB: 0x0630).
Haptic audio queue: at most 60 ms, as today with SDL (coordinator decision; the task file
says 10 ms).

## 3. What TSK-610 added

| Item | Where |
|---|---|
| Factory for TSK-612: `Input.makeMacControllerSource(settings:) -> GameControllerSource` (`@MainActor`, macOS only) | `macos/Sources/Input/GameController/GameControllerSource.swift` |
| Mac feedback sink `Input.MacControllerFeedback` | `macos/Sources/Platform/macOS/Input/DualSenseHIDFeedback.swift` |
| HID framing, device match, `Input.DualSenseHIDDevice` | `macos/Sources/Platform/macOS/Input/DualSenseHID.swift` |
| Haptic audio: converter, queue, device choice, AUHAL output, device watcher | `macos/Sources/Platform/macOS/Input/HapticAudio.swift` |
| Protocol `Input.GameControllerFeedbackDriver` (internal) | `macos/Sources/Input/GameController/GameControllerFeedback.swift` |
| D-pad touch mode `Input.DpadTouchFilter` (used on the Mac only) | `macos/Sources/Input/GameController/DpadTouchFilter.swift` |

The probe also runs the sink's own code on the DualSense (no report, only silence):

```text
PROBE Sink HID open: ok, USB, product 0x0ce6, firmware 0x0630
PROBE Sink haptic audio open: ok, device "DualSense Wireless Controller", isOpen=true
PROBE Sink haptic audio closed: isOpen=false
```

The first haptic audio run crashed (SIGTRAP): the render callback was a closure inside the
main-actor `open`, so Swift checked main-actor isolation on the audio thread. The callback is
now a file-level function. The probe found this; a unit test without the device cannot.

### Symbols used from the SDL files (TSK-612 must keep them)

From `macos/Sources/Platform/macOS/Input/ControllerFeedback.swift`:
`Input.DualSenseEffect` (`.rumble`, `.triggers`), `Input.hapticRumbleStrength`
(it calls `Input.scaleHapticRumble` and `Input.hapticRumbleMinStrength`),
`Input.Feedback.dualSenseAudioNeedle`, `Input.Feedback.retryDelaysMs`,
`Input.Feedback.rumblePacketsPerRumble`. No other SDL file is used. The tests also use
`Input.DualSenseEffect` and `Input.Feedback.dualSenseAudioNeedle` and `.retryDelaysMs`.

### Differences from the SDL path

- The source uses one controller (the first DualSense, else the first extended gamepad).
  The SDL source merges all controllers. The handheld rule has one controller to keep.
- The haptic audio queue keeps at most 60 ms, as SDL (coordinator decision). The task
  file says 10 ms.
- Bluetooth HID output is not measured. It sends sequence 0 always, as SDL. A failed open
  or report goes to GameController.
- `makeMacControllerSource` gives a controller-only source. It does not conform to
  `KeyboardMouseEventHandling` and does not merge the keyboard or the touch screen. TSK-612
  adds that.
- The D-pad touch mode runs on the controller state only. `Input.Manager` ran it after the
  merge with the keyboard and the touch screen. If TSK-612 wraps this source in a merger that
  also runs the D-pad touch mode, the mode runs two times. Keyboard D-pad keys do not
  move the touch in this source.
- HID reports are synchronous `IOHIDDeviceSetReport` calls on the main actor. SDL sent them
  on its rumble thread and merged pending reports.

## 4. Checks

| Check | Result |
|---|---|
| `scripts/build-macos.sh -b build-wsWI` | `121 of 121 (100%) tests successful, 0 (0%) test skipped.` `118 of 118 macOS tests passed`, `9 tests skipped on macOS` |
| App tests with `CHIAKI_CONTROLLER_PROBE=1` | `119 of 119 macOS tests passed`, `8 tests skipped on macOS` |
| `scripts/build-ipados.sh -b build-wsWI-ios` | `Built (unsigned): /Users/nl/Documents/chiaki-ng-wsWI/build-wsWI-ios/macos/Release-iphoneos/ChiakiPad.app` |
| Simulator | Not run: owner decision DEC-608 (no iOS Simulator tests). |
| ChiakiMac.app, 5 s, `com.chiaki.ChiakiMac.test-WI` | SDL opens the DualSense, discovery finds the PS5, no error. The domain was not created. |
