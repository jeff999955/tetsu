// The "Video" tab of SettingsDialog.qml.

import SwiftUI
import CChiaki

extension SettingsUI {
	struct VideoTab: View {
		@Bindable var settings: SettingsStore
		@State private var showMetal = false

		// No window mode picker: the stream starts in a normal window (D14).
		// No video pipeline picker: task X removed the switch; VideoToolbox + Metal is the only path.
		var body: some View {
			Form {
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

	/// The hardware decoder choices (QmlSettings::availableDecoders).
	enum Decoders {
		/// `SettingsStore.availableDecoders`.
		static var available: [String] { SettingsStore.availableDecoders }

		static func selection(for stored: String) -> String {
			available.contains(stored) ? stored : available[0]
		}

		static func storedValue(for selection: String) -> String {
			selection == available[0] ? "" : selection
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
