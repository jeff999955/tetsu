// The "Consoles" tab of SettingsDialog.qml: registered consoles (auto-connect, delete) and
// hidden consoles (unhide).
//
// The Qt "Register New" button is not ported: pairing starts from the host list (task TSK-205).

import SwiftUI

extension SettingsUI {
	struct ConsolesTab: View {
		@Bindable var settings: SettingsStore
		@State private var confirm: Confirmation?

		/// A pending confirmation dialog, as `root.showConfirmDialog` shows it in Qt.
		struct Confirmation: Identifiable {
			let id = UUID()
			let title: String
			let message: String
			let action: @MainActor () -> Void
		}

		var body: some View {
			Form {
				Section {
					let hosts = settings.registeredHosts
					if hosts.isEmpty {
						Text("No registered consoles.").foregroundStyle(.secondary)
					}
					ForEach(Array(hosts.enumerated()), id: \.offset) { _, host in
						HStack {
							Toggle("Auto-Connect", isOn: Binding(
								get: { settings.autoConnectMac == host.serverMac },
								set: { settings.autoConnectMac = $0 ? host.serverMac : Data() }))
							Text(ConsoleText.registered(host, streamerMode: settings.streamerMode))
								.padding(.leading, 12)
							Spacer()
							Button("Delete", role: .destructive) {
								confirm = Confirmation(title: "Delete Console",
									message: "Are you sure you want to delete this console?") {
									ConsoleText.deleteRegistered(mac: host.serverMac, in: settings)
								}
							}
						}
					}
				} header: {
					Text("Registered Consoles")
				} footer: {
					Text("To register a new console, select it in the host list.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				Section("Hidden Consoles") {
					let hidden = settings.hiddenHosts
					if hidden.isEmpty {
						Text("No hidden consoles.").foregroundStyle(.secondary)
					}
					ForEach(Array(hidden.enumerated()), id: \.offset) { _, host in
						HStack {
							Text(ConsoleText.hidden(host, streamerMode: settings.streamerMode))
							Spacer()
							Button("Unhide") {
								confirm = Confirmation(title: "Unhide Console",
									message: "Are you sure you want to unhide this console?") {
									ConsoleText.unhide(mac: host.serverMac, in: settings)
								}
							}
						}
					}
				}
			}
			.formStyle(.grouped)
			.alert(confirm?.title ?? "", isPresented: Binding(
				get: { confirm != nil },
				set: { if !$0 { confirm = nil } }),
				presenting: confirm
			) { item in
				Button("Yes", role: .destructive) { item.action() }
				Button("No", role: .cancel) {}
			} message: { item in
				Text(item.message)
			}
		}
	}

	/// The texts and actions of the Consoles tab.
	enum ConsoleText {
		/// `HostMAC::ToString`: lower-case hex, no separators.
		static func macString(_ mac: Data) -> String {
			mac.map { String(format: "%02x", $0) }.joined()
		}

		/// Qt: "%1 (%2, %3)" with the MAC (or "hidden" in streamer mode), PS5/PS4 and the name.
		static func registered(_ host: RegisteredHost, streamerMode: Bool) -> String {
			"\(streamerMode ? "hidden" : macString(host.serverMac)) (\(host.isPS5 ? "PS5" : "PS4"), \(host.serverNickname))"
		}

		/// Qt: "%1 (%2)" with the MAC (or "hidden") and the name.
		static func hidden(_ host: HiddenHost, streamerMode: Bool) -> String {
			"\(streamerMode ? "hidden" : macString(host.serverMac)) (\(host.serverNickname))"
		}

		/// `Settings::RemoveRegisteredHost`: removes the host with this MAC.
		@MainActor
		static func deleteRegistered(mac: Data, in settings: SettingsStore) {
			settings.registeredHosts.removeAll { $0.serverMac == mac }
		}

		/// `Settings::RemoveHiddenHost`.
		@MainActor
		static func unhide(mac: Data, in settings: SettingsStore) {
			settings.hiddenHosts.removeAll { $0.serverMac == mac }
		}
	}
}
