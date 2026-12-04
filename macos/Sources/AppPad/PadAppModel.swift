import Observation
import SwiftUI
import ChiakiMacCore

/// The iPad app's state: the settings, the stream session and the input. It implements
/// `AppNavigating` for the shared views (contract C5). Task K's stub; task H fills it.
@Observable
@MainActor
final class PadAppModel: AppNavigating {
	let settings: SettingsStore
	let session: any StreamSessionControlling
	let input: any ControllerStateSource

	init() {
		LibInfo.initialize()
		// C7: the app's own UserDefaults.standard (com.chiaki.ChiakiPad), the Mac's key names,
		// no legacy import
		settings = SettingsStore(suiteName: Bundle.main.bundleIdentifier ?? "com.chiaki.ChiakiPad")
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

	func openSettings() {
		AppLog.app.error("PadAppModel.openSettings: not implemented")
		FileHandle.standardError.write(Data("[ChiakiPad] [E] openSettings: not implemented\n".utf8))
	}
}
