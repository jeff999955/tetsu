// The "General" tab of SettingsDialog.qml.

#if os(macOS)
import AppKit
#endif
import SwiftUI

extension SettingsUI {
	struct GeneralTab: View {
		@Bindable var settings: SettingsStore

		var body: some View {
			Form {
				Section {
					Row("Action On Disconnect:", default: "(Ask)") {
						Picker("", selection: $settings.disconnectAction) {
							Text("Do Nothing").tag(SettingsStore.DisconnectAction.alwaysNothing)
							Text("Enter Sleep Mode").tag(SettingsStore.DisconnectAction.alwaysSleep)
							Text("Ask").tag(SettingsStore.DisconnectAction.ask)
						}
					}
					Row("Action On Suspend:", default: "(Do Nothing)") {
						Picker("", selection: $settings.suspendAction) {
							Text("Do Nothing").tag(SettingsStore.SuspendAction.nothing)
							Text("Enter Sleep Mode").tag(SettingsStore.SuspendAction.sleep)
						}
					}
					Row("Audio/Video:", default: "(Audio and Video Enabled)") {
						Picker("", selection: $settings.audioVideoDisabled) {
							ForEach(Array(SettingsUI.audioVideoChoices.enumerated()), id: \.offset) { index, name in
								Text(name).tag(index)
							}
						}
					}
					Row("Log Directory:", help: "The folder of the session log files.") {
						Text(SettingsStore.logDirectory.path)
							.lineLimit(1)
							.truncationMode(.middle)
							.textSelection(.enabled)
						Button("Open") { LogDirectory.open() }
					}
				}
				Section {
					Row("Streamer Mode (Hides Info)", default: "(Unchecked)") {
						Toggle("", isOn: $settings.streamerMode)
					}
				}
				#if os(macOS)
				Section {
					Row("Relay to iPad (port \(Relay.port))", default: "(Unchecked)",
						help: "The iPad plays through this Mac: the Mac connects to the paired PS5 and forwards the stream without decoding it. On the iPad, use Play via Mac with this Mac's VPN address (for example its Tailscale IP).") {
						Toggle("", isOn: Binding(
							get: { settings.relayServerEnabled },
							set: { on in
								settings.relayServerEnabled = on
								Relay.Server.shared.setEnabled(on)
							}))
					}
					Row("Relay Status:") {
						Text(Relay.Server.shared.status)
							.lineLimit(2)
							.textSelection(.enabled)
					}
				}
				#endif
			}
			.formStyle(.grouped)
		}
	}

	/// The choices of "Audio/Video:"; the stored value is the index.
	static let audioVideoChoices = [
		"Audio and Video Enabled", "Audio Disabled", "Video Disabled", "Audio and Video Disabled",
	]

	/// The folder of the log files (`SettingsStore.logDirectory`).
	enum LogDirectory {
		/// Opens the folder in Finder. Makes it first if it does not exist (as `mkpath` does in Qt).
		@MainActor
		static func open() {
			let url = SettingsStore.logDirectory
			try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
			#if os(macOS)
			NSWorkspace.shared.open(url)
			#endif
		}
	}
}
