// The input source of the app (contract C5): controllers, keyboard and mouse.

import AppKit
import Foundation
import Observation
import os
import CChiaki

/// Makes the input source (controllers, keyboard, mouse). `AppModel` calls it once.
@MainActor
public func makeInput(settings: SettingsStore, sdl: SDLRuntime) -> any ControllerStateSource {
	Input.Manager(settings: settings, sdl: sdl)
}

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

	/// Implements `ControllerStateSource`. It owns the controllers, the feedback, the keyboard
	/// and mouse state, and merges all of them into one controller state.
	@MainActor
	final class Manager: ControllerStateSource {
		var onStateChanged: ((ChiakiControllerState) -> Void)?
		var streamMenuRequested: (() -> Void)?
		var feedback: ControllerFeedbackSink { feedbackSink }
		let feedbackSink: Feedback

		let settings: SettingsStore
		let sdl: SDLRuntime
		let controllerManager: ControllerManager
		let mappingModel: ControllerMappingModel

		private(set) var isStreaming = false
		private(set) var isPS5 = true

		/// The key map, read when a stream starts (like the Qt connect info).
		var keyMap = KeyMap()
		var keyboard = KeyboardMouseState()
		var touchScreen = TouchScreenState()
		private var lastSentState: ChiakiControllerState?

		// Stream values, read when a stream starts (StreamSessionConnectInfo)
		private var dpadTouchIncrement: UInt16 = 0
		private var dpadTouchShortcuts: [UInt32] = []

		/// D-pad touch mode (`dpad_regular` false) and its timers.
		private var dpadTouch = DpadTouch()
		private var dpadRegular = true
		private var dpadRegularSwitched = false
		private var dpadTimer: Timer?
		private var dpadStopTimer: Timer?
		/// The states of the controllers. Tests replace it; the app reads the open controllers.
		var controllerStates: () -> [ChiakiControllerState] = { [] }

		/// streamsession.cpp NEW_DPAD_TOUCH_INTERVAL_MS and DPAD_TOUCH_UPDATE_INTERVAL_MS.
		static let dpadTouchStopInterval: TimeInterval = 0.5
		static let dpadTouchUpdateInterval: TimeInterval = 0.010

		init(settings: SettingsStore, sdl: SDLRuntime) {
			self.settings = settings
			self.sdl = sdl
			let controllerManager = ControllerManager(settings: settings, sdl: sdl)
			self.controllerManager = controllerManager
			feedbackSink = Feedback(controllerManager: controllerManager)
			let mappingModel = ControllerMappingModel(settings: settings, controllerManager: controllerManager)
			self.mappingModel = mappingModel
			controllerManager.mappingControllerChosen = { [weak mappingModel] controller in
				mappingModel?.controllerChosen(controller)
			}
			controllerManager.mappingButtonCaptured = { [weak mappingModel] controller, button in
				mappingModel?.buttonCaptured(button, from: controller)
			}
			controllerManager.controllersChanged = { [weak self] added, removed in
				self?.mappingModel.controllersChanged(added: added, removed: removed)
				self?.feedbackSink.controllersChanged(added: added, removed: removed)
				self?.sendFeedbackState()
			}
			controllerManager.stateChanged = { [weak self] _ in
				self?.controllerStateChanged()
			}
			controllerStates = { [unowned controllerManager] in controllerManager.controllers.map(\.state) }
			applyButtonsByPosition()
			controllerManager.updateAvailableControllers()
			knownAudioOutputs = sdl.audioOutputDevices
			observeAudioOutputs()
		}

		func setStreaming(_ streaming: Bool, isPS5: Bool) {
			let wasStreaming = isStreaming
			isStreaming = streaming
			self.isPS5 = isPS5
			if streaming {
				applyButtonsByPosition()
				if !wasStreaming {
					resetStreamInput()
					keyMap = KeyMap(stored: settings.keyMapping)
					readStreamSettings()
					feedbackSink.streamStarted(settings: settings)
					sendFeedbackState()
				}
			} else if wasStreaming {
				resetStreamInput()
				feedbackSink.streamStopped()
			}
		}

		/// Forgets the keyboard, mouse and touch input of the last stream.
		private func resetStreamInput() {
			keyboard = KeyboardMouseState()
			touchScreen = TouchScreenState()
			lastSentState = nil
			dpadTimer?.invalidate()
			dpadTimer = nil
			dpadStopTimer?.invalidate()
			dpadStopTimer = nil
			dpadTouch = DpadTouch()
			dpadRegular = true
			dpadRegularSwitched = false
		}

		/// A shortcut setting (1-based button index, 0 = none) as a button mask.
		static func shortcutMask(_ index: Int) -> UInt32 {
			index > 0 && index <= 32 ? UInt32(1) << UInt32(index - 1) : 0
		}

		private func readStreamSettings() {
			dpadTouchIncrement = settings.dpadTouchEnabled
				? UInt16(clamping: min(max(settings.dpadTouchIncrement, 0), Int(DpadTouch.maxY))) : 0
			dpadTouchShortcuts = [settings.dpadTouchShortcut1, settings.dpadTouchShortcut2,
				settings.dpadTouchShortcut3, settings.dpadTouchShortcut4].map(Self.shortcutMask)
		}

		/// The keyboard shortcut (Command+O or Control+O) asked for the stream menu. Only the
		/// keyboard opens it: no controller combo does (D4). The controller input still goes to
		/// the PlayStation while the menu is open.
		func requestStreamMenu() {
			guard isStreaming else { return }
			streamMenuRequested?()
		}

		/// A controller changed. All controller input goes to the PlayStation (D4): no button
		/// combo opens a menu and nothing moves the app UI.
		func controllerStateChanged() {
			sendFeedbackState()
		}

		/// True if all set shortcuts are pressed (the D-pad touch toggle combo).
		static func dpadShortcutPressed(_ buttons: UInt32, shortcuts: [UInt32]) -> Bool {
			shortcuts.contains { $0 != 0 } && shortcuts.allSatisfy { $0 == 0 || buttons & $0 != 0 }
		}

		/// Merges all sources and calls `onStateChanged` if the state changed
		/// (`StreamSession::SendFeedbackState`; `placeholder` is `DpadSendFeedbackState`).
		func sendFeedbackState(placeholder: Bool = false) {
			guard isStreaming else { return }
			var state = Input.merge(controllerStates() + [keyboard.state, touchScreen.state])

			if Self.dpadShortcutPressed(state.buttons, shortcuts: dpadTouchShortcuts) {
				if !dpadRegularSwitched {
					dpadRegularSwitched = true
					dpadRegular.toggle()
				}
			} else {
				dpadRegularSwitched = false
			}

			if dpadTouchIncrement > 0 && !dpadRegular && state.buttons & DpadTouch.dpadMask != 0 {
				if !placeholder {
					startDpadTimer()
					dpadStopTimer?.invalidate()
					dpadStopTimer = nil
				}
				_ = dpadTouch.step(buttons: &state.buttons, increment: dpadTouchIncrement)
			} else if dpadTouch.isTouching && dpadStopTimer == nil {
				startDpadStopTimer()
			}

			var dpadState = dpadTouch.state
			var merged = state
			chiaki_controller_state_or(&merged, &state, &dpadState)
			deliver(&merged)
		}

		/// While the D-pad is held, the touch moves every 10 ms.
		private func startDpadTimer() {
			dpadTimer?.invalidate()
			let timer = Timer(timeInterval: Self.dpadTouchUpdateInterval, repeats: true) { [weak self] _ in
				MainActor.assumeIsolated { self?.sendFeedbackState(placeholder: true) }
			}
			RunLoop.main.add(timer, forMode: .common)
			dpadTimer = timer
		}

		/// 500 ms after the D-pad is released, the finger is lifted.
		private func startDpadStopTimer() {
			let timer = Timer(timeInterval: Self.dpadTouchStopInterval, repeats: false) { [weak self] _ in
				MainActor.assumeIsolated {
					guard let self else { return }
					self.dpadStopTimer = nil
					guard self.dpadTouch.isTouching else { return }
					self.dpadTimer?.invalidate()
					self.dpadTimer = nil
					self.dpadTouch.stop()
					self.sendFeedbackState()
				}
			}
			RunLoop.main.add(timer, forMode: .common)
			dpadStopTimer = timer
		}

		private func deliver(_ state: inout ChiakiControllerState) {
			if var last = lastSentState, chiaki_controller_state_equals(&last, &state) {
				return
			}
			lastSentState = state
			onStateChanged?(state)
		}

		/// SDLRuntime's audio device list is observable. Watching it does not take the single
		/// `audioDevicesChanged` closure, which Session may need.
		private var knownAudioOutputs: [String] = []

		private func observeAudioOutputs() {
			withObservationTracking {
				_ = sdl.audioOutputDevices
			} onChange: { [weak self] in
				DispatchQueue.main.async {
					MainActor.assumeIsolated {
						guard let self else { return }
						let current = self.sdl.audioOutputDevices
						let added = current.filter { !self.knownAudioOutputs.contains($0) }
						self.knownAudioOutputs = current
						if !added.isEmpty {
							self.feedbackSink.audioOutputAdded(names: added)
						}
						self.observeAudioOutputs()
					}
				}
			}
		}

		/// `ControllerManager::SetButtonsByPos`: Nintendo pads use the position, not the label.
		private func applyButtonsByPosition() {
			SDL_SetHint(SDL_HINT_GAMECONTROLLER_USE_BUTTON_LABELS, settings.buttonsByPosition ? "0" : "1")
		}
	}
}
