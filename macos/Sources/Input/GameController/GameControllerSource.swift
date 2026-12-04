// Task K's stub of the GameController input (docs/ipados/README.md, C5). Task G replaces
// this file's body. It builds on macOS and iOS; `Backends.makeInput` uses it on iOS.

import Foundation
import CChiaki

extension Input {
	/// Implements `ControllerStateSource` with the GameController framework (task G).
	/// The stub logs "not implemented" once and sends no state.
	@MainActor
	final class GameControllerSource: ControllerStateSource {
		var onStateChanged: ((ChiakiControllerState) -> Void)?
		var streamMenuRequested: (() -> Void)?
		var feedback: ControllerFeedbackSink { feedbackSink }
		let feedbackSink = GameControllerFeedback()
		let settings: SettingsStore

		init(settings: SettingsStore) {
			self.settings = settings
			Input.log.info("GameControllerSource: not implemented")
		}

		func setStreaming(_ streaming: Bool, isPS5: Bool) {}
	}
}
