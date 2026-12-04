import AppKit
import Observation
import SwiftUI
import ChiakiMacCore

/// The app's state. It owns the settings, the stream session and the input, and implements
/// `AppNavigating` for the area views (contract C5).
@Observable
@MainActor
final class AppModel: AppNavigating {
	let settings: SettingsStore
	let session: any StreamSessionControlling
	let input: any ControllerStateSource
	let sdl: SDLRuntime

	/// Set by the root view: SwiftUI's action that opens the Settings scene.
	@ObservationIgnored var openSettingsAction: OpenSettingsAction?

	init(environment: [String: String] = ProcessInfo.processInfo.environment) {
		LibInfo.initialize()

		let settings = SettingsStore.fromEnvironment(environment)
		if let suite = SettingsStore.suiteOverride(environment) {
			// A test domain: never copy the owner's real settings of the old app (pairing keys, PSN
			// account ID) into it.
			AppLog.app.notice("Settings domain \(suite, privacy: .public) from \(SettingsStore.suiteEnvironmentVariable, privacy: .public); the legacy settings import is skipped")
		} else if !settings.importedLegacySettings {
			settings.importLegacySettings()
		}
		settings.initializePlaceboDefaultsIfNeeded()
		self.settings = settings

		sdl = SDLRuntime.shared
		sdl.start(allowJoystickBackgroundEvents: settings.allowJoystickBackgroundEvents)

		let input = makeInput(settings: settings, sdl: sdl)
		self.input = input
		session = makeStreamSession(settings: settings, input: input)
	}

	var isStreaming: Bool {
		switch session.state {
		case .connecting, .streaming: true
		case .idle, .quit: false
		}
	}

	func startStream(_ info: StreamConnectInfo) {
		do {
			try session.start(info)
			input.setStreaming(true, isPS5: info.isPS5)
		} catch {
			AppLog.app.error("Stream start failed: \(String(describing: error), privacy: .public)")
		}
	}

	func endStream(sleep: Bool) {
		session.stop(sleep: sleep)
		input.setStreaming(false, isPS5: false)
	}

	func openSettings() {
		openSettingsAction?()
	}

	func shutdown() {
		if isStreaming {
			session.stop(sleep: false)
		}
		// Stop the controller output (rumble, triggers, haptics) before SDL closes (D3)
		input.setStreaming(false, isPS5: false)
		sdl.stop()
	}
}
