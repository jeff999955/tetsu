# Plan APS: an App Store iPad app that plays through the Mac relay

Topic code **APS** (App Store). Plan 12 in order. Item IDs follow `docs/PROCESS.md` §2a.
Status: **planned, not started**. The owner decides the open decisions (§7) before Phase 3.
Base: branch `feature/mac-relay` (commit `830c5b38`, Tetsu 1.1.0, Mac relay; not merged into `apple-fork`).

## 1. Why

The owner wants the iPad as the main device, with an app from the App Store (owner, 2026-12-09).
The sideloaded Tetsu must be signed again every 7 days with a free Apple ID, and it is AGPL.
AGPL conflicts with the App Store terms (OPN-701).

The Mac relay (`feature/mac-relay`) changes this. The Mac holds the PS5 session with `lib/`.
The iPad only receives standard H.264 or HEVC samples and Opus packets, and sends the controller.
An iPad app that only speaks this relay protocol needs no code from chiaki-ng. If it is new
code, it can have its own licence (MIT) and go to the App Store.

## 2. What stays and what is new

| Part | Now | After this plan |
|---|---|---|
| Mac Tetsu (AGPL) | Relay v1: TCP port 9310, no pairing, no encryption | Relay v2: pairing with a code, encrypted link, own controller message |
| Sideloaded iPad Tetsu (AGPL) | Plays direct, and "Play via Mac" (relay v1) | Plays direct. "Play via Mac" goes away (APS-008) |
| App Store iPad app (MIT) | None | New: `remote/`. Pairs with the Mac, plays through it |
| Relay protocol code | `macos/Sources/Session/RelayProtocol.swift` (AGPL repo) | Swift module `RelayKit` in `remote/RelayKit/` (MIT), used by both apps |

## 3. Rules of this plan

- One task = one agent = one task file. Read `AGENTS.md` first.
- **Isolation (APS-011).** An agent that writes code in `remote/` must not open, read or copy
  any file in `lib/`, `macos/`, `cli/`, `test/`, `third-party/` or `gui/`. It works only from
  this README, its task file, `remote/PROTOCOL.md` and Apple's documentation. This keeps
  `remote/` free of code derived from chiaki-ng.
- No task edits `PLAN.md`, `AGENTS.md`, or `docs/` outside its own report.
- Tests: no PS5, no stream, no iOS Simulator (owner rule). RelayKit tests run on the Mac.

## 4. The tasks

| ID | Wave | Task | Branch | Owns |
|---|---|---|---|---|
| APS-016 | 0 | [Skeleton: `remote/`, RelayKit module, build targets, isolation check](APS-016-skeleton.md) | `app-store/skeleton` | `CMakeLists.txt` (root), `macos/CMakeLists.txt`, `remote/**`, `scripts/check-remote-isolation.sh`, `macos/Sources/Session/RelayProtocol.swift` (delete), `macos/Sources/Session/RelayHost.swift`, `macos/Sources/Session/RelayClient.swift` (imports only) |
| APS-017 | 1 | [RelayKit v2: messages, pairing, encrypted link](APS-017-relaykit.md) | `app-store/relaykit` | `remote/RelayKit/**`, `remote/PROTOCOL.md` |
| APS-018 | 1 | [Mac relay host v2](APS-018-mac-host.md) | `app-store/mac-host` | `macos/Sources/Session/RelayHost.swift`, `macos/Sources/Session/RelayControllerMap.swift` (new), `macos/Sources/SettingsUI/GeneralTab.swift`, `macos/Sources/Core/SettingsStore+Relay.swift`, `macos/Tests/Session/RelayHostTests.swift` (new) |
| APS-019 | 1 | [Remote app: stream (video, sound, stats)](APS-019-remote-stream.md) | `app-store/remote-stream` | `remote/App/Stream/**` |
| APS-020 | 1 | [Remote app: screens, pairing UI, controller input](APS-020-remote-shell.md) | `app-store/remote-shell` | `remote/App/Shell/**`, `remote/App/Input/**`, `remote/App/Resources/**` |
| APS-021 | 1 | [Sideloaded Tetsu: remove "Play via Mac"](APS-021-remove-relay-client.md) (only if APS-008 = a) | `app-store/remove-client` | `macos/Sources/Session/RelayClient.swift` (delete), `macos/Sources/Hosts/RelayConnectView.swift` (delete), `macos/Sources/Session/StreamSession.swift`, `macos/Sources/Hosts/HostsRootView.swift`, `macos/Sources/Core/Contracts.swift` |
| APS-022 | 2 | [App Store packaging and submission files](APS-022-packaging.md) | `app-store/packaging` | `remote/App/Info.plist`, `remote/App/PrivacyInfo.xcprivacy`, `remote/App/Assets/**`, `scripts/release-remote.sh`, `docs/app-store/SUBMISSION.md` |

APS-018 also owns the Mac relay's settings keys in `SettingsStore+Relay.swift`. APS-021 must
not edit that file: if it removes `relayMacHost`, it reports the line for APS-018's follow-up.

## 5. Layout

```
remote/                          MIT. Never imports CChiaki or ChiakiMacCore (APS-011)
  LICENSE                        MIT, "Copyright (c) 2026 Yang-Che Tseng"
  PROTOCOL.md                    The relay protocol v2 (APS-013). APS-017
  CMakeLists.txt                 Targets RelayKit, RelayKitTests, TetsuRemote. APS-016
  RelayKit/Sources/*.swift       APS-017 (APS-016 makes the stubs)
  RelayKit/Tests/*.swift         APS-017
  App/RemoteApp.swift            @main. APS-016, then APS-020
  App/Shell/                     Screens, pairing, settings, About. APS-020
  App/Input/                     GameController to ControllerMessage, rumble. APS-020
  App/Stream/                    Decode, show, play. APS-019
  App/Resources/                 Strings, images for the screens. APS-020
  App/Assets/, Info.plist,
  PrivacyInfo.xcprivacy          App Store files. APS-022
scripts/check-remote-isolation.sh  APS-016
```

## 6. Interface contract

### APS-011. Isolation

- `remote/` imports only Apple frameworks and `RelayKit`. Never `CChiaki`, `ChiakiMacCore` or
  any file outside `remote/`.
- `scripts/check-remote-isolation.sh` fails (exit 1) if a file in `remote/` contains `CChiaki`,
  `ChiakiMacCore`, `chiaki_` or `Chiaki` (any case), or if `remote/CMakeLists.txt` names a path
  outside `remote/`. Every task that touches `remote/` runs it.
- Each Swift file in `remote/` starts with `// SPDX-License-Identifier: MIT`.

### APS-012. RelayKit API

A Swift module, built for macOS and iPadOS. The Mac app (`ChiakiMacCore`) and the Remote app
link it. Public names (APS-016 writes stubs with these exact signatures; APS-017 fills them):

```swift
public enum RelayKit {
    public static let port: UInt16 = 9310
    public static let protocolVersion: UInt32 = 2
}

public enum VideoCodec: UInt8, Sendable { case h264 = 1, hevc = 2, hevcHDR = 3 }

public struct StreamHello: Sendable, Equatable {
    public var codec: VideoCodec; public var width: UInt32; public var height: UInt32; public var fps: UInt32
}
public struct VideoSample: Sendable {
    public var annexB: Data          // one access unit, Annex B start codes
    public var framesLost: Int32
    public var recovered: Bool
}
public struct AudioFormat: Sendable, Equatable {
    public var channels: UInt8; public var sampleRate: UInt32; public var frameSamples: UInt32  // Opus
}

public struct ControllerButtons: OptionSet, Sendable {   // own bit order, see PROTOCOL.md
    public let rawValue: UInt32
    // south, east, west, north, dpadUp, dpadDown, dpadLeft, dpadRight,
    // leftShoulder, rightShoulder, leftThumb, rightThumb, menu, view, touchpadClick, home
}
public struct ControllerTouch: Sendable, Equatable { public var id: UInt8; public var x: UInt16; public var y: UInt16 } // 0...1919, 0...1079
public struct ControllerMessage: Sendable, Equatable {
    public var buttons: ControllerButtons
    public var leftTrigger: UInt8; public var rightTrigger: UInt8
    public var leftX: Int16; public var leftY: Int16; public var rightX: Int16; public var rightY: Int16  // up is positive
    public var touches: [ControllerTouch]   // 0 to 2
    public var gyro: SIMD3<Float>; public var accel: SIMD3<Float>; public var orientation: SIMD4<Float>
    public init()
}

public enum StopReason: Sendable, Equatable { case user, sleepConsole, error(String) }

public enum RelayMessage: Sendable {
    // Mac to iPad
    case hello(StreamHello), connected, video(VideoSample), audioFormat(AudioFormat), audioPacket(Data)
    case rumble(left: UInt8, right: UInt8), status(String), ended(StopReason)
    // iPad to Mac
    case start, controller(ControllerMessage), requestKeyFrame, stop(sleepConsole: Bool), goHome
}

public struct PeerInfo: Sendable, Equatable, Codable, Identifiable { public var id: UUID; public var name: String }

/// One encrypted, framed connection. Handlers run on the link's own queue.
public final class RelayLink: @unchecked Sendable {
    public var onReady: (@Sendable () -> Void)?
    public var onMessage: (@Sendable (RelayMessage) -> Void)?
    public var onClose: (@Sendable (Error?) -> Void)?
    public var peer: PeerInfo { get }
    public var pendingBytes: Int { get }      // bytes given to send that the network has not taken
    public func send(_ message: RelayMessage)
    public func cancel()
}

/// Mac side.
public final class RelayListener: @unchecked Sendable {
    public init(name: String, store: RelayCredentialStore)
    public var onLink: (@Sendable (RelayLink) -> Void)?   // a paired iPad connected
    public var onPaired: (@Sendable (PeerInfo) -> Void)?
    public var onStateChange: (@Sendable (String) -> Void)?
    public func start() throws
    public func stop()
    public func beginPairing() -> String               // 6 digits, valid 120 s, one use
    public func endPairing()
    public var pairedPeers: [PeerInfo] { get }
    public func forget(_ peer: PeerInfo)
}

/// iPad side.
public enum RelayClient {
    public static func pair(host: String, code: String, deviceName: String,
                            store: RelayCredentialStore) async throws -> PeerInfo   // the Mac
    public static func connect(host: String, mac: PeerInfo, store: RelayCredentialStore) -> RelayLink
}

public protocol RelayCredentialStore: Sendable {
    func ownIdentity() throws -> PeerInfo                  // made once
    func key(for peer: PeerInfo) throws -> Data?           // 32 bytes
    func save(key: Data, for peer: PeerInfo) throws
    func remove(_ peer: PeerInfo) throws
    func peers() throws -> [PeerInfo]
}
public final class KeychainCredentialStore: RelayCredentialStore { public init(service: String) }
public final class MemoryCredentialStore: RelayCredentialStore { public init() }   // tests
```

### APS-013. Wire protocol v2

APS-017 writes the full text in `remote/PROTOCOL.md`. The fixed points:

- TCP, port 9310, no Nagle, keepalive 5 s idle, 2 s interval, 3 probes (as v1).
- Each message: type (1 byte), length (4 bytes, big-endian), payload. Maximum payload 16 MiB.
- All numbers big-endian. Floats as IEEE 754 binary32, big-endian.
- The controller message has its own layout (PROTOCOL.md). It is not the memory of any C struct.
- The Mac sends `hello` before the first `video`. The iPad sends `start` after the link is ready.
- The Mac drops video while `pendingBytes` > 6 MiB, and asks the console for a key frame when it
  sends again (as v1).

### APS-014. Pairing and the encrypted link

- Pairing: the Mac shows a 6-digit code (`beginPairing`). It is valid for 120 s and for one try.
  After 5 wrong codes the Mac ends the pairing window.
- The code is never the long-term key. The pairing connection derives a one-time key from the
  code with an ephemeral key exchange (X25519) mixed in, so a recording of the pairing does not
  give the long-term key. Inside that, the two sides make a random 32-byte key and save it with
  the peer's `PeerInfo`.
- Every later connection: an authenticated key exchange with the stored key (TLS 1.3 PSK with
  ECDHE in `Network.framework`, if the APS-017 spike shows it works on macOS 27 and iPadOS 27;
  otherwise X25519 + HKDF-SHA256 + ChaCha20-Poly1305 from CryptoKit, as PROTOCOL.md defines).
- A connection without a stored key, or with a wrong one, is closed before any stream data.
- Keys live in the Keychain (`KeychainCredentialStore`). Never in `UserDefaults`, never in a log.

### APS-015. Settings keys

- Mac (AGPL app): `settings.relay_server_enabled` stays (Bool, default false). No other new key:
  the paired iPads live in the Keychain, service `com.yangchetseng.tetsu.relay`.
- Remote app: `remote.last_mac` (the `PeerInfo.id` of the last Mac, String) and
  `remote.mac_hosts` (JSON: Mac id to host address). Keychain service `<bundle ID>.relay`.

## 7. Open decisions (the owner decides before Phase 3)

| ID | Question | Options | Recommendation |
|---|---|---|---|
| APS-005 | App name and bundle ID | (a) "Tetsu Remote", `com.yangchetseng.tetsu.remote`; (b) another name | (a). The name must not contain PlayStation, PS5, DualSense or Remote Play. |
| APS-006 | Where does `remote/` live? | (a) a folder in this repository, with its own MIT `LICENSE`; (b) a new repository `jeff999955/tetsu-remote` | (a) now: one build, one relay protocol. Move it out later if needed. |
| APS-007 | How strong must pairing be? | (a) 6-digit code, 120 s, one try, 5 wrong codes end the window (APS-014); (b) a QR code on the Mac with a 128-bit secret, the 6-digit code as a fallback | (a) for 1.0. An attacker must be on the network and active during the 120 s window (APS-025). (b) later. |
| APS-008 | "Play via Mac" in the sideloaded iPad Tetsu | (a) remove it (APS-021); (b) keep it and move it to v2 | (a). The sideloaded app plays direct. One relay client is less to test. |
| APS-009 | Versions | Mac Tetsu 1.1.0 (relay v2). Tetsu Remote 1.0.0 | As stated. Relay v1 is never released, so v2 needs no v1 support. |
| APS-010 | What does Remote 1.0 do? | (a) video, sound, buttons, sticks, triggers, touchpad, motion, rumble; (b) (a) plus DualSense haptics, adaptive triggers and the microphone | (a). (b) needs more protocol work. Plan it after the App Store accepts 1.0. |

## 8. Risks

| ID | Risk | Mitigation |
|---|---|---|
| APS-023 | App Review rejects the app: it needs a Mac, or it streams a third-party console. | Review notes with a demo video and a test setup (APS-022). The Mac app is free. Moonlight is on the App Store with the same kind of design. |
| APS-024 | Someone claims `remote/` is derived from chiaki-ng. | Isolation rule and check (APS-011). Agents for `remote/` never read chiaki code. Git history shows it. |
| APS-025 | An active attacker on the network during the 120 s pairing window guesses the code offline and pairs. | One try per window, the window is short, the owner pairs at home. QR pairing later (APS-007 b). |
| APS-026 | `Network.framework` has no usable TLS 1.3 external-PSK mode. | APS-017 step 1 is a spike. Fallback: CryptoKit handshake (APS-014). |
| APS-027 | Sony objects to the app. | No Sony names or logos in the app name, icon or screenshots. "Works with PS5" only in the description, with a no-affiliation line. |
| APS-028 | The relay adds delay (one more network hop). | The Mac uses Ethernet. The relay does not decode. APS-019 shows the delay in the stats. |

## 9. Merge order and integration checks

1. APS-016 alone (wave 0). Then build: `scripts/build-macos.sh -b build-int-aps`, then
   `scripts/build-ipados.sh -b build-int-aps-ios` (device build, unsigned, compile check only).
2. Wave 1: APS-017, APS-018, APS-019, APS-020, APS-021 in any order. The file sets are disjoint.
   Build and test after each merge. Run `scripts/check-remote-isolation.sh` after each merge.
3. Wave 2: APS-022.
4. Test counts: the base counts of `feature/mac-relay` are measured in Phase 3 and written here.
   Each task report states its added count. RelayKit has its own runner: `N of N RelayKit tests passed`.

## 10. Checks that only the owner can do

1. Mac: turn on Relay in Settings > General. Click **Pair an iPad**. A 6-digit code shows.
2. iPad (Tetsu Remote): add the Mac by its Tailscale address. Type the code. The Mac appears as paired.
3. Stream for 10 minutes over Tailscale away from home: video, sound, buttons, touchpad, motion, rumble.
4. Type a wrong code 5 times. The Mac ends the pairing window.
5. Forget the iPad on the Mac. The iPad cannot connect until it pairs again.
6. Register the bundle ID, make the app in App Store Connect, upload, and submit (APS-022, `SUBMISSION.md`).

## 11. IDs

| ID | Kind | Meaning |
|---|---|---|
| APS-001 | Decision | An App Store iPad app that plays through the Mac relay |
| APS-002 | Decision | MIT and free |
| APS-003 | Decision | Pair once with a code, then an encrypted link with a stored key |
| APS-004 | Decision | The sideloaded iPad Tetsu stays |
| APS-005 – APS-010 | Decision (open) | §7 |
| APS-011 – APS-015 | Contract | §6 |
| APS-016 | Task | Skeleton |
| APS-017 | Task | RelayKit v2 |
| APS-018 | Task | Mac relay host v2 |
| APS-019 | Task | Remote app: stream |
| APS-020 | Task | Remote app: screens and input |
| APS-021 | Task | Remove "Play via Mac" from the sideloaded app |
| APS-022 | Task | App Store packaging |
| APS-023 – APS-028 | Risk | §8 |
