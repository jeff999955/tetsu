# Plan CAP: capture card view

Topic code **CAP** (capture). Topic IDs: `docs/PROCESS.md` §2a (on branch `plan/stream-freeze`).
Status: **planned, not started**. The owner decides the open decisions (§7) before Phase 3.

## 1. Why

The owner plays with the PS5's HDMI output through a capture card into the Mac, and watches it
in OBS. Remote Play then only needs to carry the controller input. Today that takes two apps:
OBS for the picture, Tetsu for the input.

The picture over HDMI has no Wi-Fi freezes (plan FRZ) and a low, steady delay (the card's,
often 30–60 ms). So a capture card view gives the smoothest picture Tetsu can offer.

## 2. What exists already (controller-only mode)

- **Settings > General > Audio/Video** has "Video Disabled" and "Audio and Video Disabled"
  (`settings.audioVideoDisabled`, bits 0x01 audio, 0x02 video).
- `lib/` then asks the PS5 for 360p and drops the video packets without decoding
  (`lib/src/takion.c:1787`); audio packets likewise, haptics stay (`:1801`).
- `StreamRootView` shows `VideoDisabledView` (a black screen with a message) over `MetalStreamView`.
  `MetalStreamView` stays: it catches the keyboard, the mouse and the full screen.
- The owner can use this today with OBS. It is not part of this plan.

## 3. Goal

| | Now | After this plan |
|---|---|---|
| Picture | OBS, or the black "Video Disabled" screen | The capture card in Tetsu's stream window, full screen |
| Sound | OBS, or the stream | The capture card's sound (DEC: §7) |
| Input | Tetsu (controller-only) | Unchanged |
| Apps | Two | One |

## 4. Rules of this plan

- One task = one agent = one task file. Read `AGENTS.md` first.
- One wave. The two tasks run in parallel against the contract (§6). No two share a file.
- No PS5, no stream, no iOS Simulator. A capture card may not be connected: tests use the
  device list and fakes. The owner tests with the real card (§9).

## 5. The tasks

| ID | Task | Branch | Owns |
|---|---|---|---|
| CAP-001 | [Capture source: devices, picture, sound](CAP-001-capture-source.md) | `capture-view/source` | `macos/Sources/Session/Capture/` (new folder), `macos/Tests/Session/Capture/` (new folder), `macos/Tests/Runner/main.swift` (one line to register the new tests) |
| CAP-002 | [Stream window and settings](CAP-002-stream-integration.md) | `capture-view/integration` | `macos/Sources/Session/StreamRootView.swift`, `macos/Sources/Session/StreamOverlays.swift`, `macos/Sources/SettingsUI/GeneralTab.swift`, `macos/Sources/Core/SettingsStore+Properties.swift`, `macos/Info.plist.in`, `ipados/Info.plist.in`, `macos/Tests/SettingsUI/SettingsUITests.swift` |

## 6. Interface contract

- **CAP-003. Capture API.** CAP-001 makes, in module `ChiakiMacCore`:
  ```swift
  public struct CaptureDeviceInfo: Identifiable, Hashable, Sendable { public let id: String; public let name: String }
  @MainActor @Observable public final class CaptureSource {
      public static func videoDevices() -> [CaptureDeviceInfo]   // capture cards and cameras
      public init()
      public private(set) var running: Bool
      public private(set) var errorText: String?                // nil, or a message for the user
      public func start(deviceID: String?, playSound: Bool)       // nil: the first external device
      public func stop()
  }
  public struct CaptureView: View { public init(source: CaptureSource) }   // the picture, aspect fit
  ```
  CAP-002 uses only these names. CAP-001 may add internal names freely.
- **CAP-004. Settings.** CAP-002 adds two keys, read and written only in
  `SettingsStore+Properties.swift`: `settings.capture_view` (Bool, default false) and
  `settings.capture_device` (String, default "": the first external device). No key is renamed.
- **CAP-005. Input.** The capture view never takes the mouse or the keyboard:
  `.allowsHitTesting(false)`. `MetalStreamView` stays under it and catches the input as now.
- **CAP-006. Permissions.** The capture card is a camera for macOS and iPadOS:
  `NSCameraUsageDescription` (and the microphone permission for its sound) in both Info.plist files.

## 7. Open decisions (the owner decides before Phase 3)

| ID | Question | Options | Recommendation |
|---|---|---|---|
| CAP-007 | Where does the user turn it on? | (a) a setting in Settings > General ("Show capture card"), which also sets video off; (b) a choice per console; (c) a menu when you connect | (a): one switch, the same as the existing Audio/Video setting |
| CAP-008 | Which sound plays? | (a) the capture card's sound (stream audio off); (b) the stream's sound | (a): it matches the picture, with no Wi-Fi skips |
| CAP-009 | The iPad too? | (a) Mac and iPad (USB-C capture cards work on iPadOS 17 and later); (b) Mac first | (a): the same AVFoundation code, small extra work |
| CAP-010 | Upscaling (MetalFX, ML) of the capture picture? | (a) no, show the card's picture as it is; (b) yes, through the Metal renderer | (a) first. The card gives 1080p or 4K already. (b) is a later plan |

## 8. Risks

| ID | Risk | Mitigation |
|---|---|---|
| CAP-011 | The preview adds delay. | Use `AVCaptureVideoPreviewLayer` (no copy through the app). Log the device format. |
| CAP-012 | HDCP: the PS5 blocks the picture to a capture card. | The user turns off **Settings > System > HDMI > Enable HDCP** on the PS5. The view shows this hint when the picture is black (FAQ too). |
| CAP-013 | The card's sound and the AirPods: the card's sound input can put Bluetooth headphones in call mode. | Use the card only as an input; check the route on the owner's setup (§9). |

## 9. Checks that only the owner can do

1. Mac with the capture card: turn on the setting, connect. The card's picture shows full screen. The keyboard and the controller work.
2. The sound plays from the card (CAP-008), with no echo of the stream's sound.
3. Unplug the card during a stream: the view shows the error text, the input keeps working.
4. iPad with a USB-C capture card (if CAP-009 a).

## 10. IDs

| ID | Kind | Meaning |
|---|---|---|
| CAP-001 | Task | Capture source |
| CAP-002 | Task | Stream window and settings |
| CAP-003 – CAP-006 | Contract | §6 |
| CAP-007 – CAP-010 | Decision (open) | §7 |
| CAP-011 – CAP-013 | Risk | §8 |
