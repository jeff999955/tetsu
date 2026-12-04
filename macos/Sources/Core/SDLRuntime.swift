import Foundation
import Observation
import CChiaki

/// The only code that calls `SDL_Init` and `SDL_Quit`, and the only SDL event pump
/// (contract C7).
///
/// - `start()` sets the hints of the Qt app and starts the GAMECONTROLLER, JOYSTICK, AUDIO and
///   SENSOR subsystems once.
/// - The pump runs on the main actor. It sends controller, joystick and sensor events to
///   `controllerEventHandler`, which Input registers.
/// - It lists the audio devices for Session and SettingsUI.
///
/// Session and Input open their own devices (`SDL_OpenAudioDevice`,
/// `SDL_GameControllerOpen`). They never init, quit or pump SDL.
@Observable
@MainActor
public final class SDLRuntime {
	public static let shared = SDLRuntime()

	/// The Qt app's controller poll interval (controllermanager.cpp UPDATE_INTERVAL_MS).
	public static let pumpInterval: TimeInterval = 0.005

	public private(set) var isStarted = false
	public private(set) var audioOutputDevices: [String] = []
	public private(set) var audioInputDevices: [String] = []

	/// Receives every controller, joystick and sensor event (Input registers it).
	@ObservationIgnored public var controllerEventHandler: ((SDL_Event) -> Void)?
	/// Called after an audio device appeared or went away (the lists are already updated).
	@ObservationIgnored public var audioDevicesChanged: (() -> Void)?

	@ObservationIgnored private var timer: Timer?

	private init() {}

	/// Starts SDL once. Later calls do nothing. Returns false if `SDL_Init` failed.
	@discardableResult
	public func start(allowJoystickBackgroundEvents: Bool = true) -> Bool {
		if isStarted { return true }
		SDL_SetMainReady()
		// SDL's own SIGINT/SIGTERM handlers turn the signals into SDL_QUIT events. AppKit owns
		// the app's life, so keep the default signal behaviour: SIGTERM ends the app.
		SDL_SetHint(SDL_HINT_NO_SIGNAL_HANDLERS, "1")
		SDL_SetHint(SDL_HINT_APP_NAME, "ChiakiMac")
		SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_PS4_RUMBLE, "1")
		SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_PS5_RUMBLE, "1")
		SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, allowJoystickBackgroundEvents ? "1" : "0")
		SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_STEAMDECK, "0")
		let flags = UInt32(SDL_INIT_GAMECONTROLLER | SDL_INIT_JOYSTICK | SDL_INIT_AUDIO | SDL_INIT_SENSOR)
		guard SDL_Init(flags) == 0 else {
			AppLog.app.error("SDL_Init failed: \(String(cString: SDL_GetError()), privacy: .public)")
			return false
		}
		isStarted = true
		refreshAudioDevices()
		let timer = Timer(timeInterval: Self.pumpInterval, repeats: true) { _ in
			MainActor.assumeIsolated {
				SDLRuntime.shared.pump()
			}
		}
		RunLoop.main.add(timer, forMode: .common)
		self.timer = timer
		return true
	}

	/// Stops the pump and quits SDL. Call it once, when the app ends.
	public func stop() {
		guard isStarted else { return }
		timer?.invalidate()
		timer = nil
		SDL_Quit()
		isStarted = false
	}

	/// Handles all queued SDL events.
	public func pump() {
		guard isStarted else { return }
		var event = SDL_Event()
		while SDL_PollEvent(&event) != 0 {
			switch SDL_EventType(rawValue: event.type) {
			case SDL_AUDIODEVICEADDED, SDL_AUDIODEVICEREMOVED:
				refreshAudioDevices()
				audioDevicesChanged?()
			case SDL_QUIT:
				break // the app quits through AppKit, not SDL
			default:
				if Self.isControllerEvent(event.type) {
					controllerEventHandler?(event)
				}
			}
		}
	}

	/// Reads the device names again.
	public func refreshAudioDevices() {
		guard isStarted else { return }
		audioOutputDevices = Self.deviceNames(capture: false)
		audioInputDevices = Self.deviceNames(capture: true)
	}

	private static func deviceNames(capture: Bool) -> [String] {
		let iscapture: Int32 = capture ? 1 : 0
		let count = SDL_GetNumAudioDevices(iscapture)
		guard count > 0 else { return [] }
		return (0..<count).compactMap { i in
			SDL_GetAudioDeviceName(i, iscapture).map { String(cString: $0) }
		}
	}

	nonisolated static func isControllerEvent(_ type: UInt32) -> Bool {
		(type >= SDL_JOYAXISMOTION.rawValue && type < SDL_FINGERDOWN.rawValue)
			|| type == SDL_SENSORUPDATE.rawValue
	}
}
