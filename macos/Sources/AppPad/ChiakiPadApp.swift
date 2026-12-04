import SwiftUI
import ChiakiMacCore

/// ChiakiPad.app (docs/ipados/README.md, contract C3). Task K's stub: it shows the existing
/// hosts view. Task H fills the iPad flows (settings, stream, profile import).
@main
struct ChiakiPadApp: App {
	@State private var model = PadAppModel()

	var body: some Scene {
		WindowGroup {
			PadRootView(model: model)
				.environment(\.appNavigator, model)
		}
	}
}
