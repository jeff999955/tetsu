// Discovery without broadcast on iPadOS (docs/ipados/README.md, contract CON-606).
//
// iPadOS gives an app UDP broadcast and multicast only with the Apple entitlement
// com.apple.developer.networking.multicast. Tetsu on the iPad does not have it. So discovery sends
// no broadcast: it sends a unicast probe to the address of each manual host. A manual host
// then shows its state (ready, standby), and a wakeup packet goes to that address.

import Foundation

extension Hosts {
	/// The ping interval of a unicast probe service on iPadOS: one probe every 2 seconds.
	/// A host that misses `DiscoveryService.dropPings` probes (6 seconds) leaves the list.
	static let unicastPingMs: UInt64 = 2000

	/// The addresses that get a unicast probe: the address of every manual host, registered
	/// or not, trimmed, without empty and duplicate entries, sorted.
	static func unicastProbeAddresses(manual: [ManualHost]) -> [String] {
		var seen = Set<String>()
		var result: [String] = []
		for host in manual {
			let address = host.host.trimmingCharacters(in: .whitespaces)
			guard !address.isEmpty, seen.insert(address).inserted else { continue }
			result.append(address)
		}
		return result.sorted()
	}

	/// True if registration can send to `host` on iPadOS: a unicast address or host name.
	/// The broadcast address (255.255.255.255) needs the multicast entitlement.
	static func isUnicastRegistHost(_ host: String) -> Bool {
		let address = host.trimmingCharacters(in: .whitespaces)
		return !address.isEmpty && address != "255.255.255.255" && isValidManualAddress(address)
	}
}
