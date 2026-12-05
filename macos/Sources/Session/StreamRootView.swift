// The stream screen (gui/src/qml/StreamView.qml). App shows it while a stream runs.

#if os(macOS)
import AppKit
#endif
import SwiftUI
import CChiaki

/// The stream screen. App shows it while a stream runs.
public struct StreamRootView: View {
	@Environment(\.appNavigator) private var navigator

	public init() {}

	public var body: some View {
		if let navigator, let session = Session.current {
			Session.StreamScreen(session: session, settings: navigator.settings, input: navigator.input, navigator: navigator)
		} else {
			Color.black
		}
	}
}

extension Session {
	/// The stream screen with its session.
	struct StreamScreen: View {
		let session: StreamSession
		let settings: SettingsStore
		let input: any ControllerStateSource
		let navigator: any AppNavigating

		@State private var showStopDialog = false
		#if os(iOS)
		@Environment(\.scenePhase) private var scenePhase
		#endif
		@State private var showConnectedBanner = false

		private var host: String {
			Session.displayedHost(session.host, streamerMode: settings.streamerMode)
		}

		private var videoDisabled: Bool { settings.audioVideoDisabled & 0x02 != 0 }

		var body: some View {
			ZStack {
				MetalStreamView(
					slot: session.renderer,
					input: input,
					metalParams: settings.metalRenderParams(),
					mode: session.displayMode,
					hideCursor: Session.hidesCursor(setting: settings.hideCursor, menuOpen: session.menuOpen),
					fullscreenDoubleClick: settings.fullscreenDoubleClick,
					startFullscreen: session.lastInfo?.fullscreen ?? false)

				if session.state == .connecting {
					Color.black
					ConnectingView(host: host, audioVideoDisabled: settings.audioVideoDisabled)
				} else if videoDisabled {
					Color.black
					VideoDisabledView(audioVideoDisabled: settings.audioVideoDisabled)
				}

				if session.cantDisplay {
					CantDisplayView { session.goHome() }
				}

				VStack {
					HStack(alignment: .top) {
						if showConnectedBanner {
							BannerView(text: Text("Connected to \(Text(host).bold())"))
								.transition(.opacity)
						}
						Spacer()
						if Session.showsNetworkWarning(packetLoss: session.stats.packetLoss, wifiDroppedNotif: settings.wifiDroppedNotif) {
							Image(systemName: "wifi.exclamationmark")
								.font(.system(size: 40))
								.padding(20)
								.foregroundStyle(.white)
								.background(Color.accentColor.opacity(0.7), in: Circle())
						}
						if settings.showStreamStats, session.state == .streaming {
							StreamStatsView(stats: session.stats)
						}
					}
					.padding(30)
					Spacer()
					if session.menuOpen {
						StreamMenuView(session: session, settings: settings,
							disconnect: requestDisconnect,
							sleep: { endStream(sleep: true) },
							openSettings: {
								session.menuOpen = false
								navigator.openSettings()
							})
						.transition(.move(edge: .bottom))
						// Escape closes the menu (StreamMenuWindow.qml); it never disconnects
						Button("Close Menu") { session.menuOpen = false }
							.keyboardShortcut(.cancelAction)
							.frame(width: 0, height: 0)
							.opacity(0)
					}
				}
				.animation(.easeInOut(duration: 0.25), value: session.menuOpen)
				.animation(.easeInOut(duration: 0.25), value: showConnectedBanner)
			}
			.background(Color.black)
			.ignoresSafeArea()
			.onChange(of: settings.audioVolume, initial: true) { _, volume in
				session.setAudioVolume(volume)
			}
			.onChange(of: session.state) { _, state in
				guard state == .streaming else { return }
				showConnectedBanner = true
				DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
					showConnectedBanner = false
				}
			}
			.onAppear {
				// Only the keyboard shortcut opens the menu (D4). The Qt setting
				// stream_menu_enabled only switched the controller combo, which is removed.
				input.streamMenuRequested = { [weak session = self.session] in
					guard let session else { return }
					guard !session.loginPinRequested else {
						FileHandle.standardError.write(Data("[I] Stream menu: not opened, login PIN dialog shows\n".utf8))
						return
					}
					session.toggleMenu()
					FileHandle.standardError.write(Data("[I] Stream menu: open \(session.menuOpen)\n".utf8))
				}
			}
			.onDisappear {
				input.streamMenuRequested = nil
			}
			#if os(iOS)
			// R4: the stream stops in the background; the screen stays on while it runs
			.onChange(of: scenePhase) { _, phase in
				Session.stopStreamInBackground(phase, navigator: navigator)
			}
			.onAppear { Session.keepScreenAwake(true) }
			.onDisappear { Session.keepScreenAwake(false) }
			#endif
			.sheet(isPresented: Binding(get: { session.loginPinRequested }, set: { shown in
				// A sheet closed without OK or Cancel (Escape) counts as Cancel, as in Qt
				if !shown, session.loginPinRequested { endStream(sleep: false) }
			})) {
				LoginPinView(incorrect: session.loginPinIncorrect, streamerMode: settings.streamerMode,
					submit: { session.enterLoginPin($0) },
					cancel: { endStream(sleep: false) })
			}
			.alert("Disconnect Session", isPresented: $showStopDialog) {
				Button("Sleep") { endStream(sleep: true) }
				Button("No") { endStream(sleep: false) }
				Button("Cancel", role: .cancel) {}
			} message: {
				Text("Do you want the Console to go into sleep mode?")
			}
		}

		/// `QmlBackend::closeRequested`: the disconnect action of the settings.
		private func requestDisconnect() {
			session.menuOpen = false
			guard session.state == .streaming else {
				endStream(sleep: false)
				return
			}
			switch settings.disconnectAction {
			case .ask: showStopDialog = true
			case .alwaysSleep: endStream(sleep: true)
			case .alwaysNothing: endStream(sleep: false)
			}
		}

		private func endStream(sleep: Bool) {
			navigator.endStream(sleep: sleep)
		}
	}
}
