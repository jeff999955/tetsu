// The input source of the app (contract CON-205): controllers, keyboard and mouse. The shared
// part: the log and the merge of controller states. The source itself is platform code:
// `Input.GameControllerSource` in Input/GameController/ (both platforms), wrapped on macOS by
// `Input.Manager` (Platform/macOS/Input/InputManager.swift) for the keyboard and mouse.
// `Backends.makeInput` picks one.

import Foundation
import Observation
import os
import CChiaki

extension Input {
	/// Log lines of the input code. They go to `os.Logger` and to stderr, so a run from the
	/// terminal shows them (like the lib/ log).
	struct Log: Sendable {
		private let logger = Logger(subsystem: AppLog.subsystem, category: "input")

		func info(_ message: String) {
			logger.info("\(message, privacy: .public)")
			Self.stderr("I", message)
		}

		func warning(_ message: String) {
			logger.warning("\(message, privacy: .public)")
			Self.stderr("W", message)
		}

		func error(_ message: String) {
			logger.error("\(message, privacy: .public)")
			Self.stderr("E", message)
		}

		private static func stderr(_ level: String, _ message: String) {
			FileHandle.standardError.write(Data("[\(level)] Input: \(message)\n".utf8))
		}
	}

	static let log = Log()

	/// The touchpad size of a DualSense or DualShock 4 (controllermanager.h PS_TOUCHPAD_MAXX/Y).
	static let controllerTouchpadMaxX: Float = 1920
	static let controllerTouchpadMaxY: Float = 1079

	/// An idle controller state (`chiaki_controller_state_set_idle`).
	static func idleState() -> ChiakiControllerState {
		var state = ChiakiControllerState()
		chiaki_controller_state_set_idle(&state)
		return state
	}

	/// The union of controller states (`chiaki_controller_state_or` in order): buttons OR,
	/// triggers and sticks take the larger value, touches and motion from the first source
	/// that has them.
	static func merge(_ states: [ChiakiControllerState]) -> ChiakiControllerState {
		var out = idleState()
		for var s in states {
			var a = out
			chiaki_controller_state_or(&out, &a, &s)
		}
		return out
	}
}
