// Add a console by its address. Port of ManualHostDialog.qml and QmlBackend::addManualHost.

#if os(macOS)
import AppKit
#endif
import Darwin
import SwiftUI

extension Hosts {
	/// True for an IPv4 address, an IPv6 address (with an optional zone, "fe80::1%en0") or a
	/// DNS host name. The address is trimmed first.
	static func isValidManualAddress(_ raw: String) -> Bool {
		let address = raw.trimmingCharacters(in: .whitespaces)
		guard !address.isEmpty, address.count <= 253 else { return false }
		var v4 = in_addr()
		if inet_pton(AF_INET, address, &v4) == 1 {
			return true
		}
		if address.contains(":") {
			let withoutZone = address.split(separator: "%", maxSplits: 1).first.map(String.init) ?? address
			var v6 = in6_addr()
			return inet_pton(AF_INET6, withoutZone, &v6) == 1
		}
		return isValidHostName(address)
	}

	/// RFC 1123 host name: labels of letters, digits and "-", 1 to 63 characters, no "-" at
	/// the start or end. A name of numbers only ("192.168.1.300") is a bad IPv4 address.
	static func isValidHostName(_ name: String) -> Bool {
		var name = Substring(name)
		if name.hasSuffix(".") {
			name = name.dropLast()
		}
		let labels = name.split(separator: ".", omittingEmptySubsequences: false)
		guard !labels.isEmpty else { return false }
		for label in labels {
			guard (1...63).contains(label.count), label.first != "-", label.last != "-" else { return false }
			guard label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return false }
		}
		let numeric = labels.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
		return !numeric
	}

	/// The "Add Manual Console" sheet.
	struct ManualHostView: View {
		let model: Model

		@Environment(\.dismiss) private var dismiss
		@State private var host = ""
		/// -1: "Select an Option"; 0..<count: a registered console; count: "Register on first Connection".
		@State private var choice = -1
		/// True after "Add" ran once: a second Return in the same turn adds nothing.
		@State private var submitted = false

		var body: some View {
			let registered = model.settings.registeredHosts
			let streamerMode = model.settings.streamerMode
			let trimmed = host.trimmingCharacters(in: .whitespaces)
			let valid = Hosts.isValidManualAddress(trimmed)
			VStack(alignment: .leading, spacing: 16) {
				Text("Add Manual Console")
					.font(.title2.bold())
				Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
					GridRow {
						Text("Host:")
							.gridColumnAlignment(.trailing)
						SecretField(text: $host, secret: streamerMode, prompt: "192.168.1.20, fd00::20 or ps5.local")
							.frame(width: 360)
					}
					GridRow {
						Text("Registered Consoles:")
						Picker("", selection: $choice) {
							if !registered.isEmpty {
								Text("Select an Option").tag(-1)
							}
							ForEach(Array(registered.enumerated()), id: \.offset) { index, reg in
								Text("\(streamerMode ? "hidden" : Hosts.macHex(reg.serverMac)) (\(reg.serverNickname))").tag(index)
							}
							Text("Register on first Connection").tag(registered.count)
						}
						.labelsHidden()
						.frame(width: 360)
					}
				}
				if !trimmed.isEmpty && !valid {
					Text("Enter an IPv4 address, an IPv6 address or a host name.")
						.font(.callout)
						.foregroundStyle(.red)
				}
				HStack {
					Spacer()
					Button("Cancel", role: .cancel) { dismiss() }
						.keyboardShortcut(.cancelAction)
					// Do not use `trimmed` here: the Return shortcut keeps the action of the body
					// run that enabled the button (the first valid prefix, "192.168.50.6" of
					// "192.168.50.63"). `add()` reads the current text (TSK-211 step 1).
					Button("Add", action: add)
					.keyboardShortcut(.defaultAction)
					.disabled(!valid || choice < 0)
				}
			}
			.padding(24)
			.frame(minWidth: 560)
			.onAppear {
				choice = registered.isEmpty ? 0 : -1
			}
		}

		/// Adds the host from the current `@State` text, not from a value of an earlier body run.
		private func add() {
			guard !submitted else { return }
			// End the edit first: the field editor commits text that an input method has not
			// committed yet, and the binding gets the full text.
			#if os(macOS)
			if let window = NSApp.keyWindow, !window.makeFirstResponder(nil) {
				window.endEditing(for: nil)
			}
			#endif
			// Read the text in the next run-loop turn, after the binding update.
			DispatchQueue.main.async {
				let address = host.trimmingCharacters(in: .whitespaces)
				guard !submitted, Hosts.isValidManualAddress(address), choice >= 0 else { return }
				submitted = true
				model.addManualHost(address: address, registeredIndex: choice)
				dismiss()
			}
		}
	}
}

extension Hosts.Model {
	/// `QmlBackend::addManualHost` (`:904`). An index of a registered host links the manual host
	/// to that registration; any other index adds an unregistered host ("Register on first
	/// Connection").
	func addManualHost(address: String, registeredIndex: Int) {
		let registered = settings.registeredHosts
		var host = ManualHost(host: address)
		if registered.indices.contains(registeredIndex) {
			host.registered = true
			host.registeredMac = registered[registeredIndex].serverMac
		}
		let id = settings.setManualHost(host)
		AppLog.app.info("Added manual host \(id)")
	}
}
