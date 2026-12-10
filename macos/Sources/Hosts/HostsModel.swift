// The state of the host list. Port of the host parts of QmlBackend (gui/src/qmlbackend.cpp).

#if os(macOS)
import AppKit
#endif
import Foundation
import Observation
import CChiaki

extension Hosts {
	/// One line of the host list: one paired console, or one unpaired console that discovery
	/// found or that the user added by its address.
	struct Item: Identifiable, Equatable, Sendable {
		/// Name, address, state, PS5, MAC, pairing and the running app.
		var entry: HostEntry
		/// Discovery found this console now.
		var isDiscovered: Bool
		/// A manual host belongs to this line.
		var isManual: Bool
		/// The first manual host of this line, if any.
		var manualHost: ManualHost?
		/// All manual hosts of this line. A paired console can have several addresses.
		var manualHosts: [ManualHost] = []
		/// The discovered host of this line, if any.
		var discovered: DiscoveredHost?
		/// False for a hidden unpaired console.
		var display: Bool

		var id: String { entry.id }
		var isRegistered: Bool { entry.registered != nil }
		/// The text of the "discovered / manual" line of the card.
		var originText: String {
			switch (isDiscovered, isManual) {
			case (true, true): "discovered + manual"
			case (true, false): "discovered"
			case (false, true): "manual"
			case (false, false): "paired"
			}
		}
		/// The status of the card: the console state and whether discovery found it.
		var statusText: String {
			guard isDiscovered else { return "not discovered" }
			switch entry.state {
			case .ready: return "ready · discovered"
			case .standby: return "standby · discovered"
			case .unknown: return "unknown · discovered"
			}
		}
	}

	/// The host list, like the Remote Play apps: one line for each pairing, always, with the
	/// state that discovery reports (or "not discovered"). Then one line for each unpaired
	/// console that discovery found, then one for each unpaired manual host.
	///
	/// The address of a paired line: the discovered address, else its first manual host, else
	/// `lastSeen` (the last address that discovery reported in this app run), else empty.
	static func merge(discovered: [DiscoveredHost], manual: [ManualHost], registered: [RegisteredHost],
		hidden: [HiddenHost], lastSeen: [Data: String] = [:]) -> [Item] {
		var items: [Item] = []
		var pairedMacs = Set<Data>()
		var linkedManualIds = Set<Int>()
		for reg in registered {
			let mac = reg.serverMac
			guard !mac.isEmpty, pairedMacs.insert(mac).inserted else { continue }
			let manuals = manual.filter { $0.registered && $0.registeredMac == mac }
			linkedManualIds.formUnion(manuals.map(\.id))
			// One console can answer at several addresses (LAN and VPN): prefer a manual address
			let found = discovered.filter { $0.mac == mac }
			let host = found.first { d in manuals.contains { $0.host == d.address } } ?? found.first
			let address = host?.address ?? manuals.first?.host ?? lastSeen[mac] ?? ""
			let source: HostEntry.Source = if host == nil, let m = manuals.first { .manual(id: m.id) } else { .discovered }
			let entry = HostEntry(id: macHex(mac), source: source,
				name: host?.name ?? reg.serverNickname, address: address, state: host?.state ?? .unknown,
				isPS5: host?.isPS5 ?? reg.isPS5, mac: mac, registered: reg,
				runningAppName: host.flatMap { $0.runningAppName.isEmpty ? nil : $0.runningAppName })
			items.append(Item(entry: entry, isDiscovered: host != nil, isManual: !manuals.isEmpty,
				manualHost: manuals.first, manualHosts: manuals, discovered: host, display: true))
		}
		var shownIds = Set<String>()
		for host in discovered where !pairedMacs.contains(host.mac) {
			let mac = host.mac
			let id = mac.isEmpty ? "addr-" + host.address : macHex(mac)
			guard shownIds.insert(id).inserted else { continue }
			let isHidden = !mac.isEmpty && hidden.contains { $0.serverMac == mac }
			let entry = HostEntry(id: id, source: .discovered, name: host.name, address: host.address, state: host.state,
				isPS5: host.isPS5, mac: mac, registered: nil,
				runningAppName: host.runningAppName.isEmpty ? nil : host.runningAppName)
			items.append(Item(entry: entry, isDiscovered: true, isManual: false, manualHost: nil, discovered: host,
				display: !isHidden))
		}
		for host in manual where !linkedManualIds.contains(host.id) {
			// Unpaired, or linked to a pairing that was deleted
			let entry = HostEntry(id: "manual-\(host.id)", source: .manual(id: host.id), name: host.host, address: host.host,
				state: .unknown, isPS5: false, mac: Data(), registered: nil)
			items.append(Item(entry: entry, isDiscovered: false, isManual: true, manualHost: host, manualHosts: [host],
				discovered: nil, display: true))
		}
		return items
	}

	/// The side effects of `QmlBackend::hosts` on the hidden hosts: a discovered host that is
	/// registered is unhidden, and a hidden host gets the current name of the console.
	/// Returns the new list, or nil if nothing changed.
	static func updatedHiddenHosts(discovered: [DiscoveredHost], registered: [RegisteredHost],
		hidden: [HiddenHost]) -> [HiddenHost]? {
		var result = hidden
		for host in discovered {
			let mac = host.mac
			guard !mac.isEmpty, let i = result.firstIndex(where: { $0.serverMac == mac }) else { continue }
			if registered.contains(where: { $0.serverMac == mac }) {
				result.remove(at: i)
			} else if result[i].serverNickname != host.name {
				result[i].serverNickname = host.name
			}
		}
		return result == hidden ? nil : result
	}

	/// The message when a console does not wake up.
	static let wakeNoAnswerText = """
		Wake Up works only when the PS5 is in rest mode. If the PS5 is fully off, turn it on with its power button.

		To wake it from rest mode, turn on these settings on the PS5: Settings > System > Power Saving > Features Available in Rest Mode > Stay Connected to the Internet, and Enable Turning On PS5 from Network.
		"""

	/// A message for the user (`QmlBackend::error`).
	struct Message: Identifiable, Equatable {
		let id = UUID()
		var title: String
		var text: String
	}

	/// What the pairing sheet needs (`QmlBackend::registDialogRequested`).
	struct RegistRequest: Identifiable, Equatable {
		let id = UUID()
		var host: String
		var ps5: Bool
		/// The line that asked for the pairing, if any (`regist_dialog_server`).
		var item: Item?
	}

	/// The state of the host list. One object for the whole app run: the host list view is
	/// removed while a stream runs, but discovery, the wake wait and auto-connect stay.
	@Observable
	@MainActor
	final class Model {
		private static var instance: Model?

		/// The model of the app, made on first use with the app's settings.
		static func shared(settings: SettingsStore) -> Model {
			if let instance, instance.settings === settings {
				return instance
			}
			let model = Model(settings: settings)
			instance = model
			return model
		}

		let settings: SettingsStore
		let discovery: DiscoveryService

		/// The last error, shown as an alert.
		var message: Message?
		/// Set when a host must be paired before it can connect.
		var registRequest: RegistRequest?
		/// A stream that waits for its console to wake up.
		var pendingWake: PendingWake?
		@ObservationIgnored var wakeTask: Task<Void, Never>?
		/// The MAC of the auto-connect console (6 bytes), or empty. Cleared when a stream starts.
		var autoConnectMac = Data()

		@ObservationIgnored weak var navigator: (any AppNavigating)?

		init(settings: SettingsStore) {
			self.settings = settings
			discovery = DiscoveryService(levelMask: ChiakiLogBridge.levelMask(verbose: settings.logVerbose))
			autoConnectMac = settings.autoConnectMac
			discovery.onHostsUpdated = { [weak self] in
				self?.discoveryHostsUpdated()
			}
		}

		// MARK: The list

		/// The last address that discovery reported for each console MAC in this app run. A paired
		/// console that discovery lost keeps this address, so it can still be woken.
		var lastSeenAddress: [Data: String] = [:]

		/// All lines, also the ones that are not displayed.
		var items: [Item] {
			Hosts.merge(discovered: discovery.hosts, manual: settings.manualHosts,
				registered: settings.registeredHosts, hidden: settings.hiddenHosts, lastSeen: lastSeenAddress)
		}

		/// The lines the host list shows.
		var displayedItems: [Item] {
			items.filter(\.display)
		}

		// MARK: Discovery

		/// The view appeared: run discovery if it is enabled and no stream runs.
		func start(navigator: (any AppNavigating)?) {
			self.navigator = navigator
			#if os(iOS)
			// CON-607: a profile that the owner copied into Documents; once per launch, then deleted
			let outcomes = SettingsUI.PadProfileFiles.importFromDocumentsOnLaunch(into: settings)
			if let text = SettingsUI.PadProfileFiles.message(for: outcomes) {
				// An alert in the window's first frame is lost or misplaced: show it a bit later
				Task { @MainActor [weak self] in
					try? await Task.sleep(for: .seconds(1))
					self?.message = Message(title: text.title, text: text.text)
				}
			}
			#endif
			discovery.setLogLevel(ChiakiLogBridge.levelMask(verbose: settings.logVerbose))
			syncManualServices()
			let streaming = navigator?.isStreaming ?? false
			discovery.setActive(settings.discoveryEnabled && !streaming)
			AppLog.app.info("Host list: discovery \(self.discovery.isActive ? "on" : "off", privacy: .public), \(self.settings.manualHosts.count) manual hosts, \(self.settings.registeredHosts.count) registered hosts")
		}

		/// The view disappeared (a stream starts): discovery is off while a stream runs.
		func stop() {
			discovery.setActive(false)
		}

		/// The discovery button (`QmlBackend::setDiscoveryEnabled`).
		func setDiscoveryEnabled(_ enabled: Bool) {
			settings.discoveryEnabled = enabled
			discovery.setActive(enabled && !(navigator?.isStreaming ?? false))
		}

		/// The registered manual hosts get their own discovery service.
		func syncManualServices() {
			#if os(macOS)
			let registered = settings.registeredHosts
			let addresses = settings.manualHosts.filter { host in
				host.registered && registered.contains { $0.serverMac == host.registeredMac }
			}.map(\.host)
			discovery.setManualAddresses(Set(addresses))
			#else
			// CON-606: every manual host gets a unicast probe, registered or not (no broadcast)
			discovery.setManualAddresses(Set(Hosts.unicastProbeAddresses(manual: settings.manualHosts)))
			#endif
		}

		@ObservationIgnored private var loggedHostIds = Set<String>()

		private func discoveryHostsUpdated() {
			let hosts = discovery.hosts
			for host in hosts where !host.mac.isEmpty && lastSeenAddress[host.mac] != host.address {
				lastSeenAddress[host.mac] = host.address
			}
			for host in hosts where loggedHostIds.insert(host.hostId + host.address).inserted {
				AppLog.app.info("Discovered \(host.isPS5 ? "PS5" : "PS4", privacy: .public) \(host.name, privacy: .private) at \(host.address, privacy: .private), state \(String(describing: host.state), privacy: .public)")
				FileHandle.standardError.write(Data("[Tetsu] Discovered \(host.isPS5 ? "PS5" : "PS4") (\(host.state))\n".utf8))
			}
			if let hidden = Hosts.updatedHiddenHosts(discovered: hosts, registered: settings.registeredHosts,
				hidden: settings.hiddenHosts) {
				settings.hiddenHosts = hidden
			}
			checkPendingWake()
			checkAutoConnect()
		}

		// MARK: Actions

		/// `QmlBackend::connectToHost` (`:1044`).
		func connect(_ item: Item) {
			guard let registered = item.entry.registered else {
				registRequest = RegistRequest(host: item.entry.address, ps5: item.entry.isPS5, item: item)
				return
			}
			guard !item.entry.address.isEmpty else {
				message = Message(title: "Console not found",
					text: "Discovery has not found \(item.entry.name) on the network. Turn on the console and discovery, or add its address with \"Add Manual Host\".")
				return
			}
			if item.isDiscovered && item.entry.state == .standby {
				connectAfterWake(item, registered: registered)
				return
			}
			startStream(host: item.entry.address, registered: registered)
		}

		/// Builds the `StreamConnectInfo` and starts the stream.
		func startStream(host: String, registered: RegisteredHost) {
			// QmlBackend::createSession ends auto-connect
			autoConnectMac = Data()
			// The stream starts in a normal window: the window mode setting is dropped (DEC-214)
			let info = StreamConnectInfo(host: host, registered: registered)
			guard let navigator else {
				AppLog.app.error("Host list: no app navigator, cannot start the stream")
				return
			}
			navigator.startStream(info)
		}

		/// `QmlBackend::wakeUpHost` (`:871`).
		func wake(_ item: Item) {
			guard item.isRegistered, !item.entry.address.isEmpty else { return }
			guard sendWakeup(item) else {
				AppLog.app.warning("Couldn't wakeup server")
				return
			}
			watchWake(item)
		}

		@ObservationIgnored private var wakeWatch: Task<Void, Never>?

		/// After Wake Up: sends the wakeup again every second until discovery sees the console.
		/// If it does not appear in `wakeupWaitSeconds`, tells the user why (a PS5 that is fully
		/// off, or rest mode without network wake). Needs discovery, which is how Tetsu sees it.
		private func watchWake(_ item: Item) {
			guard discovery.isActive, let registered = item.entry.registered else { return }
			let mac = item.entry.mac
			let name = item.entry.name
			let host = item.entry.address
			wakeWatch?.cancel()
			wakeWatch = Task { @MainActor [weak self] in
				let start = Date()
				while Date().timeIntervalSince(start) < Hosts.wakeupWaitSeconds {
					try? await Task.sleep(for: .seconds(Hosts.wakeupResendSeconds))
					guard let self, !Task.isCancelled else { return }
					if self.items.contains(where: { $0.entry.mac == mac && $0.isDiscovered }) { return }
					try? self.discovery.sendWakeup(host: host, registKey: registered.rpRegistKey, ps5: registered.isPS5)
				}
				guard let self, !Task.isCancelled,
					!self.items.contains(where: { $0.entry.mac == mac && $0.isDiscovered }) else { return }
				AppLog.app.notice("Wake Up: no answer from the console in \(Int(Hosts.wakeupWaitSeconds)) s")
				self.message = Message(title: "No answer from \(name)", text: Hosts.wakeNoAnswerText)
			}
		}

		/// Sends one wakeup packet. Shows the error and returns false if it fails.
		@discardableResult
		func sendWakeup(_ item: Item) -> Bool {
			guard let registered = item.entry.registered else { return false }
			return sendWakeup(host: item.entry.address, registKey: registered.rpRegistKey, ps5: item.entry.isPS5)
		}

		@discardableResult
		func sendWakeup(host: String, registKey: Data, ps5: Bool) -> Bool {
			do {
				try discovery.sendWakeup(host: host, registKey: registKey, ps5: ps5)
				return true
			} catch {
				message = Message(title: "Wakeup failed", text: "Failed to send Wakeup packet:\n\(error)")
				return false
			}
		}

		/// Removes the manual hosts of the line. A paired console keeps its pairing and its line.
		func delete(_ item: Item) {
			let hosts = item.manualHosts.isEmpty ? [item.manualHost].compactMap { $0 } : item.manualHosts
			let ids = Set(hosts.map(\.id).filter { $0 >= 0 })
			guard !ids.isEmpty else { return }
			settings.manualHosts.removeAll { ids.contains($0.id) }
		}

		/// `QmlBackend::hideHost` (`:915`).
		func hide(_ item: Item) {
			let mac = item.entry.mac
			guard mac.count == 6 else {
				AppLog.app.error("Aborting hidden host creation because the host MAC is not 6 bytes")
				return
			}
			var hidden = settings.hiddenHosts
			hidden.removeAll { $0.serverMac == mac }
			hidden.append(HiddenHost(serverMac: mac, serverNickname: item.entry.name))
			settings.hiddenHosts = hidden
		}

		/// `QmlBackend::unhideHost` (`:931`).
		func unhide(mac: Data) {
			guard mac.count == 6 else { return }
			settings.hiddenHosts.removeAll { $0.serverMac == mac }
		}

		/// `QmlBackend::setConsolePin` (`:895`).
		func setConsolePin(_ item: Item, pin: String) {
			guard var registered = item.entry.registered else { return }
			registered.consolePin = pin
			settings.addRegisteredHost(registered)
		}

		/// The delete or hide action of a line, if it has one (MainView.qml `deleteHost`).
		enum RemoveAction {
			case delete, hide
		}

		func removeAction(_ item: Item) -> RemoveAction? {
			if item.isManual {
				return .delete
			}
			if item.isDiscovered && !item.isRegistered {
				return .hide
			}
			return nil
		}
	}
}
