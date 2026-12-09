#if os(macOS)
import AppKit
#endif
import Foundation
import Observation
import SwiftUI
import CChiaki

// The shared protocols and value types of the app (contract CON-205). Wave 1 tasks code against
// these only. A change here is a contract change: the agent stops and reports.

// MARK: - Stream

/// Why a stream ended.
public struct StreamQuitReason: Sendable, Equatable {
	/// The lib/ reason (`ChiakiQuitReason`).
	public var code: ChiakiQuitReason
	/// Extra text from lib/ or the session, if any.
	public var message: String?

	public init(code: ChiakiQuitReason, message: String? = nil) {
		self.code = code
		self.message = message
	}

	/// `chiaki_quit_reason_string(code)`.
	public var description: String {
		String(cString: chiaki_quit_reason_string(code))
	}

	/// `chiaki_quit_reason_is_error(code)`: true for an error, false for an ordinary stop.
	public var isError: Bool {
		chiaki_quit_reason_is_error(code)
	}
}

public enum StreamState: Sendable, Equatable {
	case idle
	case connecting
	case streaming
	case quit(StreamQuitReason)
}

/// Numbers for the stream statistics overlay.
public struct StreamStats: Sendable, Equatable {
	/// Measured video bitrate in Mbit/s.
	public var bitrateMbps: Double
	/// Packet loss as a fraction (0.01 = 1 %).
	public var packetLoss: Double
	/// Frames that lib/ reported as lost.
	public var framesLost: Int
	/// Frames that the renderer dropped.
	public var framesDropped: Int
	public var renderFps: Double
	public var presentLatencyMs: Double
	public var decodeToPresentMs: Double

	public init(bitrateMbps: Double = 0, packetLoss: Double = 0, framesLost: Int = 0, framesDropped: Int = 0,
		renderFps: Double = 0, presentLatencyMs: Double = 0, decodeToPresentMs: Double = 0) {
		self.bitrateMbps = bitrateMbps
		self.packetLoss = packetLoss
		self.framesLost = framesLost
		self.framesDropped = framesDropped
		self.renderFps = renderFps
		self.presentLatencyMs = presentLatencyMs
		self.decodeToPresentMs = decodeToPresentMs
	}
}

/// What a stream needs from the host list (gui/include/streamsession.h
/// `StreamSessionConnectInfo`). Session takes all other values from `SettingsStore`.
public struct StreamConnectInfo: Sendable, Equatable {
	public var target: ChiakiTarget
	/// IP address or host name.
	public var host: String
	public var nickname: String
	/// `RegisteredHost.rpRegistKey`.
	public var registKey: Data
	/// `RegisteredHost.rpKey` (lib/ calls it "morning").
	public var morning: Data
	/// `RegisteredHost.consolePin`, sent if the console asks for the login PIN.
	public var initialLoginPin: String
	public var fullscreen: Bool
	public var zoom: Bool
	public var stretch: Bool
	/// True: `host` is a Mac running the Tetsu relay (iPad, Tetsu 1.1.0). The Mac holds the PS5
	/// session and the pairing; `registKey` and `morning` are empty.
	public var viaRelay = false

	public init(target: ChiakiTarget, host: String, nickname: String, registKey: Data, morning: Data,
		initialLoginPin: String = "", fullscreen: Bool = false, zoom: Bool = false, stretch: Bool = false) {
		self.target = target
		self.host = host
		self.nickname = nickname
		self.registKey = registKey
		self.morning = morning
		self.initialLoginPin = initialLoginPin
		self.fullscreen = fullscreen
		self.zoom = zoom
		self.stretch = stretch
	}

	public init(host: String, registered: RegisteredHost, fullscreen: Bool = false, zoom: Bool = false, stretch: Bool = false) {
		self.init(target: registered.target, host: host, nickname: registered.serverNickname,
			registKey: registered.rpRegistKey, morning: registered.rpKey, initialLoginPin: registered.consolePin,
			fullscreen: fullscreen, zoom: zoom, stretch: stretch)
	}

	public var isPS5: Bool { chiaki_target_is_ps5(target) }

	/// A stream through the Mac relay at `macHost`.
	public static func relay(macHost: String) -> StreamConnectInfo {
		var info = StreamConnectInfo(target: CHIAKI_TARGET_PS5_1, host: macHost, nickname: "PS5 via Mac",
			registKey: Data(), morning: Data())
		info.viaRelay = true
		return info
	}
}

/// A paired console, as host.cpp stores it (`registered_hosts.N.*`).
public struct RegisteredHost: Sendable, Equatable {
	public var target: ChiakiTarget
	public var apSsid: String
	public var apBssid: String
	public var apKey: String
	public var apName: String
	public var serverNickname: String
	/// 6 bytes.
	public var serverMac: Data
	/// 16 bytes (`CHIAKI_SESSION_AUTH_SIZE`).
	public var rpRegistKey: Data
	public var rpKeyType: UInt32
	/// 16 bytes (`morning`).
	public var rpKey: Data
	public var consolePin: String

	public init(target: ChiakiTarget, apSsid: String = "", apBssid: String = "", apKey: String = "", apName: String = "",
		serverNickname: String, serverMac: Data, rpRegistKey: Data, rpKeyType: UInt32 = 0, rpKey: Data, consolePin: String = "") {
		self.target = target
		self.apSsid = apSsid
		self.apBssid = apBssid
		self.apKey = apKey
		self.apName = apName
		self.serverNickname = serverNickname
		self.serverMac = serverMac
		self.rpRegistKey = rpRegistKey
		self.rpKeyType = rpKeyType
		self.rpKey = rpKey
		self.consolePin = consolePin
	}

	public var isPS5: Bool { chiaki_target_is_ps5(target) }
}

/// One line of the host list: a discovered or a manual host.
public struct HostEntry: Sendable, Equatable, Identifiable {
	public enum State: Sendable, Equatable {
		case unknown, ready, standby
	}

	public enum Source: Sendable, Equatable {
		case discovered
		/// `ManualHost.id`
		case manual(id: Int)
	}

	/// Unique in the list: the MAC in hex for discovered hosts, "manual-<id>" for manual hosts.
	public var id: String
	public var source: Source
	public var name: String
	/// IP address or host name.
	public var address: String
	public var state: State
	public var isPS5: Bool
	/// 6 bytes, or empty if not known.
	public var mac: Data
	/// The pairing of this host, if any.
	public var registered: RegisteredHost?
	/// The running app's name (`running_app_name`), if the console reports one.
	public var runningAppName: String?

	public init(id: String, source: Source, name: String, address: String, state: State = .unknown,
		isPS5: Bool, mac: Data = Data(), registered: RegisteredHost? = nil, runningAppName: String? = nil) {
		self.id = id
		self.source = source
		self.name = name
		self.address = address
		self.state = state
		self.isPS5 = isPS5
		self.mac = mac
		self.registered = registered
		self.runningAppName = runningAppName
	}
}

/// DualSense adaptive trigger effects (lib/ `ChiakiTriggerEffectsEvent`).
public struct TriggerEffects: Sendable, Equatable {
	public var typeLeft: UInt8
	public var typeRight: UInt8
	/// 10 bytes.
	public var left: [UInt8]
	/// 10 bytes.
	public var right: [UInt8]

	public init(typeLeft: UInt8, typeRight: UInt8, left: [UInt8], right: [UInt8]) {
		self.typeLeft = typeLeft
		self.typeRight = typeRight
		self.left = left
		self.right = right
	}

	public init(_ event: ChiakiTriggerEffectsEvent) {
		typeLeft = event.type_left
		typeRight = event.type_right
		left = withUnsafeBytes(of: event.left) { Array($0) }
		right = withUnsafeBytes(of: event.right) { Array($0) }
	}
}

// MARK: - Protocols

/// The stream (task TSK-203 implements it; `makeStreamSession` makes it).
@MainActor public protocol StreamSessionControlling: AnyObject, Observable {
	var state: StreamState { get }
	var stats: StreamStats { get }
	var muted: Bool { get set }
	func start(_ info: StreamConnectInfo) throws
	func stop(sleep: Bool)
	func goHome()
	func enterLoginPin(_ pin: String)
	func setControllerState(_ state: ChiakiControllerState)
}

/// Controller feedback from the stream (task TSK-204 implements it).
public protocol ControllerFeedbackSink: AnyObject, Sendable {
	@MainActor func rumble(left: UInt8, right: UInt8)
	@MainActor func triggerEffects(_ effects: TriggerEffects)
	/// Called on a lib/ thread at audio rate. Thread-safe. Copies the samples before return.
	nonisolated func haptics(_ samples: UnsafeBufferPointer<Int16>)
}

/// Controllers, keyboard and mouse (`Backends.makeInput` makes it).
/// On macOS: `Input.Manager`, which wraps the GameController source of task TSK-610 and also
/// conforms to `KeyboardMouseEventHandling`. On iOS: `Input.GameControllerSource` (task TSK-604).
@MainActor public protocol ControllerStateSource: AnyObject {
	var onStateChanged: ((ChiakiControllerState) -> Void)? { get set }
	var feedback: ControllerFeedbackSink { get }
	/// The key shortcut for the stream menu: Command+O or Control+O. No controller combo calls it (DEC-204).
	var streamMenuRequested: (() -> Void)? { get set }
	func setStreaming(_ streaming: Bool, isPS5: Bool)
}

#if os(macOS)
/// The keys and the mouse of the stream view (macOS only: the iPad has no keyboard or mouse
/// input, docs/ipados/README.md §2). `Input.Manager` conforms. The stream view casts the
/// input source to `Input.Manager`, not `as? KeyboardMouseEventHandling` (that run-time cast
/// failed in the app; README §5 CON-605).
@MainActor public protocol KeyboardMouseEventHandling: AnyObject {
	/// Keys and mouse of the stream view. Returns true if the event was used.
	func handle(_ event: NSEvent, in viewSize: CGSize) -> Bool
}
#endif

// MARK: - Sound out and microphone (docs/ipados/README.md, CON-605)

/// The sound out of one stream run. The shape of the SDL output of task TSK-203.
/// `Session.AVAudioOutput` (tasks TSK-605 and TSK-611) on both platforms.
/// `Backends.makeAudioOutput` makes it. The session calls `open` and `close` on the main
/// actor and `push` on lib/'s opus decoder thread, so an implementation is thread-safe.
public protocol AudioOutputBackend: AnyObject, Sendable {
	/// True between a successful `open` and `close`.
	var isOpen: Bool { get }
	/// 0 (silent) to 128 (full; the SDL2 mix maximum that the stored setting uses). Thread-safe.
	func setVolume(_ volume: Int)
	/// Opens the output for interleaved signed 16-bit PCM in the stream's format.
	/// `deviceName` empty means the default device. Returns the name used ("Auto" for the
	/// default device), or nil on failure.
	@discardableResult
	func open(channels: UInt32, rate: UInt32, deviceName: String) -> String?
	/// On the opus decoder's thread. `frames` is the number of sample frames (one sample for
	/// each channel). Calls `echo` with the volume-adjusted bytes (the echo reference of the
	/// microphone) before it returns.
	func push(_ samples: UnsafePointer<Int16>, frames: Int, echo: (UnsafeRawBufferPointer) -> Void)
	/// Stops the output. Safe to call more than once.
	func close()
}

/// The capture device of the microphone. It only delivers PCM: `Session.Microphone` does the
/// speex echo and noise suppression and the opus encoding on both platforms.
/// `Session.AVAudioMicrophoneCapture` (tasks TSK-605 and TSK-611) on both platforms.
/// `Backends.makeMicrophoneCapture` makes it.
public protocol MicrophoneCaptureBackend: AnyObject, Sendable {
	/// True between a successful `open` and `close`.
	var isOpen: Bool { get }
	/// Opens the capture device for interleaved signed 16-bit PCM: `channels` (1 or 2) at
	/// `rate` Hz, about `bufferSize` bytes per callback. `deviceName` empty means the default
	/// device. Starts paused (muted). `capture` runs on the backend's audio thread with the
	/// captured bytes; it copies them before it returns. Returns false on failure.
	func open(rate: UInt32, channels: Int, bufferSize: Int, deviceName: String,
		capture: @escaping @Sendable (UnsafeRawBufferPointer) -> Void) -> Bool
	/// Pauses (true) or resumes (false) the capture.
	func setMuted(_ muted: Bool)
	/// Closes the device and drops `capture`. Safe to call more than once.
	func close()
}

/// Lets the area views act on the app. `AppModel` implements it and puts it in the SwiftUI
/// environment as `\.appNavigator`.
@MainActor public protocol AppNavigating: AnyObject {
	/// Hosts calls it.
	func startStream(_ info: StreamConnectInfo)
	/// Session calls it.
	func endStream(sleep: Bool)
	func openSettings()
	var isStreaming: Bool { get }
	var settings: SettingsStore { get }
	var input: ControllerStateSource { get }
}

private struct AppNavigatorKey: EnvironmentKey {
	static var defaultValue: (any AppNavigating)? { nil }
}

extension EnvironmentValues {
	/// The app (`AppModel`). Nil only in a view that is not under the app's scenes.
	public var appNavigator: (any AppNavigating)? {
		get { self[AppNavigatorKey.self] }
		set { self[AppNavigatorKey.self] = newValue }
	}
}

// MARK: - Backends (docs/ipados/README.md, CON-605)

/// The one place that picks the platform's implementation of the input, the sound out and
/// the microphone capture. Both platforms: GameController and AVAudioEngine. The Mac adds
/// the keyboard and mouse (`Input.Manager`), DualSense output over IOKit HID and Core Audio
/// (task TSK-610) and the device choice of the sound and the microphone (task TSK-611). No SDL (task TSK-612).
public enum Backends {
	/// The controllers (and on macOS the keyboard and mouse).
	@MainActor
	public static func makeInput(settings: SettingsStore) -> any ControllerStateSource {
		#if os(macOS)
		// The Manager runs the D-pad touch mode after it merges the keyboard: not the source
		let controllers = Input.makeMacControllerSource(settings: settings, runsDpadTouch: false)
		return Input.Manager(settings: settings, controllers: controllers)
		#else
		return Input.GameControllerSource(settings: settings)
		#endif
	}

	/// The sound out of one stream run. `bufferSize` is the audio buffer setting in bytes;
	/// `volume` is 0 to 128.
	public static func makeAudioOutput(bufferSize: Int, volume: Int) -> any AudioOutputBackend {
		Session.AVAudioOutput(bufferSize: bufferSize, volume: volume)
	}

	/// The capture device of the microphone of one stream run.
	public static func makeMicrophoneCapture() -> any MicrophoneCaptureBackend {
		Session.AVAudioMicrophoneCapture()
	}
}
