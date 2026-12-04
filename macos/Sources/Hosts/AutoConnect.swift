// Auto-connect: connect to one console as soon as discovery finds it. Port of
// QmlBackend::autoConnect (:624), the auto-connect part of updateDiscoveryHosts (:1747),
// stopAutoConnect (:1189) and AutoConnectView.qml.

import Foundation

extension Hosts {
	/// The discovered line with the auto-connect MAC, if any.
	static func autoConnectTarget(_ items: [Item], mac: Data) -> Item? {
		guard mac.count == 6 else { return nil }
		return items.first { $0.isDiscovered && $0.entry.mac == mac }
	}
}

extension Hosts.Model {
	/// True while the app waits for the auto-connect console.
	var isAutoConnecting: Bool {
		autoConnectMac.count == 6
	}

	/// Reads `settings.autoConnectMac` again, as QmlBackend does at the start and on a profile
	/// change.
	func reloadAutoConnect() {
		autoConnectMac = settings.autoConnectMac
	}

	/// Connects to the auto-connect console if discovery found it.
	func checkAutoConnect() {
		guard isAutoConnecting, pendingWake == nil,
			let item = Hosts.autoConnectTarget(items, mac: autoConnectMac) else { return }
		AppLog.app.info("Auto-connect: the console appeared")
		autoConnectMac = Data()
		connect(item)
	}

	/// `QmlBackend::stopAutoConnect`.
	func stopAutoConnect() {
		autoConnectMac = Data()
		cancelWake()
	}
}
