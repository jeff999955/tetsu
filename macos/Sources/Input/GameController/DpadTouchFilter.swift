// The D-pad touch mode of the Mac (task TSK-610): a shortcut switches the D-pad between buttons
// and touchpad swipes. The same rules as `Input.Manager.sendFeedbackState` of the SDL
// source (streamsession.cpp SendFeedbackState and DpadSendFeedbackState).
//
// It builds on both platforms; only the Mac's GameController source uses it.

import Foundation
import CChiaki

extension Input {
	/// Applies the D-pad touch mode to the controller state. Main actor only.
	@MainActor
	final class DpadTouchFilter {
		/// streamsession.cpp NEW_DPAD_TOUCH_INTERVAL_MS and DPAD_TOUCH_UPDATE_INTERVAL_MS.
		static let stopInterval: TimeInterval = 0.5
		static let updateInterval: TimeInterval = 0.010

		/// 0: the D-pad touch mode is off.
		private(set) var increment: UInt16 = 0
		private(set) var shortcuts: [UInt32] = []
		private(set) var isRegular = true
		private var switched = false
		private var dpadTouch = DpadTouch()
		private var updateTimer: Timer?
		private var stopTimer: Timer?

		/// The timers call it to send the state again (`placeholder` true: a timer step).
		var resend: ((_ placeholder: Bool) -> Void)?

		init() {}

		/// Reads the D-pad touch settings (when a stream starts, as the SDL source).
		func configure(enabled: Bool, increment: Int, shortcuts: [Int]) {
			reset()
			self.increment = enabled ? UInt16(clamping: min(max(increment, 0), Int(DpadTouch.maxY))) : 0
			self.shortcuts = shortcuts.map(Self.shortcutMask)
		}

		/// Forgets the touch and stops the timers.
		func reset() {
			updateTimer?.invalidate()
			updateTimer = nil
			stopTimer?.invalidate()
			stopTimer = nil
			dpadTouch = DpadTouch()
			isRegular = true
			switched = false
		}

		/// A shortcut setting (1-based button index, 0 = none) as a button mask.
		static func shortcutMask(_ index: Int) -> UInt32 {
			index > 0 && index <= 32 ? UInt32(1) << UInt32(index - 1) : 0
		}

		/// True if all set shortcuts are pressed.
		static func shortcutPressed(_ buttons: UInt32, shortcuts: [UInt32]) -> Bool {
			shortcuts.contains { $0 != 0 } && shortcuts.allSatisfy { $0 == 0 || buttons & $0 != 0 }
		}

		/// The state to send. `placeholder`: called by the update timer, not by the controller.
		func apply(_ input: ChiakiControllerState, placeholder: Bool = false) -> ChiakiControllerState {
			var state = input
			if Self.shortcutPressed(state.buttons, shortcuts: shortcuts) {
				if !switched {
					switched = true
					isRegular.toggle()
				}
			} else {
				switched = false
			}

			if increment > 0 && !isRegular && state.buttons & DpadTouch.dpadMask != 0 {
				if !placeholder {
					startUpdateTimer()
					stopTimer?.invalidate()
					stopTimer = nil
				}
				_ = dpadTouch.step(buttons: &state.buttons, increment: increment)
			} else if dpadTouch.isTouching && stopTimer == nil {
				startStopTimer()
			}

			var dpadState = dpadTouch.state
			var merged = state
			chiaki_controller_state_or(&merged, &state, &dpadState)
			return merged
		}

		/// While the D-pad is held, the touch moves every 10 ms.
		private func startUpdateTimer() {
			updateTimer?.invalidate()
			let timer = Timer(timeInterval: Self.updateInterval, repeats: true) { [weak self] _ in
				MainActor.assumeIsolated { self?.resend?(true) }
			}
			RunLoop.main.add(timer, forMode: .common)
			updateTimer = timer
		}

		/// 500 ms after the D-pad is released, the finger is lifted.
		private func startStopTimer() {
			let timer = Timer(timeInterval: Self.stopInterval, repeats: false) { [weak self] _ in
				MainActor.assumeIsolated {
					guard let self else { return }
					self.stopTimer = nil
					guard self.dpadTouch.isTouching else { return }
					self.updateTimer?.invalidate()
					self.updateTimer = nil
					self.dpadTouch.stop()
					self.resend?(false)
				}
			}
			RunLoop.main.add(timer, forMode: .common)
			stopTimer = timer
		}
	}
}
