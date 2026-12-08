import SwiftUI
import UIKit
import ChiakiMacCore

/// Tetsu.app on the iPad (target ChiakiPad; docs/ipados/README.md, contract CON-603): the hosts view, the stream and the
/// settings sheet. Landscape only.
@main
struct ChiakiPadApp: App {
	@UIApplicationDelegateAdaptor(PadAppDelegate.self) private var appDelegate
	@State private var model = PadAppModel()

	var body: some Scene {
		WindowGroup {
			PadRootView(model: model)
				.environment(\.appNavigator, model)
				.task { LocalNetworkPrompt.trigger() }
		}
	}
}

/// Landscape only (CON-603). The Info.plist lists the same orientations; this also holds when
/// iPadOS treats the app as resizable.
final class PadAppDelegate: NSObject, UIApplicationDelegate {
	func application(_ application: UIApplication,
		supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
		.landscape
	}
}
