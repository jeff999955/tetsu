import Foundation
import os
import CChiaki

/// Swift-side loggers of the app.
public enum AppLog {
	public static let subsystem = "com.yangchetseng.tetsu"
	public static let app = Logger(subsystem: subsystem, category: "app")
	public static let lib = Logger(subsystem: subsystem, category: "lib")
}

/// A `ChiakiLog` for lib/ that sends each line to `os.Logger` and to stderr.
///
/// lib/ calls the callback on its own threads. The class holds the C struct, so it is final
/// and `@unchecked Sendable`; the struct is written once in `init` and only read after that
/// (contract CON-206).
public final class ChiakiLogBridge: @unchecked Sendable {
	/// `CHIAKI_LOG_ALL` of log.h (`(1 << 5) - 1`); Swift does not import that macro.
	public static let allLevels: UInt32 = (1 << 5) - 1

	/// Pass this to lib/ functions. Valid while the bridge lives.
	public let pointer: UnsafeMutablePointer<ChiakiLog>

	/// - Parameter levelMask: `allLevels` or a mask of `ChiakiLogLevel` bits.
	public init(levelMask: UInt32 = ChiakiLogBridge.allLevels) {
		pointer = .allocate(capacity: 1)
		chiaki_log_init(pointer, levelMask, chiakiLogBridgeCallback, nil)
	}

	/// The mask that `Settings::GetLogLevelMask` gives: everything but verbose unless enabled.
	public static func levelMask(verbose: Bool) -> UInt32 {
		var mask = ChiakiLogBridge.allLevels
		if !verbose {
			mask &= ~CHIAKI_LOG_VERBOSE.rawValue
		}
		return mask
	}

	public func setLevelMask(_ mask: UInt32) {
		chiaki_log_set_level(pointer, mask)
	}

	deinit {
		pointer.deallocate()
	}

	static func levelLetter(_ level: ChiakiLogLevel) -> String {
		switch level {
		case CHIAKI_LOG_DEBUG: "D"
		case CHIAKI_LOG_VERBOSE: "V"
		case CHIAKI_LOG_INFO: "I"
		case CHIAKI_LOG_WARNING: "W"
		case CHIAKI_LOG_ERROR: "E"
		default: "?"
		}
	}
}

/// The C callback. It has no state, so the user pointer is not needed.
private let chiakiLogBridgeCallback: ChiakiLogCb = { level, msg, _ in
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
}
