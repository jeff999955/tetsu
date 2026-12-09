// The host list. Port of MainView.qml.

#if os(macOS)
import AppKit
#endif
import SwiftUI
import CChiaki

/// The host list. App shows it when no stream runs (contract CON-205).
public struct HostsRootView: View {
	@Environment(\.appNavigator) private var navigator

	public init() {}

	public var body: some View {
		if let navigator {
			Hosts.ListScreen(model: Hosts.Model.shared(settings: navigator.settings), navigator: navigator)
		} else {
			Text("The host list needs the app.")
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
	}
}

extension Hosts {
	/// The host list screen: toolbar, host cards, discovery button.
	struct ListScreen: View {
		let model: Model
		let navigator: any AppNavigating

		@State private var selection: String?
		@State private var confirm: Confirm?
		@State private var pinItem: Item?
		@State private var showManualHost = false
		@State private var showHidden = false
		@FocusState private var listFocused: Bool
		@Environment(\.openURL) private var openURL

		private var settings: SettingsStore { model.settings }
		private var updateCheck: UpdateCheck { UpdateCheck.shared }

		var body: some View {
			let items = model.displayedItems
			VStack(spacing: 0) {
				if model.discovery.localNetworkProblem {
					localNetworkBanner
				}
				if let release = updateCheck.available {
					updateBanner(release)
				}
				ScrollViewReader { proxy in
					ScrollView {
						LazyVStack(spacing: 10) {
							ForEach(items) { item in
								HostCard(item: item, streamerMode: settings.streamerMode, selected: item.id == selection,
									removeAction: model.removeAction(item),
									onConnect: { select(item); model.connect(item) },
									onRemove: { askRemove(item) },
									onWake: { model.wake(item) },
									onSetPin: { pinItem = item })
									.id(item.id)
							}
							if items.isEmpty {
								emptyText
							}
						}
						.padding(16)
					}
					.onChange(of: selection) { _, id in
						if let id {
							withAnimation { proxy.scrollTo(id) }
						}
					}
				}
				.focusable()
				.focusEffectDisabled()
				.focused($listFocused)
				.onKeyPress(.upArrow) { moveSelection(-1, in: items); return .handled }
				.onKeyPress(.downArrow) { moveSelection(1, in: items); return .handled }
				.onKeyPress(.return) { if let item = selectedItem(items) { model.connect(item) }; return .handled }
				.onKeyPress(characters: CharacterSet(charactersIn: "yY")) { _ in
					if let item = selectedItem(items), Hosts.canWake(item) { model.wake(item) }
					return .handled
				}
				.onKeyPress(characters: CharacterSet(charactersIn: "nN")) { _ in
					if let item = selectedItem(items) { askRemove(item) }
					return .handled
				}
				.onKeyPress(.pageUp) {
					if let item = selectedItem(items), item.isRegistered { pinItem = item }
					return .handled
				}
				.onKeyPress(.escape) {
					guard model.pendingWake == nil && !model.isAutoConnecting else { return .ignored }
					confirm = Hosts.quitConfirm()
					return .handled
				}
				.onKeyPress(keys: [Hosts.f2Key]) { _ in showManualHost = true; return .handled }
				bottomBar
			}
			.overlay {
				if let wake = model.pendingWake {
					WaitingView(text: wake.timedOut ? "Timed out waiting for console. Exiting..." : "Waiting for console...") {
						model.stopAutoConnect()
					}
				} else if model.isAutoConnecting {
					WaitingView(text: "Waiting for console...") {
						model.stopAutoConnect()
					}
				}
			}
			.toolbar { toolbar }
			.onAppear {
				model.start(navigator: navigator)
				ensureSelection(items)
				listFocused = true
				updateCheck.checkIfDue(store: settings)
			}
			.onDisappear {
				model.stop()
			}
			.onChange(of: settings.manualHosts) { model.syncManualServices() }
			.onChange(of: settings.registeredHosts) { model.syncManualServices() }
			.onChange(of: settings.currentProfile) { model.reloadAutoConnect() }
			.onChange(of: items.map(\.id)) { _, _ in ensureSelection(model.displayedItems) }
			.hostsConfirmDialog($confirm)
			.alert(model.message?.title ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } }),
				presenting: model.message) { _ in
				Button("OK") {}
			} message: { m in
				Text(m.text)
			}
			.sheet(item: $pinItem) { item in
				ConsolePinView(streamerMode: settings.streamerMode) { pin in
					model.setConsolePin(item, pin: pin)
				}
			}
			.sheet(item: Binding(get: { model.registRequest }, set: { model.registRequest = $0 })) { request in
				RegistView(model: model, request: request)
			}
			.sheet(isPresented: $showManualHost) {
				ManualHostView(model: model)
			}
			.sheet(isPresented: $showHidden) {
				HiddenHostsView(model: model)
			}
			#if os(iOS)
			// "Session has quit" (Session.QuitAlert): the stream screen is gone at .quit
			.confirmationDialog("Session has quit", isPresented: Binding(
				get: { Session.QuitDialogState.shared.message != nil },
				set: { if !$0 { Session.QuitDialogState.shared.message = nil } }),
				titleVisibility: .visible) {
				// No .cancel role: an iPad popover hides the cancel button
				Button("OK") {}
			} message: {
				Text(Session.QuitDialogState.shared.message ?? "")
			}
			#endif
		}

		// MARK: Parts

		private var localNetworkBanner: some View {
			HStack(spacing: 8) {
				Image(systemName: "exclamationmark.triangle.fill")
					.foregroundStyle(.yellow)
				#if os(macOS)
				Text("Tetsu cannot reach the local network. Allow Tetsu in System Settings > Privacy & Security > Local Network.")
					.font(.callout)
				#else
				Text("Tetsu cannot reach the local network. Allow Tetsu in Settings > Privacy & Security > Local Network.")
					.font(.callout)
				#endif
				Spacer()
				Button("Open Settings") {
					#if os(macOS)
					if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
						NSWorkspace.shared.open(url)
					}
					#else
					if let url = URL(string: UIApplication.openSettingsURLString) {
						UIApplication.shared.open(url)
					}
					#endif
				}
			}
			.padding(10)
			.background(.yellow.opacity(0.15))
		}

		/// A newer Tetsu exists (TSK-903, DEC-902). Download opens the release page; Later hides
		/// this version.
		private func updateBanner(_ release: UpdateRelease) -> some View {
			HStack(spacing: 8) {
				Image(systemName: "arrow.down.circle.fill")
					.foregroundStyle(.blue)
				Text("Tetsu \(release.version) is available")
					.font(.callout)
				Spacer()
				Button("Download") {
					openURL(release.url)
				}
				Button("Later") {
					updateCheck.dismiss(store: settings)
				}
			}
			.padding(10)
			.background(.blue.opacity(0.15))
		}

		private var emptyText: some View {
			VStack(spacing: 8) {
				Text(model.discovery.isActive ? "Searching for consoles…" : "Discovery is off.")
					.font(.title3)
				Text("Add a console by its address with \"Add Manual Host\".")
					.foregroundStyle(.secondary)
			}
			.padding(.top, 60)
		}

		private var bottomBar: some View {
			HStack {
				Toggle(isOn: Binding(get: { model.discovery.isActive }, set: { model.setDiscoveryEnabled($0) })) {
					Label("Discovery", systemImage: model.discovery.isActive ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
				}
				.toggleStyle(.button)
				.help("Turn the discovery of consoles on the local network on or off")
				Spacer()
				Text(LibInfo.appVersion)
					.foregroundStyle(.secondary)
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 10)
		}

		@ToolbarContentBuilder
		private var toolbar: some ToolbarContent {
			ToolbarItemGroup(placement: .primaryAction) {
				Button {
					showManualHost = true
				} label: {
					Label("Add Manual Host", systemImage: "plus")
				}
				.help("Add Manual Host (F2)")
				Button {
					showHidden = true
				} label: {
					Label("Hidden Consoles", systemImage: "eye.slash")
				}
				.help("Hidden Consoles")
				Button {
					navigator.openSettings()
				} label: {
					Label("Settings", systemImage: "gearshape")
				}
				.help("Settings")
			}
		}

		// MARK: Selection and actions

		private func selectedItem(_ items: [Item]) -> Item? {
			items.first { $0.id == selection }
		}

		private func select(_ item: Item) {
			selection = item.id
		}

		private func ensureSelection(_ items: [Item]) {
			if selection == nil || !items.contains(where: { $0.id == selection }) {
				selection = items.first?.id
			}
		}

		/// Up and down keys; the list wraps around (`keyNavigationWraps`).
		private func moveSelection(_ delta: Int, in items: [Item]) {
			guard !items.isEmpty else { return }
			let current = items.firstIndex { $0.id == selection } ?? (delta > 0 ? -1 : 0)
			let next = (current + delta + items.count) % items.count
			selection = items[next].id
		}

		/// MainView.qml `deleteHost`: delete a manual host or hide a discovered unregistered host.
		private func askRemove(_ item: Item) {
			switch model.removeAction(item) {
			case .delete where item.isRegistered:
				confirm = Confirm(title: "Remove Address",
					text: "Remove the manual address of this console?\n\nThe pairing stays. Delete the pairing in Settings > Consoles.") {
					model.delete(item)
				}
			case .delete:
				confirm = Confirm(title: "Delete Console", text: "Are you sure you want to delete this console?") {
					model.delete(item)
				}
			case .hide:
				confirm = Confirm(title: "Hide Console",
					text: "Are you sure you want to hide this console?\n\nNote: You can unhide it from the Hidden Consoles list.") {
					model.hide(item)
				}
			case nil:
				break
			}
		}
	}

	/// A paired console that discovery does not see now, with an address to send the wakeup to.
	static func canWake(_ item: Item) -> Bool {
		item.isRegistered && !item.isDiscovered && !item.entry.address.isEmpty
	}

	/// F2 (NSF2FunctionKey): "Add Manual Host".
	static let f2Key = KeyEquivalent(Character(UnicodeScalar(0xF705)!))

	/// One console in the list (the delegate of MainView.qml).
	struct HostCard: View {
		let item: Item
		let streamerMode: Bool
		let selected: Bool
		let removeAction: Model.RemoveAction?
		let onConnect: () -> Void
		let onRemove: () -> Void
		let onWake: () -> Void
		let onSetPin: () -> Void

		var body: some View {
			HStack(alignment: .center, spacing: 24) {
				ZStack(alignment: .bottomTrailing) {
					Image(systemName: "logo.playstation")
						.font(.system(size: 44))
						.frame(width: 72, height: 72)
					Circle()
						.fill(stateColor)
						.frame(width: 12, height: 12)
				}
				VStack(alignment: .leading, spacing: 3) {
					if !item.entry.name.isEmpty {
						Text(item.entry.name)
							.font(.title3.bold())
					}
					Text("Address: \(streamerMode ? "hidden" : item.entry.address.isEmpty ? "unknown" : item.entry.address)")
					if !item.entry.mac.isEmpty {
						Text("ID: \(streamerMode ? "hidden" : Hosts.macHex(item.entry.mac)) (\(item.isRegistered ? "registered" : "unregistered"))")
					}
					Text(item.originText)
						.foregroundStyle(.secondary)
				}
				VStack(alignment: .leading, spacing: 3) {
					Text("Status: \(item.statusText)")
					if item.isDiscovered, let app = item.entry.runningAppName {
						Text("App: \(app)")
					}
					if item.isDiscovered, let titleId = item.discovered?.runningAppTitleId, !titleId.isEmpty {
						Text("Title ID: \(titleId)")
					}
				}
				Spacer()
				VStack(alignment: .trailing, spacing: 6) {
					switch removeAction {
					case .delete:
						Button(item.isRegistered ? "Remove Address" : "Delete", action: onRemove)
							.help(item.isRegistered ? "Remove Address (N)" : "Delete (N)")
					case .hide:
						Button("Hide", action: onRemove).help("Hide (N)")
					case nil:
						EmptyView()
					}
					if Hosts.canWake(item) {
						Button("Wake Up", action: onWake).help("Wake Up (Y)")
					}
					if item.isRegistered {
						Button("Update Console Pin", action: onSetPin).help("Update Console Pin (Page Up)")
					}
				}
			}
			.padding(16)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08)))
			.overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
			.contentShape(Rectangle())
			.onTapGesture(perform: onConnect)
			.accessibilityAddTraits(.isButton)
		}

		private var stateColor: Color {
			guard item.isDiscovered else { return .gray }
			return switch item.entry.state {
			case .ready: .blue
			case .standby: .orange
			case .unknown: .gray
			}
		}
	}
}
