import SwiftUI
import ChiakiMacCore

/// Root navigation of the iPad app: the host list when idle, the stream while a stream runs,
/// and the settings sheet over both.
struct PadRootView: View {
	@Bindable var model: PadAppModel

	var body: some View {
		Group {
			if model.isStreaming {
				StreamRootView()
			} else {
				// The host list's toolbar (Add Manual Host, Settings) needs a navigation bar on iOS
				NavigationStack {
					HostsRootView()
				}
			}
		}
		.sheet(isPresented: $model.showSettings) {
			NavigationStack {
				SettingsRootView()
					.navigationTitle("Settings")
					.navigationBarTitleDisplayMode(.inline)
					.toolbar {
						ToolbarItem(placement: .confirmationAction) {
							Button("Done") { model.showSettings = false }
						}
					}
			}
			.environment(\.appNavigator, model)
			.presentationSizing(.page)
		}
	}
}
