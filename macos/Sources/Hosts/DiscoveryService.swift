// Discovery of consoles on the home network. Port of DiscoveryManager
// (gui/src/discoverymanager.cpp).

import Darwin
import Foundation
import Network
import Observation
import CChiaki

extension Hosts {
	/// One console that discovery found (gui/include/discoverymanager.h `DiscoveryHost`).
	struct DiscoveredHost: Sendable, Equatable {
		var state: HostEntry.State
		var isPS5: Bool
		var target: ChiakiTarget
		var hostRequestPort: UInt16
		/// IP address.
		var address: String
		var systemVersion: String
		var protocolVersion: String
		var name: String
		var hostType: String
		/// The MAC address as 12 hex characters.
		var hostId: String
		var runningAppTitleId: String
		var runningAppName: String

		/// 6 bytes, or empty if `hostId` is not a valid MAC (`DiscoveryHost::GetHostMAC`).
		var mac: Data {
			Hosts.macData(fromHex: hostId) ?? Data()
		}

		init(state: HostEntry.State, isPS5: Bool, target: ChiakiTarget = CHIAKI_TARGET_PS5_1, hostRequestPort: UInt16 = 0,
			address: String, systemVersion: String = "", protocolVersion: String = "", name: String, hostType: String = "",
			hostId: String, runningAppTitleId: String = "", runningAppName: String = "") {
			self.state = state
			self.isPS5 = isPS5
			self.target = target
			self.hostRequestPort = hostRequestPort
			self.address = address
			self.systemVersion = systemVersion
			self.protocolVersion = protocolVersion
			self.name = name
			self.hostType = hostType
			self.hostId = hostId
			self.runningAppTitleId = runningAppTitleId
			self.runningAppName = runningAppName
		}

		/// Copies a lib/ host. The strings of `host` are valid only during the callback.
		init(_ host: UnsafeMutablePointer<ChiakiDiscoveryHost>) {
			func string(_ p: UnsafePointer<CChar>?) -> String {
				guard let p else { return "" }
				return String(cString: p)
			}
			let h = host.pointee
			switch h.state {
			case CHIAKI_DISCOVERY_HOST_STATE_READY: state = .ready
			case CHIAKI_DISCOVERY_HOST_STATE_STANDBY: state = .standby
			default: state = .unknown
			}
			isPS5 = chiaki_discovery_host_is_ps5(host)
			target = chiaki_discovery_host_system_version_target(host)
			hostRequestPort = h.host_request_port
			address = string(h.host_addr)
			systemVersion = string(h.system_version)
			protocolVersion = string(h.device_discovery_protocol_version)
			name = string(h.host_name)
			hostType = string(h.host_type)
			hostId = string(h.host_id)
			runningAppTitleId = string(h.running_app_titleid)
			runningAppName = string(h.running_app_name)
		}
	}

	/// 6 bytes from 12 hex characters, or nil.
	static func macData(fromHex hex: String) -> Data? {
		let chars = Array(hex.utf8)
		guard chars.count == 12 else { return nil }
		var data = Data(capacity: 6)
		for i in stride(from: 0, to: 12, by: 2) {
			guard let byte = UInt8(String(decoding: chars[i..<i + 2], as: UTF8.self), radix: 16) else { return nil }
			data.append(byte)
		}
		return data
	}

	/// The wakeup credential from `RegisteredHost.rpRegistKey` (`DiscoveryManager::SendWakeup`):
	/// the key up to the first NUL, at most 8 characters, read as a hex number. Nil if invalid.
	static func wakeCredential(fromRegistKey key: Data) -> UInt64? {
		let bytes = key.prefix { $0 != 0 }
		guard !bytes.isEmpty, bytes.count <= 8, let text = String(bytes: bytes, encoding: .utf8) else { return nil }
		return UInt64(text, radix: 16)
	}

	/// The MAC as lowercase hex without separators (`HostMAC::ToString`).
	static func macHex(_ mac: Data) -> String {
		mac.map { String(format: "%02x", $0) }.joined()
	}

	/// Runs the lib/ discovery services and publishes the consoles they find.
	///
	/// - One broadcast service for IPv4 (255.255.255.255 and the broadcast address of each
	///   interface) and one multicast service for IPv6 (FF02::1).
	/// - One service for each registered manual host, which pings that address directly.
	@Observable
	@MainActor
	final class DiscoveryService {
		static let pingMs: UInt64 = 500
		static let hostsMax = 16
		static let dropPings: UInt64 = 3

		/// The consoles found, as `DiscoveryManager::GetHosts` gives them: the broadcast results,
		/// then the manual results whose address the broadcast did not find.
		private(set) var hosts: [DiscoveredHost] = []
		/// True while the broadcast services run.
		private(set) var isActive = false
		/// True when Tetsu has no local network permission. The permission probe decides when it
		/// can: denied shows the banner, granted never does. macOS without an answer from the
		/// probe: a send failed with "Host is down" or "No route to host", and no console answered
		/// for `localNetworkGraceSeconds` after it. A console that answers clears it.
		private(set) var localNetworkProblem = false
		/// The answer of the permission probe: true granted, false denied, nil not known yet.
		private(set) var localNetworkPermission: Bool?

		/// Called after `hosts` changed.
		@ObservationIgnored var onHostsUpdated: (() -> Void)?

		@ObservationIgnored private let log: LibLog
		/// The wait that `noteSendError` starts. Nil when no wait runs.
		@ObservationIgnored private var sendErrorCheck: Task<Void, Never>?
		@ObservationIgnored private var ipv4: ServiceHandle?
		@ObservationIgnored private var ipv6: ServiceHandle?
		@ObservationIgnored private var manualServices: [String: ServiceHandle] = [:]
		/// A Bonjour browse while discovery runs: it shows the Local Network prompt at launch
		/// (Apple TN3179) and tells if the permission is denied. Its type is in NSBonjourServices.
		@ObservationIgnored private var permissionProbe: NWBrowser?
		@ObservationIgnored private var manualAddresses: Set<String> = []
		@ObservationIgnored private var resultsByService: [ObjectIdentifier: [DiscoveredHost]] = [:]
		@ObservationIgnored private var localNetworkMessageLogged = false

		init(levelMask: UInt32) {
			let box = WeakBox()
			log = LibLog(levelMask: levelMask) { _, text in
				// iPadOS: a send also fails while the prompt is open, or when the console is off.
				// The permission probe gives the real state there.
				#if os(macOS)
				guard DiscoveryService.isLocalNetworkError(text) else { return }
				#else
				return
				#endif
				CallbackBox.toMain {
					box.service?.noteSendError()
				}
			}
			box.service = self
		}

		/// `chiaki_log_set_level` (`Settings::GetLogLevelMask`).
		func setLogLevel(_ mask: UInt32) {
			chiaki_log_set_level(log.pointer, mask)
		}

		/// The lines that macOS gives when the local network permission is missing.
		nonisolated static func isLocalNetworkError(_ text: String) -> Bool {
			text.contains("Host is down") || text.contains("No route to host")
		}

		/// The wait after a send error before the banner shows. A send error alone is no proof:
		/// some sends fail with the permission (a 169.254 link with no peer, the 255.255.255.255
		/// broadcast of an unsigned build, a manual host that is off). Discovery pings every
		/// 0.5 s, so a console with the permission answers well within this time.
		nonisolated static let localNetworkGraceSeconds: Double = 4

		/// True if the banner shows: a send failed, `secondsSinceError` passed, discovery
		/// still runs and no console answered.
		nonisolated static func shouldShowLocalNetworkProblem(secondsSinceError: Double, active: Bool,
			consoleAnswered: Bool) -> Bool {
			active && !consoleAnswered && secondsSinceError >= localNetworkGraceSeconds
		}

		/// A send failed with a local network error. Starts the wait if no console answered.
		private func noteSendError() {
			// The probe said granted: the send failed for another reason (a console that is off)
			guard localNetworkPermission != true else { return }
			guard hosts.isEmpty, !localNetworkProblem, sendErrorCheck == nil else { return }
			sendErrorCheck = Task { @MainActor [weak self] in
				try? await Task.sleep(for: .seconds(DiscoveryService.localNetworkGraceSeconds))
				guard let self, !Task.isCancelled else { return }
				self.sendErrorCheck = nil
				guard self.localNetworkPermission != true, DiscoveryService.shouldShowLocalNetworkProblem(
					secondsSinceError: DiscoveryService.localNetworkGraceSeconds,
					active: self.isActive, consoleAnswered: !self.hosts.isEmpty) else { return }
				self.noteLocalNetworkProblem()
			}
		}

		private func noteLocalNetworkProblem() {
			localNetworkProblem = true
			guard !localNetworkMessageLogged else { return }
			localNetworkMessageLogged = true
			AppLog.app.error("Discovery cannot send on the local network (\"Host is down\"). Tetsu has no local network permission. Allow Tetsu in System Settings > Privacy & Security > Local Network, then restart discovery.")
			FileHandle.standardError.write(Data("[Tetsu] Discovery cannot send on the local network. Allow Tetsu in System Settings > Privacy & Security > Local Network.\n".utf8))
		}

		// MARK: On and off

		/// `DiscoveryManager::SetActive`.
		func setActive(_ active: Bool) {
			if active {
				#if os(macOS)
				if ipv4 == nil {
					ipv4 = startBroadcastIPv4()
				}
				if ipv6 == nil {
					ipv6 = startMulticastIPv6()
				}
				isActive = ipv4 != nil || ipv6 != nil
				#else
				// CON-606: no broadcast on iPadOS (it needs the multicast entitlement). Discovery is
				// the unicast probes of the manual services alone (Platform/iOS/Hosts).
				isActive = true
				#endif
				startPermissionProbe()
				syncManualServices()
			} else {
				guard isActive || ipv4 != nil || ipv6 != nil || !manualServices.isEmpty else { return }
				ipv4?.stop()
				ipv4 = nil
				ipv6?.stop()
				ipv6 = nil
				for service in manualServices.values {
					service.stop()
				}
				manualServices = [:]
				resultsByService = [:]
				permissionProbe?.cancel()
				permissionProbe = nil
				sendErrorCheck?.cancel()
				sendErrorCheck = nil
				isActive = false
				publish()
			}
		}

		/// Sets the addresses of the registered manual hosts that get their own service
		/// (`DiscoveryManager::UpdateManualServices`). Runs them only while discovery is on.
		func setManualAddresses(_ addresses: Set<String>) {
			manualAddresses = addresses
			syncManualServices()
		}

		private func syncManualServices() {
			guard isActive else { return }
			for (address, service) in manualServices where !manualAddresses.contains(address) {
				service.stop()
				resultsByService[ObjectIdentifier(service)] = nil
				manualServices[address] = nil
			}
			for address in manualAddresses where manualServices[address] == nil {
				if let service = startManual(address) {
					manualServices[address] = service
				}
			}
			publish()
		}

		// MARK: Wakeup

		enum WakeError: Error, CustomStringConvertible {
			case invalidRegistKey
			case sendFailed(String)

			var description: String {
				switch self {
				case .invalidRegistKey: "Invalid regist key"
				case .sendFailed(let reason): "Failed to send Packet: \(reason)"
				}
			}
		}

		/// `DiscoveryManager::SendWakeup`. Uses the socket of the running service for the
		/// address family, or a temporary one.
		func sendWakeup(host: String, registKey: Data, ps5: Bool) throws {
			guard let credential = Hosts.wakeCredential(fromRegistKey: registKey) else {
				AppLog.app.error("Discovery got an invalid regist key for wakeup")
				throw WakeError.invalidRegistKey
			}
			let service = host.contains(":") ? ipv6 : ipv4
			let err: ChiakiErrorCode
			if let service {
				err = service.withDiscovery { discovery in
					chiaki_discovery_wakeup(log.pointer, discovery, host, credential, ps5)
				}
			} else {
				err = chiaki_discovery_wakeup(log.pointer, nil, host, credential, ps5)
			}
			if err != CHIAKI_ERR_SUCCESS {
				throw WakeError.sendFailed(String(cString: chiaki_error_string(err)))
			}
		}

		// MARK: Results

		fileprivate func receive(_ hosts: [DiscoveredHost], from service: ServiceHandle) {
			// A result that was queued before the service stopped must not fill the list again
			guard service.isRunning else { return }
			resultsByService[ObjectIdentifier(service)] = hosts
			if !hosts.isEmpty {
				localNetworkProblem = false
			}
			publish()
		}

		/// The browse is ready: permission granted. It waits with PolicyDenied: permission denied.
		private func startPermissionProbe() {
			guard permissionProbe == nil else { return }
			let probe = NWBrowser(for: .bonjour(type: "_tetsu._tcp", domain: nil), using: NWParameters())
			probe.stateUpdateHandler = { [weak self] state in
				let denied: Bool?
				switch state {
				case .ready:
					denied = false
				case .waiting(let error), .failed(let error):
					denied = DiscoveryService.isPolicyDenied(error) ? true : nil
				default:
					denied = nil
				}
				guard let denied else { return }
				CallbackBox.toMain {
					guard let self else { return }
					if self.localNetworkPermission != !denied {
						AppLog.app.notice("Local Network permission probe: \(denied ? "denied" : "granted", privacy: .public)")
					}
					self.localNetworkPermission = !denied
					if denied {
						self.noteLocalNetworkProblem()
					} else {
						self.localNetworkProblem = false
						self.sendErrorCheck?.cancel()
						self.sendErrorCheck = nil
					}
				}
			}
			probe.start(queue: .main)
			permissionProbe = probe
		}

		/// `kDNSServiceErr_PolicyDenied` (-65570): the user did not allow local network access.
		nonisolated static func isPolicyDenied(_ error: NWError) -> Bool {
			if case .dns(let code) = error { return code == -65570 }
			return false
		}

		private func publish() {
			var result: [DiscoveredHost] = []
			var seenIds = Set<String>()
			for service in [ipv4, ipv6].compactMap({ $0 }) {
				for host in resultsByService[ObjectIdentifier(service)] ?? [] {
					let key = host.hostId.isEmpty ? "addr-" + host.address : host.hostId
					if seenIds.insert(key).inserted {
						result.append(host)
					}
				}
			}
			var addresses = Set(result.map(\.address))
			for address in manualServices.keys.sorted() {
				guard let service = manualServices[address],
					let host = resultsByService[ObjectIdentifier(service)]?.first else { continue }
				if addresses.insert(host.address).inserted {
					result.append(host)
				}
			}
			if result != hosts {
				hosts = result
			}
			onHostsUpdated?()
		}

		// MARK: Starting services

		private func startBroadcastIPv4() -> ServiceHandle? {
			var sendAddr = sockaddr_storage()
			var sin = sockaddr_in()
			sin.sin_family = sa_family_t(AF_INET)
			sin.sin_addr.s_addr = 0xffff_ffff
			Hosts.copy(sin, into: &sendAddr)

			var broadcasts = DiscoveryService.broadcastAddresses().map { address -> sockaddr_storage in
				var storage = sockaddr_storage()
				var b = sockaddr_in()
				b.sin_family = sa_family_t(AF_INET)
				b.sin_addr.s_addr = address
				Hosts.copy(b, into: &storage)
				return storage
			}
			if broadcasts.isEmpty {
				AppLog.app.warning("Discovery found no external broadcast addresses")
			}
			let service = broadcasts.withUnsafeMutableBufferPointer { buffer in
				start(name: "IPv4", sendAddr: &sendAddr, sendAddrSize: MemoryLayout<sockaddr_in>.size,
					broadcasts: buffer, sendHost: nil, hostsMax: DiscoveryService.hostsMax, pingInitialMs: 0)
			}
			return service
		}

		private func startMulticastIPv6() -> ServiceHandle? {
			var sendAddr = sockaddr_storage()
			var sin6 = sockaddr_in6()
			sin6.sin6_family = sa_family_t(AF_INET6)
			_ = inet_pton(AF_INET6, "FF02::1", &sin6.sin6_addr)
			Hosts.copy(sin6, into: &sendAddr)
			return start(name: "IPv6", sendAddr: &sendAddr, sendAddrSize: MemoryLayout<sockaddr_in6>.size,
				broadcasts: UnsafeMutableBufferPointer(start: nil, count: 0), sendHost: nil,
				hostsMax: DiscoveryService.hostsMax, pingInitialMs: 0)
		}

		private func startManual(_ address: String) -> ServiceHandle? {
			var sendAddr = sockaddr_storage()
			let ipv6 = address.contains(":")
			sendAddr.ss_family = sa_family_t(ipv6 ? AF_INET6 : AF_INET)
			let size = ipv6 ? MemoryLayout<sockaddr_in6>.size : MemoryLayout<sockaddr_in>.size
			return start(name: "manual host", sendAddr: &sendAddr, sendAddrSize: size,
				broadcasts: UnsafeMutableBufferPointer(start: nil, count: 0), sendHost: address,
				hostsMax: 1, pingInitialMs: DiscoveryService.pingMs)
		}

		private func start(name: String, sendAddr: inout sockaddr_storage, sendAddrSize: Int,
			broadcasts: UnsafeMutableBufferPointer<sockaddr_storage>, sendHost: String?, hostsMax: Int,
			pingInitialMs: UInt64) -> ServiceHandle? {
			let handle = ServiceHandle(owner: self)
			var options = ChiakiDiscoveryServiceOptions()
			#if os(macOS)
			options.ping_ms = DiscoveryService.pingMs
			#else
			options.ping_ms = sendHost == nil ? DiscoveryService.pingMs : Hosts.unicastPingMs
			#endif
			options.ping_initial_ms = pingInitialMs
			options.hosts_max = hostsMax
			options.host_drop_pings = DiscoveryService.dropPings
			options.cb = discoveryServiceCallback
			options.cb_user = CallbackBox.userPointer(handle)
			options.send_addr_size = sendAddrSize
			options.broadcast_addrs = broadcasts.baseAddress
			options.broadcast_num = broadcasts.count
			// lib/ copies send_addr, broadcast_addrs and send_host in chiaki_discovery_service_init
			let err: ChiakiErrorCode = withUnsafeMutablePointer(to: &sendAddr) { addr in
				options.send_addr = addr
				if let sendHost {
					return sendHost.withCString { host in
						options.send_host = UnsafeMutablePointer(mutating: host)
						return chiaki_discovery_service_init(handle.pointer, &options, log.pointer)
					}
				}
				return chiaki_discovery_service_init(handle.pointer, &options, log.pointer)
			}
			if err != CHIAKI_ERR_SUCCESS {
				AppLog.app.error("Discovery failed to start the \(name, privacy: .public) service \(sendHost ?? "", privacy: .private): \(String(cString: chiaki_error_string(err)), privacy: .public)")
				return nil
			}
			handle.markRunning()
			return handle
		}

		/// The IPv4 broadcast address of each interface that is up, running and not loopback.
		private static func broadcastAddresses() -> [in_addr_t] {
			var result: [in_addr_t] = []
			var first: UnsafeMutablePointer<ifaddrs>?
			guard getifaddrs(&first) == 0 else {
				AppLog.app.error("Discovery could not get the local addresses")
				return []
			}
			defer { freeifaddrs(first) }
			let wanted = UInt32(IFF_UP | IFF_RUNNING | IFF_BROADCAST)
			let mask = UInt32(IFF_UP | IFF_RUNNING | IFF_LOOPBACK | IFF_BROADCAST)
			var current = first
			while let ifa = current {
				defer { current = ifa.pointee.ifa_next }
				guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
				guard ifa.pointee.ifa_flags & mask == wanted else { continue }
				// ifa_broadaddr is a C macro for ifa_dstaddr
				guard let broadcast = ifa.pointee.ifa_dstaddr else { continue }
				let value = broadcast.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
				// A 169.254 link (a USB or Thunderbolt peer) has no console, and the send fails
				guard !isLinkLocal(value) else { continue }
				if !result.contains(value) {
					result.append(value)
				}
			}
			return result
		}

		/// True for an address in 169.254.0.0/16 (network byte order).
		nonisolated static func isLinkLocal(_ address: in_addr_t) -> Bool {
			UInt32(bigEndian: address) & 0xffff_0000 == 0xa9fe_0000
		}
	}

	/// Copies a sockaddr_in or sockaddr_in6 into a sockaddr_storage.
	static func copy<T>(_ value: T, into storage: inout sockaddr_storage) {
		withUnsafeMutableBytes(of: &storage) { dst in
			withUnsafeBytes(of: value) { src in
				dst.copyMemory(from: src)
			}
		}
	}

	/// Lets the log callback reach the service without a retain cycle.
	private final class WeakBox: @unchecked Sendable {
		@MainActor weak var service: DiscoveryService?
	}
}

/// One lib/ discovery service. Holds the C struct (contract CON-206): final, `@unchecked Sendable`,
/// and the pointer is guarded by a lock.
private final class ServiceHandle: @unchecked Sendable {
	let pointer: UnsafeMutablePointer<ChiakiDiscoveryService>
	/// Only read and written on the main actor.
	@MainActor weak var owner: Hosts.DiscoveryService?
	private let lock = NSLock()
	private var running = false

	@MainActor init(owner: Hosts.DiscoveryService) {
		pointer = .allocate(capacity: 1)
		pointer.initialize(to: ChiakiDiscoveryService())
		self.owner = owner
	}

	var isRunning: Bool {
		lock.withLock { running }
	}

	func markRunning() {
		lock.withLock { running = true }
	}

	/// Calls `body` with the service's discovery socket while the service runs.
	func withDiscovery<R>(_ body: (UnsafeMutablePointer<ChiakiDiscovery>?) -> R) -> R {
		lock.withLock {
			body(running ? pointer.pointer(to: \.discovery) : nil)
		}
	}

	/// `chiaki_discovery_service_fini`: joins the service thread. After this no callback comes.
	func stop() {
		lock.withLock {
			guard running else { return }
			running = false
			chiaki_discovery_service_fini(pointer)
		}
	}

	deinit {
		stop()
		pointer.deallocate()
	}
}

/// The C callback of every discovery service. The user pointer is the `ServiceHandle`.
private let discoveryServiceCallback: ChiakiDiscoveryServiceCb = { hosts, count, user in
	guard let handle = CallbackBox.object(user, as: ServiceHandle.self) else { return }
	var list: [Hosts.DiscoveredHost] = []
	if let hosts {
		list.reserveCapacity(count)
		for i in 0..<count {
			list.append(Hosts.DiscoveredHost(hosts + i))
		}
	}
	CallbackBox.toMain {
		handle.owner?.receive(list, from: handle)
	}
}
