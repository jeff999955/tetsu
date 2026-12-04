// Overlays and dialogs of the stream screen (gui/src/qml/StreamView.qml).

import AppKit
import SwiftUI
import CChiaki

extension Session {
	/// The quit error dialog ("Session has quit", qmlbackend.cpp:776).
	///
	/// RootView swaps the stream view out as soon as the state is `.quit`, so the dialog
	/// cannot live in StreamRootView. It is a sheet on the app window instead.
	@MainActor
	enum QuitAlert {
		static func message(for reason: StreamQuitReason) -> String {
			var m = "Chiaki Session has quit:\n" + reason.description
			if let text = reason.message, !text.isEmpty {
				m += "\nReason: \"\(text)\""
			}
			return m
		}

		static func show(_ reason: StreamQuitReason) {
			let alert = NSAlert()
			alert.alertStyle = .warning
			alert.messageText = "Session has quit"
			alert.informativeText = message(for: reason)
			alert.addButton(withTitle: "OK")
			if let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible }) {
				alert.beginSheetModal(for: window)
			} else {
				AppLog.app.error("\(message(for: reason), privacy: .public)")
			}
		}
	}
}

extension Session {
	/// "Can't display" message with the "Go to Home Screen" button (StreamView.qml
	/// `cantDisplayMessage`).
	struct CantDisplayView: View {
		let goHome: () -> Void

		var body: some View {
			VStack(spacing: 30) {
				Text("The screen contains content that can't be displayed using Remote Play.")
					.foregroundStyle(.white)
				Button("Go to Home Screen", action: goHome)
					.controlSize(.large)
					.keyboardShortcut(.defaultAction)
			}
			.padding(30)
			.background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
		}
	}
}

extension Session {
	/// The host name for the screen: "hidden" in streamer mode (StreamView.qml).
	static func displayedHost(_ host: String, streamerMode: Bool) -> String {
		streamerMode ? "hidden" : host
	}

	/// Packet loss as the Qt label shows it: percent with one decimal.
	static func percentText(_ fraction: Double) -> String {
		String(format: "%.1f%%", (fraction.isFinite ? fraction : 0) * 100)
	}

	/// The zoom factor label of StreamMenuWindow.qml.
	static func zoomFactorText(_ value: Double) -> String {
		if value == -1 { return "No Black Bars" }
		if value >= 0 { return String(format: "%.2f x", value + 1) }
		return String(format: "%.2f x", value)
	}

	/// The video presets of the stream menu, in its order.
	static let menuPresets: [(SettingsStore.VideoPreset, String)] = [
		(.default, "Default"),
		(.highQuality, "High Quality"),
		(.highQualitySpatial, "HQ + Spatial"),
		(.highQualityAdvancedSpatial, "HQ + Adv Spatial"),
		(.custom, "Custom"),
	]

	/// The stream menu (StreamMenuWindow.qml): volume, mic, display mode, video preset,
	/// settings links, disconnect and sleep.
	struct StreamMenuView: View {
		let session: StreamSession
		let settings: SettingsStore
		let disconnect: () -> Void
		let sleep: () -> Void
		let openSettings: () -> Void

		/// The space left and right of the menu content.
		static let horizontalPadding: CGFloat = 30

		var body: some View {
			layouts
				.padding(.horizontal, Self.horizontalPadding)
				.padding(.vertical, 20)
				.frame(maxWidth: .infinity, alignment: .leading)
				.foregroundStyle(.white)
				.background(.ultraThinMaterial.opacity(0.95))
				.background(Color(white: 0.17).opacity(0.85))
		}

		/// The first layout that fits the window width shows (task F5.2). The last one fits
		/// a 640 pt window (RootView minWidth): menu pickers and three rows.
		var layouts: some View {
			ViewThatFits(in: .horizontal) {
				// 1. One row: wide windows.
				HStack(alignment: .bottom, spacing: 18) {
					closeButton
					divider
					audioControls
					divider
					displayControls(compact: false)
					divider
					presetControls(compact: false)
					Spacer(minLength: 20)
					statusColumn
				}
				// 2. Controls in one row, the status below.
				VStack(alignment: .leading, spacing: 14) {
					HStack(alignment: .center, spacing: 18) {
						closeButton
						divider
						audioControls
						divider
						displayControls(compact: false)
						divider
						presetControls(compact: false)
					}
					statusRow
				}
				// 3. Controls in two rows, the status below.
				VStack(alignment: .leading, spacing: 14) {
					HStack(alignment: .center, spacing: 18) {
						closeButton
						divider
						audioControls
						divider
						displayControls(compact: false)
					}
					HStack(alignment: .center, spacing: 18) {
						presetControls(compact: false)
					}
					statusRow
				}
				// 4. Narrow windows: menu pickers.
				VStack(alignment: .leading, spacing: 12) {
					HStack(alignment: .center, spacing: 14) {
						closeButton
						audioControls
						displayControls(compact: true)
					}
					HStack(alignment: .center, spacing: 14) {
						presetControls(compact: true)
					}
					statusRow
				}
			}
		}

		// MARK: Parts

		private var divider: some View {
			Divider().frame(height: 44)
		}

		/// × closes the menu; it does not disconnect (D16). The Qt app disconnects here.
		private var closeButton: some View {
			Button(action: closeMenu) {
				Image(systemName: "xmark").font(.system(size: 24, weight: .semibold))
			}
			.buttonStyle(.plain)
			.help("Close Menu")
		}

		/// The action of ×.
		func closeMenu() {
			session.menuOpen = false
		}

		private var audioControls: some View {
			HStack(alignment: .center, spacing: 14) {
				VStack(spacing: 4) {
					Slider(value: Binding(
						get: { Double(settings.audioVolume) },
						set: { settings.audioVolume = Int($0.rounded()) }), in: 0...128, step: 1)
						.frame(width: 120)
					Text(String(format: "%.0f%% Volume", Double(settings.audioVolume) / 128 * 100))
						.font(.caption)
						.lineLimit(1)
						.fixedSize()
				}
				Toggle("Mic", isOn: Binding(get: { !session.muted }, set: { session.muted = !$0 }))
					.toggleStyle(.button)
					.fixedSize()
					.disabled(session.state != .streaming)
			}
		}

		@ViewBuilder
		private func displayControls(compact: Bool) -> some View {
			@Bindable var session = session
			@Bindable var settings = settings
			HStack(alignment: .center, spacing: 14) {
				let picker = Picker("Display", selection: $session.displayMode) {
					ForEach(DisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
				}
				.labelsHidden()
				if compact {
					picker.pickerStyle(.menu).fixedSize()
				} else {
					picker.pickerStyle(.segmented).fixedSize()
				}
				if session.displayMode == .zoom {
					VStack(spacing: 4) {
						Slider(value: $settings.sZoomFactor, in: -1...4, step: 0.01)
							.frame(width: 120)
						Text(Session.zoomFactorText(settings.sZoomFactor))
							.font(.caption)
							.lineLimit(1)
							.fixedSize()
					}
				}
			}
		}

		@ViewBuilder
		private func presetControls(compact: Bool) -> some View {
			@Bindable var settings = settings
			HStack(alignment: .center, spacing: 14) {
				let picker = Picker("Preset", selection: $settings.videoPreset) {
					ForEach(Session.menuPresets, id: \.0) { Text($0.1).tag($0.0) }
				}
				.labelsHidden()
				if compact {
					picker.pickerStyle(.menu).fixedSize()
				} else {
					picker.pickerStyle(.segmented).fixedSize()
				}
				Button("Display", systemImage: "gearshape", action: openSettings)
					.fixedSize()
				if settings.videoPreset == .custom {
					Button("Placebo", systemImage: "gearshape", action: openSettings)
						.fixedSize()
				}
			}
		}

		private var bitrateText: some View {
			HStack(alignment: .firstTextBaseline, spacing: 4) {
				Text(String(format: "%.1f", session.stats.bitrateMbps))
					.font(.system(size: 22, weight: .bold)).foregroundStyle(.tint)
				Text("Mbps")
			}
			.lineLimit(1)
			.fixedSize()
		}

		private var hostText: some View {
			Text("\(session.state == .streaming ? "Connected to" : "Connecting to") \(Text(Session.displayedHost(session.host, streamerMode: settings.streamerMode)).bold())")
				.lineLimit(1)
				.truncationMode(.middle)
		}

		private var lossText: some View {
			HStack(spacing: 12) {
				Text("\(Text(Session.percentText(session.stats.packetLoss)).bold().foregroundStyle(.red)) packet loss")
				if session.stats.framesDropped > 0 {
					Text("\(Text("\(session.stats.framesDropped)").bold().foregroundStyle(.red)) dropped frames")
				}
			}
			.font(.callout)
			.lineLimit(1)
			.fixedSize()
		}

		private var actionButtons: some View {
			HStack(spacing: 10) {
				// `disconnect` is StreamScreen.requestDisconnect: it shows the stop dialog (D16).
				Button("Disconnect", systemImage: "power", action: disconnect)
					.help("Disconnect from the console")
				Button("Sleep", systemImage: "moon", action: sleep)
					.help("Disconnect and put the console to sleep")
			}
			.fixedSize()
		}

		/// The status of the one-row layout: a column at the right end.
		private var statusColumn: some View {
			VStack(alignment: .trailing, spacing: 6) {
				bitrateText
				hostText.fixedSize()
				lossText
				actionButtons
			}
		}

		/// The status of the layouts with rows: the numbers at the left, the buttons at the right.
		private var statusRow: some View {
			HStack(alignment: .center, spacing: 18) {
				VStack(alignment: .leading, spacing: 4) {
					HStack(alignment: .firstTextBaseline, spacing: 12) {
						bitrateText
						hostText
					}
					lossText
				}
				.layoutPriority(-1)
				Spacer(minLength: 12)
				actionButtons
			}
		}
	}

	/// The stats overlay (StreamView.qml `streamStatsContent`, `showStreamStats`).
	struct StreamStatsView: View {
		let stats: StreamStats

		var body: some View {
			VStack(alignment: .trailing, spacing: 4) {
				row(String(format: "%.1f", stats.bitrateMbps), "Mbps", .accentColor)
				row(Session.percentText(stats.packetLoss), "packet loss", .red)
				row("\(stats.framesDropped)", "dropped frames", .red)
				row("\(stats.framesLost)", "lost frames", .red)
				row(String(format: "%.1f", stats.renderFps), "render fps", .blue)
				row(String(format: "%.1f ms", stats.presentLatencyMs), "present latency", .blue)
				row(String(format: "%.1f ms", stats.decodeToPresentMs), "decode to present", .blue)
			}
			.font(.callout)
			.foregroundStyle(.white)
			.padding(10)
			.background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
		}

		private func row(_ value: String, _ label: String, _ color: Color) -> some View {
			HStack(spacing: 5) {
				Text(value).bold().foregroundStyle(color)
				Text(label)
			}
		}
	}

	/// The "connecting" view (StreamView.qml `loadingView`).
	struct ConnectingView: View {
		let host: String
		let audioVideoDisabled: Int

		var body: some View {
			VStack(spacing: 24) {
				ProgressView().controlSize(.large)
				Text("Connecting to \(Text(host).bold())")
				if audioVideoDisabled == 0x01 {
					Text("Audio Disabled in settings")
				}
				Text("Press Ctrl+O to open stream menu")
					.foregroundStyle(.secondary)
			}
			.foregroundStyle(.white)
		}
	}

	/// The "video disabled" message (StreamView.qml `audioVideoDisabledTitleLabel`).
	struct VideoDisabledView: View {
		let audioVideoDisabled: Int

		var body: some View {
			let both = audioVideoDisabled & 0x01 != 0
			VStack(spacing: 10) {
				Text(both ? "Audio and Video Disabled" : "Video Disabled").font(.title)
				Text(both
					? "You have disabled audio and video in your settings.\nTo re-enable change Audio/Video to Audio and Video Enabled in the General tab of the settings."
					: "You have disabled video in your settings.\nTo re-enable change Audio/Video to Audio and Video Enabled in the General tab of the settings.")
					.multilineTextAlignment(.center)
			}
			.foregroundStyle(.white)
		}
	}

	/// The "connected" banner: shows for a short time after the stream connects.
	struct BannerView: View {
		let text: Text

		var body: some View {
			text
				.foregroundStyle(.white)
				.padding(.horizontal, 16)
				.padding(.vertical, 8)
				.background(.black.opacity(0.6), in: Capsule())
		}
	}

	/// The console login PIN prompt (StreamView.qml `sessionPinDialog`): four digits.
	struct LoginPinView: View {
		let incorrect: Bool
		let streamerMode: Bool
		let submit: (String) -> Void
		let cancel: () -> Void
		@State private var pin = ""

		nonisolated static func isValid(_ pin: String) -> Bool {
			pin.count == 4 && pin.allSatisfy { $0.isASCII && $0.isNumber }
		}

		var body: some View {
			VStack(alignment: .leading, spacing: 16) {
				Text("Console Login PIN").font(.title2).bold()
				if incorrect {
					Text("The PIN was incorrect.").foregroundStyle(.red)
				}
				Group {
					if streamerMode {
						SecureField("PIN", text: $pin)
					} else {
						TextField("PIN", text: $pin)
					}
				}
				.frame(width: 200)
				.onSubmit { if Self.isValid(pin) { submit(pin) } }
				HStack {
					Spacer()
					Button("Cancel", role: .cancel, action: cancel)
					Button("OK") { submit(pin) }
						.keyboardShortcut(.defaultAction)
						.disabled(!Self.isValid(pin))
				}
			}
			.padding(24)
		}
	}

	/// The network indicator of StreamView.qml: packet loss above `wifiDroppedNotif` percent.
	static func showsNetworkWarning(packetLoss: Double, wifiDroppedNotif: Int) -> Bool {
		packetLoss > Double(wifiDroppedNotif) * 0.01
	}
}
