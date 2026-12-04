// Task K's stub of the GameController feedback (docs/ipados/README.md, C5): rumble,
// adaptive triggers and haptics through GCController (task G). Builds on macOS and iOS.

import Foundation

extension Input {
	/// Implements `ControllerFeedbackSink` with GameController and Core Haptics (task G).
	/// The stub logs "not implemented" once and does nothing.
	final class GameControllerFeedback: ControllerFeedbackSink, @unchecked Sendable {
		init() {
			Input.log.info("GameControllerFeedback: not implemented")
		}

		@MainActor func rumble(left: UInt8, right: UInt8) {}
		@MainActor func triggerEffects(_ effects: TriggerEffects) {}
		nonisolated func haptics(_ samples: UnsafeBufferPointer<Int16>) {}
	}
}
