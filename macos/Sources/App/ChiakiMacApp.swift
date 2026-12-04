import AppKit
import SwiftUI
import ChiakiMacCore

@main
struct ChiakiMacApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
	@State private var model = AppModel()

	var body: some Scene {
		WindowGroup("ChiakiMac") {
			RootView(model: model)
				.environment(\.appNavigator, model)
				.onAppear {
					appDelegate.model = model
				}
		}
		Settings {
			SettingsRootView()
				.environment(\.appNavigator, model)
		}
	}
}

final class AppDelegate: NSObject, NSApplicationDelegate {
	@MainActor var model: AppModel?

	func applicationWillTerminate(_ notification: Notification) {
		MainActor.assumeIsolated {
			model?.shutdown()
		}
	}
}
