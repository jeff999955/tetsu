# CAP-002: Stream window and settings

| | |
|---|---|
| Plan | [CAP](README.md) |
| Branch | `capture-view/integration`, from `apple-fork` |
| Worktree | `/Users/nl/Documents/chiaki-ng-CAP-002` |
| Build folder | `build-CAP-002` |
| Owns | `macos/Sources/Session/StreamRootView.swift`, `macos/Sources/Session/StreamOverlays.swift`, `macos/Sources/SettingsUI/GeneralTab.swift`, `macos/Sources/Core/SettingsStore+Properties.swift`, `macos/Info.plist.in`, `ipados/Info.plist.in`, `macos/Tests/SettingsUI/SettingsUITests.swift` |
| Depends on | Decisions CAP-007, CAP-008 (the owner fills them in before the task starts) |

## Why

The capture view (CAP-001) must show in the stream window in place of the decoded video, with
the input as now. The user needs one switch to turn it on.

## What to do

### Step 1. Settings (contract CAP-004, decision CAP-007)

- Add `captureView` (`settings.capture_view`, Bool, false) and `captureDevice`
  (`settings.capture_device`, String, "") to `SettingsStore+Properties.swift`.
- Settings > General: a "Show capture card" switch and a device picker
  (`CaptureSource.videoDevices()`, plus "Automatic").
- With the switch on, the stream asks for video off (and the stream's sound off with CAP-008 a):
  the value of `audioVideoDisabled` that the stream uses. Do not overwrite the user's own
  Audio/Video choice: compute the effective value. Write the rule in the report.
- Unit tests: the effective value for each combination.

### Step 2. The stream window

- In `StreamRootView`: with the switch on, show `CaptureView(source:)` in place of
  `VideoDisabledView`, over `MetalStreamView`, with `.allowsHitTesting(false)` (CAP-005).
- Start the `CaptureSource` when the stream connects; stop it when the stream ends.
- `errorText` and a black picture: show a short message in `StreamOverlays.swift`. For a black
  picture after 3 s, show the HDCP hint: "No picture? On the PS5, turn off Settings > System >
  HDMI > Enable HDCP." (risk CAP-012).

### Step 3. Permissions (CAP-006)

- Add `NSCameraUsageDescription` to `macos/Info.plist.in` and `ipados/Info.plist.in`:
  "Tetsu shows the picture of your capture card."

## Expected result

- `scripts/build-macos.sh -b build-CAP-002` prints `123 of 123 (100%) tests successful` and
  `N of N macOS tests passed`, with N = 153 + your new tests.
- Until CAP-001 is merged, build against a stub of contract CAP-003 in your branch only if you
  must, and say so in the report. Do not commit files in `macos/Sources/Session/Capture/`.
- `plutil -p` of the built `Info.plist` shows `NSCameraUsageDescription` (Mac and iPad).
- No settings key renamed: `git diff apple-fork -- macos/Sources/Core | grep '^-.*"settings\.'` prints nothing.
