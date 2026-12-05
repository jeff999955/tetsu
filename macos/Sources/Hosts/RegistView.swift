// The pairing sheet. Port of RegistDialog.qml.

import SwiftUI
import CChiaki

extension Hosts {
	struct RegistView: View {
		let model: Model
		let request: RegistRequest

		@Environment(\.dismiss) private var dismiss
		@State private var host = ""
		@State private var target: RegistTarget = .ps5
		@State private var accountId = ""
		@State private var onlineId = ""
		@State private var pin = ""
		@State private var consolePin = ""
		@State private var run: RegistRun?
		@State private var inputError: RegistInputError?
		@State private var showPSNLogin = false

		var body: some View {
			let streamerMode = model.settings.streamerMode
			VStack(alignment: .leading, spacing: 16) {
				Text("Register Console")
					.font(.title2.bold())
				if let run {
					logArea(run)
				} else {
					form(streamerMode: streamerMode)
				}
			}
			.padding(24)
			.frame(minWidth: 640, minHeight: 420)
			.onAppear {
				host = request.host
				target = request.ps5 ? .ps5 : .ps4From8
				accountId = model.settings.psnAccountId
			}
			.alert(inputError?.title ?? "", isPresented: Binding(get: { inputError != nil }, set: { if !$0 { inputError = nil } }),
				presenting: inputError) { _ in
				Button("OK") {}
			} message: { e in
				Text(e.text)
			}
			#if os(macOS)
			.sheet(isPresented: $showPSNLogin) {
				PSNLoginView(settings: model.settings) { id in
					accountId = id
				}
			}
			#endif
		}

		private var canRegister: Bool {
			let trimmedHost = host.trimmingCharacters(in: .whitespaces)
			let id = (target.usesOnlineId ? onlineId : accountId).trimmingCharacters(in: .whitespaces)
			#if os(iOS)
			// CON-606: registration sends to the console's address; broadcast needs an entitlement
			guard Hosts.isUnicastRegistHost(trimmedHost) else { return false }
			#endif
			return !trimmedHost.isEmpty && !id.isEmpty
				&& Hosts.isValidRegistPin(pin.trimmingCharacters(in: .whitespaces))
				&& Hosts.isValidOptionalConsolePin(consolePin.trimmingCharacters(in: .whitespaces))
		}

		@ViewBuilder
		private func form(streamerMode: Bool) -> some View {
			Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
				GridRow {
					Text("Host:").gridColumnAlignment(.trailing)
					#if os(macOS)
					SecretField(text: $host, secret: streamerMode).frame(width: 400)
					#else
					SecretField(text: $host, secret: streamerMode, prompt: "console address, for example 192.168.1.20").frame(width: 400)
					#endif
				}
				if target.usesOnlineId {
					GridRow {
						Text("PSN Online-ID:")
						SecretField(text: $onlineId, secret: streamerMode, prompt: "username, case-sensitive").frame(width: 400)
					}
				} else {
					GridRow {
						Text("PSN Account-ID:")
						HStack {
							SecretField(text: $accountId, secret: streamerMode, prompt: "base64")
							#if os(macOS)
							if model.settings.psnAccountId.isEmpty {
								Button("PSN Login") { showPSNLogin = true }
							}
							#endif
						}
						.frame(width: 400)
					}
				}
				GridRow {
					Text("Remote Play PIN:")
					SecretField(text: $pin, secret: streamerMode, prompt: "8 digits").frame(width: 400)
				}
				GridRow {
					Text("Console Pin [Optional]")
					SecretField(text: $consolePin, secret: streamerMode, prompt: "4 digits").frame(width: 400)
				}
				GridRow(alignment: .top) {
					Text("Console:")
					Picker("", selection: $target) {
						ForEach(RegistTarget.allCases) { t in
							Text(t.title).tag(t)
						}
					}
					#if os(macOS)
					.pickerStyle(.radioGroup)
					#else
					.pickerStyle(.inline)
					#endif
					.labelsHidden()
				}
			}
			Spacer()
			HStack {
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button("Register") { register() }
					.keyboardShortcut(.defaultAction)
					.disabled(!canRegister)
			}
		}

		@ViewBuilder
		private func logArea(_ run: RegistRun) -> some View {
			ScrollViewReader { proxy in
				ScrollView {
					Text(run.log.isEmpty ? " " : run.log)
						.font(.callout.monospaced())
						.textSelection(.enabled)
						.frame(maxWidth: .infinity, alignment: .leading)
					Color.clear.frame(height: 1).id("end")
				}
				.onChange(of: run.log) { proxy.scrollTo("end") }
			}
			.frame(minHeight: 280)
			.background(Color.secondary.opacity(0.08))
			HStack {
				switch run.state {
				case .running:
					ProgressView().controlSize(.small)
					Text("Registering…")
				case .succeeded:
					Text("Registration succeeded.").foregroundStyle(.green)
				case .failed:
					Text("Registration failed.").foregroundStyle(.red)
				case .cancelled:
					Text("Registration cancelled.")
				}
				Spacer()
				if run.state == .running {
					Button("Cancel", role: .cancel) {
						run.cancel()
						dismiss()
					}
					.keyboardShortcut(.cancelAction)
				} else {
					Button("Close") { dismiss() }
						.keyboardShortcut(.defaultAction)
				}
			}
		}

		private func register() {
			let trimmedHost = host.trimmingCharacters(in: .whitespaces)
			let psnId = (target.usesOnlineId ? onlineId : accountId).trimmingCharacters(in: .whitespaces)
			let request = request
			let model = model
			do {
				run = try RegistRun(host: trimmedHost, target: target, psnId: psnId,
					pin: pin.trimmingCharacters(in: .whitespaces), consolePin: consolePin.trimmingCharacters(in: .whitespaces),
					levelMask: ChiakiLogBridge.levelMask(verbose: model.settings.logVerbose)) { registered in
					model.registered(registered, host: trimmedHost, request: request)
				}
			} catch let error as RegistInputError {
				inputError = error
			} catch {
				inputError = nil
			}
		}
	}
}

extension Hosts.Model {
	/// The success part of `QmlBackend::registerHost`: save the registration. A manual host
	/// that was paired gets linked to it.
	func registered(_ registered: RegisteredHost, host: String, request: Hosts.RegistRequest) {
		settings.addRegisteredHost(registered)
		if request.item?.isDiscovered != true {
			var manual = request.item?.manualHost ?? ManualHost(host: host)
			if manual.host.isEmpty {
				manual.host = host
			}
			manual.registered = true
			manual.registeredMac = registered.serverMac
			settings.setManualHost(manual)
		}
		AppLog.app.info("Registered a console")
	}
}
