// The iPad's "Play via Mac" sheet (Tetsu 1.1.0, Session/RelayProtocol.swift): the iPad plays
// through the Mac, which holds the PS5 pairing and session.

#if os(iOS)
import SwiftUI

extension Hosts {
	struct RelayConnectView: View {
		@Bindable var settings: SettingsStore
		let connect: (String) -> Void

		@Environment(\.dismiss) private var dismiss
		@State private var address = ""

		var body: some View {
			let trimmed = address.trimmingCharacters(in: .whitespaces)
			let valid = Hosts.isValidManualAddress(trimmed)
			NavigationStack {
				Form {
					Section {
						TextField("Mac address, for example 100.101.102.103", text: $address)
							.keyboardType(.URL)
							.textInputAutocapitalization(.never)
							.autocorrectionDisabled()
							.onSubmit { if valid { submit(trimmed) } }
					} header: {
						Text("Mac Address")
					} footer: {
						Text("On the Mac: open Tetsu, then turn on Settings > General > Relay to iPad. Enter the Mac's VPN address here, for example its Tailscale IP. The Mac connects to its paired PS5 and forwards the stream. The DualSense stays connected to this iPad.")
					}
				}
				.navigationTitle("Play via Mac")
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .cancellationAction) {
						Button("Cancel") { dismiss() }
					}
					ToolbarItem(placement: .confirmationAction) {
						Button("Connect") { submit(trimmed) }
							.disabled(!valid)
					}
				}
			}
			.onAppear { address = settings.relayMacHost }
		}

		private func submit(_ host: String) {
			settings.relayMacHost = host
			dismiss()
			connect(host)
		}
	}
}
#endif
