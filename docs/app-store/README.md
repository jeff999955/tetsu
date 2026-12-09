# Plan APS: Tetsu Remote, an App Store iPad app that plays through the Mac relay

Topic code **APS** (App Store). Plan 12 in order. Item IDs follow `docs/PROCESS.md` §2a.
Status: **written down, not started** (owner, 2026-12-09: "another product … jot down what
should be done"). No task agent runs until the owner says go. Task files are written then.
Base for the Mac side: branch `feature/mac-relay` (commit `830c5b38`, relay v1, not merged).

## 1. Why

The owner wants the iPad as the main device, with an app from the App Store. The sideloaded
Tetsu is AGPL, and AGPL conflicts with the App Store terms (OPN-701). A free Apple ID also
signs it for only 7 days.

The Mac relay changes this. The Mac holds the PS5 session with `lib/`. The iPad only receives
standard H.264 or HEVC samples and Opus packets, and sends the controller. An iPad app that only
speaks the relay protocol needs no code from chiaki-ng. Written fresh, it can be MIT and go to
the App Store. This is a separate product with its own repository (APS-006).

## 2. The two products

| | Tetsu (this repository) | Tetsu Remote (new repository) |
|---|---|---|
| Repository | `jeff999955/tetsu` | `jeff999955/tetsu-remote` (APS-006) |
| Licence | AGPL-3.0 | MIT (APS-002) |
| Platforms | Mac, sideloaded iPad | iPad, App Store |
| PS5 session | Yes (`lib/`) | No. Only through a Mac running Tetsu |
| Relay part | The relay **host** (`RelayHost.swift`) | `RelayKit` (protocol, pairing, encryption) and the app |
| How Tetsu gets RelayKit | A git submodule of `tetsu-remote`, pinned (MIT code inside an AGPL app is allowed) | — |

## 3. Owner decisions

| ID | Decision (2026-12-09) |
|---|---|
| APS-001 | Make an App Store iPad app that plays through the Mac relay. |
| APS-002 | MIT and free. |
| APS-003 | Pair once, then an encrypted link with a stored key. |
| APS-004 | The sideloaded iPad Tetsu stays, with direct PS5 play. |
| APS-006 | Tetsu Remote lives in a new repository, `jeff999955/tetsu-remote`. |
| APS-007 | Pairing by **numeric comparison**: the Mac and the iPad each show 6 digits made from the handshake. The user checks that they match and confirms on both. |
| APS-010 | Remote 1.0 scope: video, sound, buttons, sticks, triggers, touchpad, motion, rumble. Haptics, adaptive triggers and the microphone come in 1.1. |

Defaults used until the owner changes them:

| ID | Default |
|---|---|
| APS-005 | Name "Tetsu Remote", bundle ID `com.yangchetseng.tetsu.remote`. No PlayStation, PS5, DualSense or Remote Play in the name or icon. |
| APS-009 | Mac Tetsu 1.1.0 ships relay v2 only. Relay v1 is never released. Tetsu Remote starts at 1.0.0. |

## 4. Open point

| ID | Point | What should be done |
|---|---|---|
| APS-008 | "Play via Mac" in the sideloaded iPad Tetsu (relay v1 client, `RelayClient.swift`, `RelayConnectView.swift`, the relay parts of `StreamSession.swift`). Owner: another product question; write down the advice. | **Remove it** when Tetsu Remote 1.0 ships (APS-021). The sideloaded app plays direct. Keeping it means a second relay client on v2, with pairing, to keep in step. Until then, do not release relay v1: it has no pairing and no encryption (APS-029). |

## 5. Rules for the work (when it starts)

- One task = one agent = one task file. Read `AGENTS.md` first.
- **Isolation (APS-011).** An agent that works in `tetsu-remote` never opens, reads or copies
  a file of this repository. It works only from `tetsu-remote/PROTOCOL.md`, its task file and
  Apple's documentation. `tetsu-remote` builds alone: no `lib/`, no OpenSSL, no CChiaki.
- An agent that works in this repository may read `tetsu-remote` (MIT) but never copies code
  from this repository into `tetsu-remote`.
- Tests: no PS5, no stream, no iOS Simulator (owner rule). RelayKit tests run on the Mac.

## 6. The tasks

The owner creates the repository first: `gh repo create jeff999955/tetsu-remote --public`,
with an MIT `LICENSE` ("Copyright (c) 2026 Yang-Che Tseng").

| ID | Wave | Repository | Task | Owns |
|---|---|---|---|---|
| APS-016 | 0 | tetsu-remote | **Skeleton.** `CMakeLists.txt` (targets `RelayKit` for macOS and iPadOS, `relaykit-tests` for macOS, `TetsuRemote` app for iPadOS 27), stubs with the exact APS-012 signatures, `PROTOCOL.md` outline, `scripts/build.sh`, `scripts/check-isolation.sh`, README. | everything in `tetsu-remote` |
| APS-017 | 0 | tetsu (this) | **Wiring.** Add `tetsu-remote` as the submodule `third-party/tetsu-remote`. Link `RelayKit` into `ChiakiMacCore`. Keep relay v1 (`RelayProtocol.swift`) so the app still builds. | `.gitmodules`, `third-party/tetsu-remote`, `macos/CMakeLists.txt` |
| APS-018 | 1 | tetsu-remote | **RelayKit v2.** Messages (APS-013), pairing with numeric comparison and the encrypted link (APS-014), Keychain store. Step 1 is a spike: can `Network.framework` do TLS 1.3 with an external PSK and ECDHE on macOS 27 and iPadOS 27? Tests: framing, every message round trip, the controller layout, pairing (match, mismatch, timeout, 5 failures), a wrong key closes the link, a forgotten peer cannot connect. | `RelayKit/**`, `PROTOCOL.md` |
| APS-019 | 1 | tetsu (this) | **Mac relay host v2.** Move `RelayHost.swift` from `Relay.Link` to `RelayKit.RelayListener` and `RelayLink`. Map `ControllerMessage` to `ChiakiControllerState` in a new file `RelayControllerMap.swift`. Settings > General: Relay on/off, **Pair an iPad** (shows the 6 digits and Confirm), the list of paired iPads with **Forget**. Send the AGPL source URL and `TetsuSourceCommit` in `hello` (APS-030). Tests for the controller map and the host state. | `RelayHost.swift`, `RelayControllerMap.swift` (new), `GeneralTab.swift`, `SettingsStore+Relay.swift`, `macos/Tests/Session/RelayHostTests.swift` (new) |
| APS-020 | 1 | tetsu-remote | **Remote: stream.** VideoToolbox decode of the Annex B samples into an `AVSampleBufferDisplayLayer` (HDR for `hevcHDR`). Opus decode with `AVAudioConverter`, play with `AVAudioEngine`. Ask for a key frame on a decode error, at most once a second. Stats overlay: fps, bitrate, frames lost, the Mac link's round-trip time. | `App/Stream/**` |
| APS-021 | 1 | tetsu-remote | **Remote: screens and input.** Mac list, add a Mac by address (Tailscale or LAN), pairing screen (6 digits, Confirm), stream screen, settings, About (MIT licence, and the Mac's AGPL source link and commit from `hello`, APS-030). GameController to `ControllerMessage`, 250 Hz at most, only on change. Rumble to the controller. | `App/Shell/**`, `App/Input/**`, `App/Resources/**` |
| APS-022 | 2 | tetsu-remote | **App Store packaging.** Icon, `Info.plist` (`NSLocalNetworkUsageDescription`, game controller keys), `PrivacyInfo.xcprivacy` (no data collected), `scripts/release.sh` (archive and export for the App Store), `SUBMISSION.md` (name, description with "Works with PS5" and the no-affiliation line, screenshots list, review notes, demo video plan). | `App/Assets/**`, `App/Info.plist`, `App/PrivacyInfo.xcprivacy`, `scripts/release.sh`, `SUBMISSION.md` |
| APS-031 | 2 | tetsu (this) | **Remove relay v1** (APS-008 advice). Delete `RelayProtocol.swift`, `RelayClient.swift`, `RelayConnectView.swift` and the relay parts of `StreamSession.swift`, `HostsRootView.swift`, `Contracts.swift`. Runs after APS-019 (nothing uses v1 then). | those files |

APS-016 and APS-017 run in parallel (different repositories). Wave 1 tasks run in parallel:
their file sets are disjoint, and wave 0 gives every one of them a building base.

## 7. Interface contract

### APS-011. Isolation

- `tetsu-remote` imports only Apple frameworks and its own modules.
- `scripts/check-isolation.sh` fails (exit 1) if any file contains `CChiaki`, `ChiakiMacCore`,
  `chiaki` (any case), or if the build names a path outside the repository.
- Each Swift file starts with `// SPDX-License-Identifier: MIT`.

### APS-012. RelayKit API

APS-016 writes stubs with these exact signatures. APS-018 fills them.

```swift
public enum RelayKit {
    public static let port: UInt16 = 9310
    public static let protocolVersion: UInt32 = 2
}

public enum VideoCodec: UInt8, Sendable { case h264 = 1, hevc = 2, hevcHDR = 3 }

public struct StreamHello: Sendable, Equatable {
    public var codec: VideoCodec; public var width: UInt32; public var height: UInt32; public var fps: UInt32
    public var hostSourceURL: String; public var hostSourceCommit: String     // APS-030
}
public struct VideoSample: Sendable { public var annexB: Data; public var framesLost: Int32; public var recovered: Bool }
public struct AudioFormat: Sendable, Equatable { public var channels: UInt8; public var sampleRate: UInt32; public var frameSamples: UInt32 }

public struct ControllerButtons: OptionSet, Sendable {
    public let rawValue: UInt32
    // south, east, west, north, dpadUp, dpadDown, dpadLeft, dpadRight, leftShoulder,
    // rightShoulder, leftThumb, rightThumb, menu, view, touchpadClick, home (bits 0 to 15)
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

public final class RelayLink: @unchecked Sendable {        // handlers run on the link's queue
    public var onReady: (@Sendable () -> Void)?
    public var onMessage: (@Sendable (RelayMessage) -> Void)?
    public var onClose: (@Sendable (Error?) -> Void)?
    public var peer: PeerInfo { get }
    public var pendingBytes: Int { get }
    public func send(_ message: RelayMessage)
    public func cancel()
}

public struct PairingPrompt: Sendable { public var peer: PeerInfo; public var digits: String  // 6 digits
    public let confirm: @Sendable (Bool) -> Void }

public final class RelayListener: @unchecked Sendable {    // Mac
    public init(name: String, store: RelayCredentialStore)
    public var onLink: (@Sendable (RelayLink) -> Void)?
    public var onPairingPrompt: (@Sendable (PairingPrompt) -> Void)?
    public var onPaired: (@Sendable (PeerInfo) -> Void)?
    public var onStateChange: (@Sendable (String) -> Void)?
    public func start() throws
    public func stop()
    public func openPairingWindow()          // 120 s
    public func closePairingWindow()
    public var pairedPeers: [PeerInfo] { get }
    public func forget(_ peer: PeerInfo)
}

public enum RelayClient {                                  // iPad
    public static func pair(host: String, deviceName: String, store: RelayCredentialStore,
                            prompt: @escaping @Sendable (PairingPrompt) -> Void) async throws -> PeerInfo
    public static func connect(host: String, mac: PeerInfo, store: RelayCredentialStore) -> RelayLink
}

public protocol RelayCredentialStore: Sendable {
    func ownIdentity() throws -> PeerInfo
    func key(for peer: PeerInfo) throws -> Data?            // 32 bytes
    func save(key: Data, for peer: PeerInfo) throws
    func remove(_ peer: PeerInfo) throws
    func peers() throws -> [PeerInfo]
}
public final class KeychainCredentialStore: RelayCredentialStore { public init(service: String) }
public final class MemoryCredentialStore: RelayCredentialStore { public init() }
```

### APS-013. Wire protocol v2

APS-018 writes the full text in `PROTOCOL.md`. Fixed points:

- TCP port 9310. No Nagle. Keepalive: 5 s idle, 2 s interval, 3 probes.
- Each message: type (1 byte), length (4 bytes, big-endian), payload. Maximum payload 16 MiB.
- All numbers big-endian. Floats as IEEE 754 binary32, big-endian.
- The controller message has its own layout in `PROTOCOL.md`. It is not the memory of a C struct.
- The Mac sends `hello` before the first `video`. The iPad sends `start` when the link is ready.
- The Mac drops video while `pendingBytes` > 6 MiB, and asks the console for a key frame when it
  sends again.

### APS-014. Pairing and the encrypted link

- **Pairing window.** The Mac opens it with **Pair an iPad** for 120 s. Outside the window the
  Mac refuses every peer without a stored key.
- **Handshake.** Ephemeral X25519 on both sides. The iPad first sends a commitment (a hash of its
  public key and a random nonce), then the keys and nonces are exchanged. This stops a man in the
  middle from choosing keys that give the same digits.
- **Digits.** Both sides derive 6 digits from the shared secret and the whole transcript (HKDF-SHA256).
  Both screens show them. Both users confirm. If either side declines or 60 s pass, the pairing fails.
- **Long-term key.** After both confirm, the Mac makes a random 32-byte key and sends it
  encrypted with the handshake key. Both save it with the peer's `PeerInfo`.
- **Every later connection.** An authenticated key exchange with the stored key and fresh
  ECDHE: TLS 1.3 PSK with ECDHE in `Network.framework` if the APS-018 spike shows it works;
  otherwise X25519 + HKDF-SHA256 + ChaCha20-Poly1305 from CryptoKit, as `PROTOCOL.md` defines.
- A wrong or missing key closes the connection before any stream data.
- Keys are in the Keychain. Never in `UserDefaults`, never in a log.

### APS-015. Settings keys

- Tetsu (Mac): `settings.relay_server_enabled` stays (Bool, default false). The paired iPads are
  in the Keychain, service `com.yangchetseng.tetsu.relay`. No other new key.
- Tetsu Remote: `remote.last_mac` (a `PeerInfo.id`), `remote.mac_hosts` (JSON: Mac id to address).
  Keychain service `com.yangchetseng.tetsu.remote.relay`.

### APS-030. AGPL source offer

The Mac app is AGPL, and the iPad user interacts with it over the network (AGPL §13). So the
Mac sends its source URL (`https://github.com/jeff999955/tetsu`) and its `TetsuSourceCommit`
in `hello`. Tetsu Remote shows both in About, with the text "The Mac app is AGPL-3.0. Its source: …".

## 8. Risks

| ID | Risk | Mitigation |
|---|---|---|
| APS-023 | App Review rejects the app: it needs a Mac, or it streams a third-party console. | Review notes with a demo video (APS-022). The Mac app is free. Moonlight is on the App Store with the same kind of design. |
| APS-024 | Someone claims Tetsu Remote is derived from chiaki-ng. | A separate repository, the isolation rule and check (APS-011). Its history shows that it never contained chiaki code. |
| APS-025 | A user confirms without checking the digits. | The digits are large on both screens. The pairing window is short and opens only by hand. |
| APS-026 | `Network.framework` has no usable TLS 1.3 external-PSK mode. | Spike in APS-018 step 1. Fallback: the CryptoKit handshake (APS-014). |
| APS-027 | Sony objects. | No Sony names or logos in the name, icon or screenshots. "Works with PS5" only in the description, with a no-affiliation line. |
| APS-028 | The relay adds delay (one more hop). | The Mac uses Ethernet. The Mac does not decode. The stats show the Mac link's round-trip time. |
| APS-029 | Relay v1 (`feature/mac-relay`) has no pairing and no encryption. Anyone who reaches TCP 9310 can wake the PS5, see the stream and send input. | Never release v1. Merge the relay only with APS-019 (v2). Keep the toggle off when not testing. |

## 9. Checks that only the owner can do

1. Create `jeff999955/tetsu-remote` (§6). Register the bundle ID in the developer account.
2. Mac: turn on Relay, click **Pair an iPad**. iPad: add the Mac by its Tailscale address.
   Both show the same 6 digits. Confirm on both.
3. Stream for 10 minutes over Tailscale, away from home: video, sound, buttons, touchpad, motion, rumble.
4. Decline the digits on one side. The pairing fails. Pair again: it works.
5. Forget the iPad on the Mac. The iPad cannot connect until it pairs again.
6. Make the app in App Store Connect, upload, and submit (`SUBMISSION.md`).

## 10. IDs

| ID | Kind | Meaning |
|---|---|---|
| APS-001 – APS-004, APS-006, APS-007, APS-010 | Decision | §3 |
| APS-005, APS-009 | Decision (default) | §3 |
| APS-008 | Open point | "Play via Mac" in the sideloaded app: remove (§4) |
| APS-011 – APS-015, APS-030 | Contract | §7 |
| APS-016 | Task | tetsu-remote skeleton |
| APS-017 | Task | Tetsu: submodule and RelayKit wiring |
| APS-018 | Task | RelayKit v2 |
| APS-019 | Task | Mac relay host v2 |
| APS-020 | Task | Remote: stream |
| APS-021 | Task | Remote: screens and input |
| APS-022 | Task | App Store packaging |
| APS-023 – APS-029 | Risk | §8 |
| APS-031 | Task | Tetsu: remove relay v1 |
