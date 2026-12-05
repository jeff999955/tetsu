# Task WI report: Mac controllers on GameController, DualSense output over raw HID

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
PROBE HID: IOHIDDeviceSetReport output 0x02 (48 bytes, rumble 0) 0x00000000
PROBE Audio devices: 7
PROBE Audio output: "LG ULTRAGEAR+" uid="1E6D565C-0000-0000-0621-0103803C2278" channels=2 rate=48000 rates=["32000", "44100", "48000"]
PROBE Audio output: "DualSense Wireless Controller" uid="AppleUSBAudioEngine:Sony Interactive Entertainment:DualSense Wireless Controller:1100000:1" channels=4 rate=48000 rates=["48000"] <- DualSense
PROBE Audio output: "MacBook Pro Speakers" uid="BuiltInSpeakerDevice" channels=2 rate=48000 rates=["44100", "48000", "88200", "96000"]
```

Findings on USB:

- GameController: every Core Haptics engine on the DualSense starts on macOS 27. The
  iPadOS 27 fault (D5) does not occur on the Mac.
- IOKit HID: the manager finds the DualSense while GameController uses it. A shared open
  (not seized) succeeds. A 48-byte output report 0x02 succeeds (`kIOReturnSuccess`).
- No permission prompt and no TCC error.
- Core Audio: the DualSense is "DualSense Wireless Controller", 4 output channels, 48 kHz
  only.

### 1.2 Bluetooth

Not measured. The controller was connected by USB during the probe. The agent does not
pair or reconnect a controller. The owner runs the same command with the controller on
Bluetooth (USB cable out).
