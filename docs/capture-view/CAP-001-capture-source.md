# CAP-001: Capture source: devices, picture, sound

| | |
|---|---|
| Plan | [CAP](README.md) |
| Branch | `capture-view/source`, from `apple-fork` |
| Worktree | `/Users/nl/Documents/chiaki-ng-CAP-001` |
| Build folder | `build-CAP-001` |
| Owns | `macos/Sources/Session/Capture/` (new), `macos/Tests/Session/Capture/` (new), `macos/Tests/Runner/main.swift` (one line) |
| Depends on | Decisions CAP-008, CAP-009, CAP-010 (the owner fills them in before the task starts) |

## Why

The owner's PS5 picture comes over HDMI into a capture card. Tetsu must show that picture and
play its sound, so that one app does both picture and input (README §1).

## What to do

### Step 1. Device list

- `CaptureSource.videoDevices()`: `AVCaptureDevice.DiscoverySession` with the external device
  type (capture cards are UVC devices), and the built-in cameras last.
- The audio device of the same card: match by the model ID or the name. Write down the rule you use.
- Unit tests with a fake list: order, matching, an empty list.

### Step 2. The picture

- `AVCaptureSession` with the device input. Choose the device format with the highest frame rate
  at the largest size (prefer 1080p60 or 2160p60). Log the chosen format.
- `CaptureView`: an `AVCaptureVideoPreviewLayer` (`NSViewRepresentable` on macOS,
  `UIViewRepresentable` on iPadOS), aspect fit, black bars. No copy of frames through the app
  (risk CAP-011).
- Ask for the camera permission (`AVCaptureDevice.requestAccess(for: .video)`) on the first `start`.
  A denial sets `errorText` with the System Settings path.

### Step 3. The sound (decision CAP-008)

- With `playSound: true`: play the card's sound with the smallest delay. macOS:
  `AVCaptureAudioPreviewOutput`. iPadOS: the audio session route (check what works; report it).
- Do not change the system's default input or output device.

### Step 4. Errors and stop

- The device goes away during use: `running = false`, `errorText` = "The capture card was disconnected."
- A black picture is not an error. CAP-002 shows the HDCP hint.
- `stop()` releases the device at once (the card's light goes off).

## Expected result

- `scripts/build-macos.sh -b build-CAP-001` prints `123 of 123 (100%) tests successful` and
  `N of N macOS tests passed`, with N = 153 + your new tests.
- The iPad build passes: `scripts/build-ipados.sh -b build-CAP-001-ipados` (if CAP-009 a).
- The public names are exactly those of contract CAP-003:
  `grep -rn 'public' macos/Sources/Session/Capture/` shows no other.
- Not possible for the agent: a real capture card. The owner tests it (README §9).
