// A ChiakiLog for the lib/ calls of the host list (discovery, wakeup, pairing).

import Foundation
import CChiaki

extension Hosts {
	/// A `ChiakiLog` that sends each lib/ line to `os.Logger` and stderr, as `ChiakiLogBridge`
	/// does, and also gives each line to `onLine`.
	///
	/// lib/ keeps the pointer (for example `ChiakiDiscoveryService.log`), so the owner keeps this
	/// object alive for longer than the lib/ object that uses it. The C struct is written once in
	/// `init` and only read after that (contract CON-206).
	final class LibLog: @unchecked Sendable {
		let pointer: UnsafeMutablePointer<ChiakiLog>
		/// Called on a lib/ thread for each line. Copies what it needs.
		let onLine: (@Sendable (ChiakiLogLevel, String) -> Void)?

		init(levelMask: UInt32, onLine: (@Sendable (ChiakiLogLevel, String) -> Void)? = nil) {
			self.onLine = onLine
			pointer = .allocate(capacity: 1)
			chiaki_log_init(pointer, levelMask, hostsLogCallback, nil)
			pointer.pointee.user = CallbackBox.userPointer(self)
		}

		deinit {
			pointer.deallocate()
		}
	}
}

/// The C callback of `Hosts.LibLog`. The user pointer is the `LibLog`.
private let hostsLogCallback: ChiakiLogCb = { level, msg, user in
	guard let msg else { return }
	let text = String(cString: msg)
	switch level {
	case CHIAKI_LOG_ERROR: AppLog.lib.error("\(text, privacy: .public)")
	case CHIAKI_LOG_WARNING: AppLog.lib.warning("\(text, privacy: .public)")
	case CHIAKI_LOG_INFO: AppLog.lib.info("\(text, privacy: .public)")
	default: AppLog.lib.debug("\(text, privacy: .public)")
	}
	let line = "[chiaki] [\(ChiakiLogBridge.levelLetter(level))] \(text)\n"
	FileHandle.standardError.write(Data(line.utf8))
	CallbackBox.object(user, as: Hosts.LibLog.self)?.onLine?(level, text)
}
