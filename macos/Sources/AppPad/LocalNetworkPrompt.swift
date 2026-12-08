import ChiakiMacCore
import Foundation
import Network

/// Makes iPadOS show the Local Network prompt when Tetsu starts.
///
/// Discovery sends UDP broadcasts. iPadOS does not show the prompt for them, so before this the
/// prompt came only at the first connect. A short Bonjour browse is the documented way to show
/// it (Apple TN3179). The service type must be in `NSBonjourServices` (ipados/Info.plist.in).
/// The browse finds nothing and stops after a few seconds.
@MainActor
enum LocalNetworkPrompt {
	static let serviceType = "_tetsu._tcp"
	private static var browser: NWBrowser?

	static func trigger() {
		guard browser == nil else { return }
		let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: NWParameters())
		browser.stateUpdateHandler = { state in
			if case .failed(let error) = state {
				AppLog.app.error("Local network prompt: browse failed: \(error.localizedDescription, privacy: .public)")
			}
		}
		browser.start(queue: .main)
		self.browser = browser
		Task { @MainActor in
			try? await Task.sleep(for: .seconds(5))
			self.browser?.cancel()
			self.browser = nil
		}
	}
}
