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
PROBE HID: IOHIDDeviceGetReport feature 0x20 0x00000000, 64 bytes, firmware 0x0630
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
- IOKit HID: feature report 0x20 reads (64 bytes). Firmware 0x0630, so
  `DualSenseEffect.rumble` uses the new rumble bits (firmware >= 0x0224). GameController
  does not give the firmware version: the HID path reads it here.
- TCC: no prompt was seen. The unified log shows only `kTCCServiceListenEvent` queries
  with `preflight=yes` for `chiaki-macos-tests`, no prompt and no denial. Open point: TCC
  charges the terminal app for a test run, not `ChiakiMac.app`. The app's first HID open
  can still ask for Input Monitoring. The owner checks this after WZ.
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

## 2. Status

Steps 2 to 5 are not started. Step 2 decides with the USB and the Bluetooth results
(task file §2). Test count without the probe: `108 of 108 macOS tests passed`,
`9 tests skipped on macOS` (8 plus the probe).
