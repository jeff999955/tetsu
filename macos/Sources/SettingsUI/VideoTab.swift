// The "Video" tab of SettingsDialog.qml.

import SwiftUI

extension SettingsUI {
	struct VideoTab: View {
		@Bindable var settings: SettingsStore
		@State private var showMetal = false

		// No window mode picker: the stream starts in a normal window (DEC-214).
		// No video pipeline picker: task TSK-408 removed the switch; VideoToolbox + Metal is the only path.
		var body: some View {
			Form {
				#if os(macOS)
				Section {
					Row("Toggle Fullscreen on Double-click:", default: "(Unchecked)") {
						Toggle("", isOn: $settings.fullscreenDoubleClick)
					}
					Row("Hide Cursor during Stream", default: "(Checked)") {
						Toggle("", isOn: $settings.hideCursor)
					}
					Row("Vertical Sync:", default: "(Unchecked)") {
						Toggle("", isOn: $settings.vSyncEnabled)
					}
				}
				#endif
				Section {
					Row("Metal Renderer Settings") {
						Button("Open") { showMetal = true }
					}
				}
			}
			.formStyle(.grouped)
			.sheet(isPresented: $showMetal) {
				SheetFrame(title: "Metal Renderer Settings", isPresented: $showMetal) {
					MetalSettingsView(settings: settings)
				}
			}
		}
	}

	/// A sheet with a title bar and a Close button, for the sub-screens.
	struct SheetFrame<Content: View>: View {
		let title: String
		@Binding var isPresented: Bool
		@ViewBuilder let content: () -> Content

		var body: some View {
			VStack(spacing: 0) {
				HStack {
					Text(title).font(.headline)
					Spacer()
					Button("Close") { isPresented = false }
						.keyboardShortcut(.cancelAction)
				}
				.padding(12)
				Divider()
				content()
			}
			.frame(minWidth: 720, idealWidth: 780, minHeight: 560, idealHeight: 640)
		}
	}
}
