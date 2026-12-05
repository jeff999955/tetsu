// The input source of the app on macOS (contract CON-205): controllers, keyboard and mouse.
// The controllers come from the GameController source (`Input.makeMacControllerSource`,
// task TSK-610); this type adds the keyboard, the mouse and the trackpad, merges them, and runs
// the D-pad touch mode once on the merged state.
//
// macOS only (docs/ipados/README.md, CON-604).

import AppKit
import Foundation
import CChiaki

extension Input {
	/// Implements `ControllerStateSource`. It wraps the controller source, owns the keyboard
	/// and mouse state, and merges all of them into one controller state.
	@MainActor
	final class Manager: ControllerStateSource {
		var onStateChanged: ((ChiakiControllerState) -> Void)?
		var streamMenuRequested: (() -> Void)?
		/// The controller source's feedback (rumble, triggers, haptics).
		var feedback: ControllerFeedbackSink { controllers.feedback }

		let settings: SettingsStore
		/// The controllers. In the app: `Input.makeMacControllerSource(settings:runsDpadTouch: false)`.
		let controllers: any ControllerStateSource

		private(set) var isStreaming = false
		private(set) var isPS5 = true

		/// The key map, read when a stream starts (like the Qt connect info).
		var keyMap = KeyMap()
		var keyboard = KeyboardMouseState()
		var touchScreen = TouchScreenState()
		private var lastSentState: ChiakiControllerState?

		/// The D-pad touch mode, on the merged state (keyboard D-pad keys move the touch too).
		let dpadTouch = DpadTouchFilter()
		/// The last state of the controller source, while a stream runs.
		private var controllerState = Input.idleState()
		/// The states of the controllers. Tests replace it; the app reads the controller source.
		var controllerStates: () -> [ChiakiControllerState] = { [] }

		init(settings: SettingsStore, controllers: any ControllerStateSource) {
			self.settings = settings
			self.controllers = controllers
			controllers.onStateChanged = { [weak self] state in
				guard let self else { return }
				self.controllerState = state
				self.controllerStateChanged()
			}
			controllerStates = { [weak self] in self.map { [$0.controllerState] } ?? [] }
			dpadTouch.resend = { [weak self] placeholder in
				self?.sendFeedbackState(placeholder: placeholder)
			}
		}

		func setStreaming(_ streaming: Bool, isPS5: Bool) {
			let wasStreaming = isStreaming
			isStreaming = streaming
			self.isPS5 = isPS5
			if streaming {
				if !wasStreaming {
					resetStreamInput()
					keyMap = KeyMap(stored: settings.keyMapping)
					dpadTouch.configure(enabled: settings.dpadTouchEnabled, increment: settings.dpadTouchIncrement,
						shortcuts: [settings.dpadTouchShortcut1, settings.dpadTouchShortcut2,
							settings.dpadTouchShortcut3, settings.dpadTouchShortcut4])
				}
				// The source starts the feedback and sends its current state
				controllers.setStreaming(true, isPS5: isPS5)
				if !wasStreaming {
					sendFeedbackState()
				}
			} else {
				controllers.setStreaming(false, isPS5: isPS5)
				if wasStreaming {
					resetStreamInput()
				}
			}
		}

		/// Forgets the controller, keyboard, mouse and touch input of the last stream.
		private func resetStreamInput() {
			keyboard = KeyboardMouseState()
			touchScreen = TouchScreenState()
			controllerState = Input.idleState()
			lastSentState = nil
			dpadTouch.reset()
		}

		/// The keyboard shortcut (Command+O or Control+O) asked for the stream menu. Only the
		/// keyboard opens it: no controller combo does (DEC-204). The controller input still goes to
		/// the PlayStation while the menu is open.
		func requestStreamMenu() {
			guard isStreaming else { return }
			streamMenuRequested?()
		}

		/// A controller changed. All controller input goes to the PlayStation (DEC-204): no button
		/// combo opens a menu and nothing moves the app UI.
		func controllerStateChanged() {
			sendFeedbackState()
		}

		/// Merges all sources, applies the D-pad touch mode and calls `onStateChanged` if the
		/// state changed (`StreamSession::SendFeedbackState`; `placeholder` is
		/// `DpadSendFeedbackState`).
		func sendFeedbackState(placeholder: Bool = false) {
			guard isStreaming else { return }
			let state = Input.merge(controllerStates() + [keyboard.state, touchScreen.state])
			var merged = dpadTouch.apply(state, placeholder: placeholder)
			deliver(&merged)
		}

		private func deliver(_ state: inout ChiakiControllerState) {
			if var last = lastSentState, chiaki_controller_state_equals(&last, &state) {
				return
			}
			lastSentState = state
			onStateChanged?(state)
		}
	}
}
