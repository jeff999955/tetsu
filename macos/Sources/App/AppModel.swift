import AppKit
import Observation
import SwiftUI
import ChiakiMacCore

/// The app's state. It owns the settings, the stream session and the input, and implements
/// `AppNavigating` for the area views (contract CON-205).
@Observable
@MainActor
final class AppModel: AppNavigating {
	let settings: SettingsStore
	let session: any StreamSessionControlling
	let input: any ControllerStateSource

	/// Set by the root view: SwiftUI's action that opens the Settings scene.
	@ObservationIgnored var openSettingsAction: OpenSettingsAction?

	init(environment: [String: String] = ProcessInfo.processInfo.environment) {
		LibInfo.initialize()

		let settings = SettingsStore.fromEnvironment(environment)
		if let suite = SettingsStore.suiteOverride(environment) {
			// A test domain: never copy the owner's real settings of the old apps (pairing keys, PSN
			// account ID) into it.
			AppLog.app.notice("Settings domain \(suite, privacy: .public) from \(SettingsStore.suiteEnvironmentVariable, privacy: .public); the settings copy and the legacy settings import are skipped")
		} else {
			// First ChiakiMac's domain (DEC-706), then the Qt app's domains. The copy brings
			// imported_from_qt along, so the Qt import runs only if there was no ChiakiMac domain.
			settings.copyPreviousDomain()
			if !settings.importedLegacySettings {
				settings.importLegacySettings()
			}
		}
		self.settings = settings

		// Start the Core Audio device lists now, so that they are current from the start
		_ = AudioDevices.shared

		let input = Backends.makeInput(settings: settings)
		self.input = input
		session = makeStreamSession(settings: settings, input: input)

		// Tetsu 1.1.0: relay the PS5 stream to the iPad if Settings > General turns it on
		Relay.Server.shared.configure(settings: settings)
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
		Relay.Server.shared.shutdown()
		if isStreaming {
			session.stop(sleep: false)
		}
		// Stop the controller output (rumble, triggers, haptics) before the app quits (DEC-203)
		input.setStreaming(false, isPS5: false)
	}
}
