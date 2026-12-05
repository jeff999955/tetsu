// Pairing with a console. Port of QmlRegist and QmlBackend::registerHost (:958).

import Foundation
import Observation
import CChiaki

extension Hosts {
	/// The console choices of RegistDialog.qml.
	enum RegistTarget: Int, CaseIterable, Identifiable {
		case ps4Below7 = 800
		case ps4Below8 = 900
		case ps4From8 = 1000
		case ps5 = 1000100

		var id: Int { rawValue }
		var target: ChiakiTarget { ChiakiTarget(rawValue: UInt32(rawValue)) }
		/// PS4 firmware below 7.0 pairs with the PSN online ID, all others with the account ID.
		var usesOnlineId: Bool { self == .ps4Below7 }

		var title: String {
			switch self {
			case .ps4Below7: "PS4 Firmware < 7.0"
			case .ps4Below8: "PS4 Firmware >= 7.0, < 8.0"
			case .ps4From8: "PS4 Firmware >= 8.0"
			case .ps5: "PS5"
			}
		}
	}

	/// The PSN account ID from its Base64 text, or nil if it is not exactly
	/// `CHIAKI_PSN_ACCOUNT_ID_SIZE` (8) bytes.
	static func decodeAccountId(_ base64: String) -> Data? {
		guard let data = Data(base64Encoded: base64.trimmingCharacters(in: .whitespaces)),
			data.count == Int(CHIAKI_PSN_ACCOUNT_ID_SIZE) else { return nil }
		return data
	}

	/// The Remote Play PIN: exactly 8 digits (RegistDialog.qml validator `[0-9]{8}`).
	static func isValidRegistPin(_ pin: String) -> Bool {
		pin.count == 8 && pin.allSatisfy { $0.isASCII && $0.isNumber }
	}

	/// The optional console PIN: empty or 4 digits.
	static func isValidOptionalConsolePin(_ pin: String) -> Bool {
		pin.isEmpty || isValidConsolePin(pin)
	}

	/// Copies a lib/ registered host (host.cpp `RegisteredHost(const ChiakiRegisteredHost &)`).
	static func registeredHost(from h: ChiakiRegisteredHost) -> RegisteredHost {
		func string<T>(_ value: T) -> String {
			withUnsafeBytes(of: value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
		}
		func bytes<T>(_ value: T) -> Data {
			withUnsafeBytes(of: value) { Data($0) }
		}
		return RegisteredHost(target: h.target, apSsid: string(h.ap_ssid), apBssid: string(h.ap_bssid),
			apKey: string(h.ap_key), apName: string(h.ap_name), serverNickname: string(h.server_nickname),
			serverMac: bytes(h.server_mac), rpRegistKey: bytes(h.rp_regist_key), rpKeyType: h.rp_key_type,
			rpKey: bytes(h.rp_key), consolePin: String(h.console_pin))
	}

	/// What `registerHost` checks before it starts. The message texts are the Qt texts.
	enum RegistInputError: Error, Equatable {
		case invalidAccountId

		var title: String { "Invalid Account-ID" }
		var text: String {
			"The PSN Account-ID must be exactly \(CHIAKI_PSN_ACCOUNT_ID_SIZE) bytes encoded as base64."
		}
	}

	/// One pairing run: the lib/ log lines and the result (the log dialog of RegistDialog.qml).
	@Observable
	@MainActor
	final class RegistRun {
		enum State: Equatable {
			case running
			case succeeded(RegisteredHost)
			case failed
			case cancelled
		}

		private(set) var log = ""
		private(set) var state: State = .running
		@ObservationIgnored private var session: RegistSession?
		@ObservationIgnored private let onSuccess: (RegisteredHost) -> Void

		/// Starts `chiaki_regist`. Throws `RegistInputError` for a bad account ID.
		init(host: String, target: RegistTarget, psnId: String, pin: String, consolePin: String, levelMask: UInt32,
			onSuccess: @escaping (RegisteredHost) -> Void) throws {
			self.onSuccess = onSuccess
			var info = ChiakiRegistInfo()
			info.target = target.target
			info.broadcast = host == "255.255.255.255"
			info.pin = UInt32(pin) ?? 0
			info.console_pin = UInt32(consolePin) ?? 0
			if !target.usesOnlineId {
				guard let accountId = Hosts.decodeAccountId(psnId) else {
					throw RegistInputError.invalidAccountId
				}
				withUnsafeMutableBytes(of: &info.psn_account_id) { $0.copyBytes(from: accountId) }
			}
			let session = RegistSession(levelMask: levelMask)
			session.owner = self
			self.session = session
			session.start(info: info, host: host, onlineId: target.usesOnlineId ? psnId : nil)
		}

		/// Cancel: `chiaki_regist_stop`, then `chiaki_regist_fini`.
		func cancel() {
			guard state == .running else { return }
			session?.stop()
			session = nil
			state = .cancelled
		}

		fileprivate func append(_ level: ChiakiLogLevel, _ text: String) {
			log += "[\(ChiakiLogBridge.levelLetter(level))] \(text)\n"
		}

		fileprivate func finish(_ type: ChiakiRegistEventType, _ host: RegisteredHost?) {
			guard state == .running else { return }
			// fini joins the regist thread, so it runs here on main, never in the callback
			session?.finish()
			session = nil
			switch type {
			case CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS:
				if let host {
					state = .succeeded(host)
					onSuccess(host)
				} else {
					state = .failed
				}
			case CHIAKI_REGIST_EVENT_TYPE_FINISHED_CANCELED:
				state = .cancelled
			default:
				state = .failed
			}
		}
	}
}

/// Holds the lib/ `ChiakiRegist` (contract CON-206): final, `@unchecked Sendable`, pointer guarded
/// by a lock.
private final class RegistSession: @unchecked Sendable {
	let pointer: UnsafeMutablePointer<ChiakiRegist>
	let log: Hosts.LibLog
	@MainActor weak var owner: Hosts.RegistRun?
	private let lock = NSLock()
	private var started = false

	@MainActor init(levelMask: UInt32) {
		pointer = .allocate(capacity: 1)
		pointer.initialize(to: ChiakiRegist())
		let box = OwnerBox()
		log = Hosts.LibLog(levelMask: levelMask) { level, text in
			CallbackBox.toMain { box.session?.owner?.append(level, text) }
		}
		box.session = self
	}

	@MainActor func start(info: ChiakiRegistInfo, host: String, onlineId: String?) {
		var info = info
		let user = CallbackBox.userPointer(self)
		// lib/ copies host and psn_online_id (strdup) in chiaki_regist_start
		let err: ChiakiErrorCode = host.withCString { hostPtr in
			info.host = hostPtr
			if let onlineId {
				return onlineId.withCString { idPtr in
					info.psn_online_id = idPtr
					return chiaki_regist_start(pointer, log.pointer, &info, registCallback, user)
				}
			}
			info.psn_online_id = nil
			return chiaki_regist_start(pointer, log.pointer, &info, registCallback, user)
		}
		if err == CHIAKI_ERR_SUCCESS {
			lock.withLock { started = true }
		} else {
			let reason = String(cString: chiaki_error_string(err))
			owner?.append(CHIAKI_LOG_ERROR, "Failed to start registration: \(reason)")
			owner?.finish(CHIAKI_REGIST_EVENT_TYPE_FINISHED_FAILED, nil)
		}
	}

	func stop() {
		lock.withLock {
			guard started else { return }
			chiaki_regist_stop(pointer)
			chiaki_regist_fini(pointer)
			started = false
		}
	}

	func finish() {
		lock.withLock {
			guard started else { return }
			chiaki_regist_fini(pointer)
			started = false
		}
	}

	deinit {
		stop()
		pointer.deallocate()
	}

	private final class OwnerBox: @unchecked Sendable {
		@MainActor weak var session: RegistSession?
	}
}

/// The C callback of `chiaki_regist_start`. The user pointer is the `RegistSession`.
private let registCallback: ChiakiRegistCb = { event, user in
	guard let event, let session = CallbackBox.object(user, as: RegistSession.self) else { return }
	let type = event.pointee.type
	// registered_host is valid only during the callback
	let host = event.pointee.registered_host.map { Hosts.registeredHost(from: $0.pointee) }
	CallbackBox.toMain {
		session.owner?.finish(type, host)
	}
}
