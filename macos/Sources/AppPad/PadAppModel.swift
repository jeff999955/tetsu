import Observation
import SwiftUI
import ChiakiMacCore

/// The iPad app's state: the settings, the stream session and the input. It implements
/// `AppNavigating` for the shared views (contract CON-205).
@Observable
@MainActor
final class PadAppModel: AppNavigating {
	let settings: SettingsStore
	let session: any StreamSessionControlling
	let input: any ControllerStateSource

	init() {
		LibInfo.initialize()
		// CON-607 and CON-705: the app's own UserDefaults.standard (com.yangchetseng.tetsu), the Mac's key names,
		// no legacy import
		settings = SettingsStore(suiteName: Bundle.main.bundleIdentifier ?? "com.yangchetseng.tetsu")
		let input = Backends.makeInput(settings: settings)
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

	/// True while the settings sheet shows.
	var showSettings = false

	/// The settings tabs in a sheet (PadRootView), from the host list or the stream menu.
	func openSettings() {
		showSettings = true
	}
}
