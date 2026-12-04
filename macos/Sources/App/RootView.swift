import SwiftUI
import ChiakiMacCore

/// Root navigation: the host list when idle, the stream while a stream runs.
struct RootView: View {
	let model: AppModel
	@Environment(\.openSettings) private var openSettings

	var body: some View {
		Group {
			if model.isStreaming {
				StreamRootView()
			} else {
				HostsRootView()
			}
		}
		.frame(minWidth: 640, minHeight: 400)
		.onAppear {
			model.openSettingsAction = openSettings
		}
	}
}
