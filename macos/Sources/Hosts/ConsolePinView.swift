// The console PIN sheet (ConsolePinDialog.qml) and the hidden hosts list.

import SwiftUI

extension Hosts {
	/// True for a console PIN: exactly 4 digits (ConsolePinDialog.qml validator `[0-9]{4}`).
	static func isValidConsolePin(_ pin: String) -> Bool {
		pin.count == 4 && pin.allSatisfy { $0.isASCII && $0.isNumber }
	}

	/// Sets the console PIN of a registered host (`QmlBackend::setConsolePin`).
	struct ConsolePinView: View {
		let streamerMode: Bool
		let onSet: (String) -> Void

		@Environment(\.dismiss) private var dismiss
		@State private var pin = ""

		var body: some View {
			VStack(alignment: .leading, spacing: 16) {
				Text("Set console pin")
					.font(.title2.bold())
				HStack {
					Text("Remote Play PIN (4 digits):")
					SecretField(text: $pin, secret: streamerMode, prompt: "1234")
						.frame(width: 160)
				}
				HStack {
					Spacer()
					Button("Cancel", role: .cancel) { dismiss() }
						.keyboardShortcut(.cancelAction)
					Button("Set") {
						onSet(pin.trimmingCharacters(in: .whitespaces))
						dismiss()
					}
					.keyboardShortcut(.defaultAction)
					.disabled(!Hosts.isValidConsolePin(pin.trimmingCharacters(in: .whitespaces)))
				}
			}
			.padding(24)
			.frame(minWidth: 420)
		}
	}

	/// A text field that hides its text in streamer mode (`echoMode: TextInput.Password`).
	struct SecretField: View {
		@Binding var text: String
		let secret: Bool
		var prompt: String = ""

		var body: some View {
			if secret {
				SecureField(prompt, text: $text)
					.textFieldStyle(.roundedBorder)
			} else {
				TextField(prompt, text: $text)
					.textFieldStyle(.roundedBorder)
			}
		}
	}

	/// The hidden consoles with an unhide button (`QmlBackend::hiddenHosts`, `:931-945`).
	struct HiddenHostsView: View {
		let model: Model

		@Environment(\.dismiss) private var dismiss

		var body: some View {
			let hidden = model.settings.hiddenHosts
			let streamerMode = model.settings.streamerMode
			VStack(alignment: .leading, spacing: 16) {
				Text("Hidden Consoles")
					.font(.title2.bold())
				if hidden.isEmpty {
					Text("No console is hidden.")
						.foregroundStyle(.secondary)
				} else {
					List {
						ForEach(hidden, id: \.serverMac) { host in
							HStack {
								VStack(alignment: .leading) {
									Text(host.serverNickname.isEmpty ? "Console" : host.serverNickname)
									Text(streamerMode ? "hidden" : Hosts.macHex(host.serverMac))
										.font(.caption.monospaced())
										.foregroundStyle(.secondary)
								}
								Spacer()
								Button("Unhide") { model.unhide(mac: host.serverMac) }
							}
						}
					}
					.frame(minHeight: 160)
				}
				HStack {
					Spacer()
					Button("Close") { dismiss() }
						.keyboardShortcut(.defaultAction)
				}
			}
			.padding(24)
			.frame(minWidth: 460)
		}
	}
}
