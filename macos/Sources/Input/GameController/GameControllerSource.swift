// The controller input through the GameController framework (task TSK-604, docs/ipados/README.md
// CON-605). It builds on macOS and iOS: `Backends.makeInput` uses it on iOS, and wave 3
// uses it on the Mac.
//
// The mapping follows the SDL path (Platform/macOS/Input/ControllerManager.swift) and SDL's
// own GameController driver (SDL_mfijoystick.m), so lib/ gets the same values on both.
// The Mac adds, behind `#if os(macOS)`: background events, buttons by position, the D-pad
// touch mode and the factory `Input.makeMacControllerSource` (task TSK-610).

import Foundation
import GameController
import CChiaki

extension Input {
	// MARK: - Snapshot and mapping (pure, tested)

	/// The values of one gamepad at one moment, in GameController units. Tests make it by hand.
	struct GamepadSnapshot: Equatable {
		var cross = false, circle = false, square = false, triangle = false
		var l1 = false, r1 = false, l3 = false, r3 = false
		var dpadUp = false, dpadDown = false, dpadLeft = false, dpadRight = false
		/// `buttonMenu` (Options), `buttonOptions` (Create), `buttonHome` (PS).
		var options = false, create = false, ps = false
		var touchpadClick = false
		/// -1 to 1, y up (GameController convention).
		var leftX: Float = 0, leftY: Float = 0, rightX: Float = 0, rightY: Float = 0
		/// 0 to 1.
		var l2: Float = 0, r2: Float = 0
		/// The two touchpad fingers, -1 to 1, y up. Nil: no finger.
		var touches: [SIMD2<Float>?] = [nil, nil]
		/// Nil when this snapshot carries no new motion sample.
		var motion: Motion?

		struct Motion: Equatable {
			/// `GCMotion.acceleration` (gravity plus user acceleration) in G.
			var acceleration: SIMD3<Double>
			/// `GCMotion.rotationRate` in rad/s.
			var rotationRate: SIMD3<Double>
		}
	}

	/// Turns snapshots into `ChiakiControllerState`. It keeps the touch IDs and the motion
	/// tracker between snapshots, as `Input.Controller` does for SDL.
	struct GamepadStateMapper {
		private(set) var state = Input.idleState()
		private var touchIDs: [UInt8?] = [nil, nil]
		private var orientation = OrientationTracker()
		private var accelZero = AccelNewZero()

		init() {
			accelZero.setInactive(realAccel: false)
		}

		/// Applies a snapshot and returns the new state. `timestampUs` is the motion time.
		mutating func apply(_ s: GamepadSnapshot, timestampUs: UInt32) -> ChiakiControllerState {
			state.buttons = Self.buttons(s)
			state.l2_state = Self.trigger(s.l2)
			state.r2_state = Self.trigger(s.r2)
			state.left_x = Self.axis(s.leftX)
			state.left_y = Self.axis(-s.leftY)
			state.right_x = Self.axis(s.rightX)
			state.right_y = Self.axis(-s.rightY)
			applyTouches(s.touches)
			if let motion = s.motion {
				let m = Self.motion(motion)
				orientation.update(gx: m.gyro.x, gy: m.gyro.y, gz: m.gyro.z, ax: m.accel.x, ay: m.accel.y, az: m.accel.z,
					accelZero: accelZero, accelZeroApplied: false, timestampUs: timestampUs)
				orientation.apply(to: &state)
			}
			return state
		}

		/// Lifts all fingers (a controller went away).
		mutating func releaseTouches() {
			applyTouches([nil, nil])
		}

		private mutating func applyTouches(_ touches: [SIMD2<Float>?]) {
			for finger in 0..<touchIDs.count {
				let point = finger < touches.count ? touches[finger] : nil
				switch (point, touchIDs[finger]) {
				case (let p?, nil):
					let (x, y) = Self.touchPosition(p)
					let id = chiaki_controller_state_start_touch(&state, x, y)
					if id >= 0 { touchIDs[finger] = UInt8(id) }
				case (let p?, let id?):
					let (x, y) = Self.touchPosition(p)
					chiaki_controller_state_set_touch_pos(&state, id, x, y)
				case (nil, let id?):
					chiaki_controller_state_stop_touch(&state, id)
					touchIDs[finger] = nil
				case (nil, nil):
					break
				}
			}
		}

		/// The PlayStation button mask (`Input.psButton(for:)` of the SDL path).
		static func buttons(_ s: GamepadSnapshot) -> UInt32 {
			let pairs: [(Bool, ChiakiControllerButton)] = [
				(s.cross, CHIAKI_CONTROLLER_BUTTON_CROSS),
				(s.circle, CHIAKI_CONTROLLER_BUTTON_MOON),
				(s.square, CHIAKI_CONTROLLER_BUTTON_BOX),
				(s.triangle, CHIAKI_CONTROLLER_BUTTON_PYRAMID),
				(s.dpadLeft, CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT),
				(s.dpadRight, CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT),
				(s.dpadUp, CHIAKI_CONTROLLER_BUTTON_DPAD_UP),
				(s.dpadDown, CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN),
				(s.l1, CHIAKI_CONTROLLER_BUTTON_L1),
				(s.r1, CHIAKI_CONTROLLER_BUTTON_R1),
				(s.l3, CHIAKI_CONTROLLER_BUTTON_L3),
				(s.r3, CHIAKI_CONTROLLER_BUTTON_R3),
				(s.options, CHIAKI_CONTROLLER_BUTTON_OPTIONS),
				(s.create, CHIAKI_CONTROLLER_BUTTON_SHARE),
				(s.touchpadClick, CHIAKI_CONTROLLER_BUTTON_TOUCHPAD),
				(s.ps, CHIAKI_CONTROLLER_BUTTON_PS),
			]
			return pairs.reduce(0) { $1.0 ? $0 | $1.1.rawValue : $0 }
		}

		/// -1...1 to the SDL axis range -32767...32767. The caller negates y (SDL y is down).
		static func axis(_ v: Float) -> Int16 {
			Int16((min(max(v, -1), 1) * 32767).rounded())
		}

		/// 0...1 to 0...255 (SDL: the axis value >> 7).
		static func trigger(_ v: Float) -> UInt8 {
			UInt8((min(max(v, 0), 1) * 255).rounded())
		}

		/// A touchpad finger (-1...1, y up) to the touch fields (0...maxX, 0...maxY, y down),
		/// as SDL_mfijoystick.m and `handleTouchpad` do.
		static func touchPosition(_ p: SIMD2<Float>) -> (UInt16, UInt16) {
			let x = (1 + p.x) * 0.5
			let y = 1 - (1 + p.y) * 0.5
			return (UInt16(clamping: Int(x * Input.controllerTouchpadMaxX)),
				UInt16(clamping: Int(y * Input.controllerTouchpadMaxY)))
		}

		/// GCMotion to the SDL sensor frame and units that lib/ expects (SDL_mfijoystick.m):
		/// gyro (x, z, -y) in rad/s; accel -(x, y, z) in G. SDL multiplies by G and
		/// `handleSensor` divides by G again, so G stays. A pad at rest with GC gravity
		/// (0, -1, 0) gives accel (0, 1, 0), the rest value of
		/// `AccelNewZero.setInactive(realAccel: true)`.
		static func motion(_ m: GamepadSnapshot.Motion) -> (gyro: SIMD3<Float>, accel: SIMD3<Float>) {
			let r = m.rotationRate, a = m.acceleration
			return (SIMD3(Float(r.x), Float(r.z), Float(-r.y)), SIMD3(Float(-a.x), Float(-a.y), Float(-a.z)))
		}
	}

	/// Nintendo pads with the A/B and X/Y labels swapped (SDL_mfijoystick.m
	/// `has_nintendo_buttons`). GameController reports them by label: `buttonA` is the
	/// button labelled A, on the east side.
	static let nintendoLabelCategories: Set<String> = ["Switch Pro Controller", "Nintendo Switch Joy-Con (L/R)"]

	/// The "buttons by position" setting (`ControllerManager::SetButtonsByPos`). Off (the
	/// default): the labels count, as GameController gives them. On: a Nintendo pad's
	/// buttons count by position, so the east button (A) is Circle and the south button
	/// (B) is Cross, as on a PlayStation pad.
	static func applyButtonsByPosition(_ s: inout GamepadSnapshot, productCategory: String, byPosition: Bool) {
		guard byPosition, nintendoLabelCategories.contains(productCategory) else { return }
		swap(&s.cross, &s.circle)
		swap(&s.square, &s.triangle)
	}

	/// A touchpad finger, or nil. Like SDL, (0, 0) counts as no finger.
	static func touchPoint(_ pad: GCControllerDirectionPad) -> SIMD2<Float>? {
		let x = pad.xAxis.value, y = pad.yAxis.value
		return x != 0 || y != 0 ? SIMD2(x, y) : nil
	}

	/// Reads a GameController gamepad into a snapshot (no motion).
	@MainActor
	static func snapshot(of gamepad: GCExtendedGamepad) -> GamepadSnapshot {
		var s = GamepadSnapshot()
		s.cross = gamepad.buttonA.isPressed
		s.circle = gamepad.buttonB.isPressed
		s.square = gamepad.buttonX.isPressed
		s.triangle = gamepad.buttonY.isPressed
		s.l1 = gamepad.leftShoulder.isPressed
		s.r1 = gamepad.rightShoulder.isPressed
		s.l3 = gamepad.leftThumbstickButton?.isPressed ?? false
		s.r3 = gamepad.rightThumbstickButton?.isPressed ?? false
		s.dpadUp = gamepad.dpad.up.isPressed
		s.dpadDown = gamepad.dpad.down.isPressed
		s.dpadLeft = gamepad.dpad.left.isPressed
		s.dpadRight = gamepad.dpad.right.isPressed
		s.options = gamepad.buttonMenu.isPressed
		s.create = gamepad.buttonOptions?.isPressed ?? false
		s.ps = gamepad.buttonHome?.isPressed ?? false
		s.leftX = gamepad.leftThumbstick.xAxis.value
		s.leftY = gamepad.leftThumbstick.yAxis.value
		s.rightX = gamepad.rightThumbstick.xAxis.value
		s.rightY = gamepad.rightThumbstick.yAxis.value
		s.l2 = gamepad.leftTrigger.value
		s.r2 = gamepad.rightTrigger.value
		if let ds = gamepad as? GCDualSenseGamepad {
			s.touchpadClick = ds.touchpadButton.isPressed
			s.touches = [touchPoint(ds.touchpadPrimary), touchPoint(ds.touchpadSecondary)]
		} else if let ds4 = gamepad as? GCDualShockGamepad {
			s.touchpadClick = ds4.touchpadButton.isPressed
			s.touches = [touchPoint(ds4.touchpadPrimary), touchPoint(ds4.touchpadSecondary)]
		}
		return s
	}

	/// The motion clock in microseconds (GCMotion has no time stamp). It wraps like SDL's.
	static func motionTimestampUs() -> UInt32 {
		UInt32(truncatingIfNeeded: UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000))
	}

	// MARK: - Source

	/// Implements `ControllerStateSource` with the GameController framework.
	///
	/// It uses one controller: the first DualSense, or the first extended gamepad if no
	/// DualSense is connected. GameController calls the handlers on the main queue
	/// (`handlerQueue`). The state goes to `onStateChanged` only while a stream runs.
	///
	/// No controller combination opens the stream menu (DEC-204, as on the Mac): all controller
	/// input goes to the PlayStation. `streamMenuRequested` is for the stream view's gesture.
	@MainActor
	final class GameControllerSource: ControllerStateSource {
		var onStateChanged: ((ChiakiControllerState) -> Void)?
		var streamMenuRequested: (() -> Void)?
		var feedback: ControllerFeedbackSink { feedbackSink }
		/// `GameControllerFeedback` on the iPad; `MacControllerFeedback` on the Mac
		/// (`Input.makeMacControllerSource`).
		let feedbackSink: any GameControllerFeedbackDriver
		let settings: SettingsStore
		#if os(macOS)
		/// The Mac's D-pad touch mode (the SDL source has it too).
		let dpadTouch = DpadTouchFilter()
		/// False when `Input.Manager` wraps this source: the Manager runs the D-pad touch mode
		/// once, after it merges the keyboard state (task TSK-612).
		var runsDpadTouch = true
		#endif

		/// The controller in use, or nil.
		private(set) var controller: GCController?
		private(set) var isStreaming = false
		private(set) var isPS5 = true
		private var mapper = GamepadStateMapper()
		private var lastSentState: ChiakiControllerState?
		private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

		init(settings: SettingsStore, feedback: any GameControllerFeedbackDriver = GameControllerFeedback()) {
			self.settings = settings
			feedbackSink = feedback
			#if os(macOS)
			GCController.shouldMonitorBackgroundEvents = settings.allowJoystickBackgroundEvents
			dpadTouch.resend = { [weak self] placeholder in
				guard let self else { return }
				self.deliver(self.mapper.state, placeholder: placeholder)
			}
			#endif
			let center = NotificationCenter.default
			for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
				observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
					MainActor.assumeIsolated { self?.selectController() }
				})
			}
			selectController()
		}

		deinit {
			for observer in observers {
				NotificationCenter.default.removeObserver(observer)
			}
		}

		func setStreaming(_ streaming: Bool, isPS5: Bool) {
			let wasStreaming = isStreaming
			isStreaming = streaming
			self.isPS5 = isPS5
			guard streaming != wasStreaming else { return }
			lastSentState = nil
			#if os(macOS)
			dpadTouch.configure(enabled: streaming && runsDpadTouch && settings.dpadTouchEnabled,
				increment: settings.dpadTouchIncrement,
				shortcuts: [settings.dpadTouchShortcut1, settings.dpadTouchShortcut2,
					settings.dpadTouchShortcut3, settings.dpadTouchShortcut4])
			#endif
			configureForStream(controller)
			if streaming {
				feedbackSink.streamStarted(settings: settings)
				deliver(mapper.state)
			} else {
				feedbackSink.streamStopped()
			}
		}

		/// The controller to use: the first DualSense, else the first extended gamepad.
		static func preferred(_ controllers: [GCController]) -> GCController? {
			controllers.first { $0.extendedGamepad is GCDualSenseGamepad }
				?? controllers.first { $0.extendedGamepad != nil }
		}

		/// A controller connected or disconnected: pick the one to use again.
		func selectController() {
			let next = Self.preferred(GCController.controllers())
			guard next !== controller else { return }
			if let old = controller {
				old.extendedGamepad?.valueChangedHandler = nil
				old.motion?.valueChangedHandler = nil
				if old.motion?.sensorsRequireManualActivation == true {
					old.motion?.sensorsActive = false
				}
				setSystemGestures(of: old, disabled: false)
				Input.log.info("GameController: \"\(old.vendorName ?? "controller")\" no longer used")
			}
			controller = next
			mapper.releaseTouches()
			feedbackSink.attach(next)
			guard let next, let gamepad = next.extendedGamepad else {
				Input.log.info("GameController: no controller connected")
				update(motion: nil)
				return
			}
			let kind = gamepad is GCDualSenseGamepad ? "DualSense" : "extended gamepad"
			Input.log.info("GameController: using \"\(next.vendorName ?? "controller")\" (\(kind))")
			next.handlerQueue = .main
			gamepad.valueChangedHandler = { [weak self] _, _ in
				MainActor.assumeIsolated { self?.update(motion: nil) }
			}
			next.motion?.valueChangedHandler = { [weak self] motion in
				let sample = GamepadSnapshot.Motion(
					acceleration: SIMD3(motion.acceleration.x, motion.acceleration.y, motion.acceleration.z),
					rotationRate: SIMD3(motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z))
				MainActor.assumeIsolated { self?.update(motion: sample) }
			}
			configureForStream(next)
			update(motion: nil)
		}

		/// While a stream runs: motion sensors on, and the PS and Create buttons go to the
		/// stream, not to the system. Off again when the stream ends.
		private func configureForStream(_ controller: GCController?) {
			guard let controller else { return }
			if let motion = controller.motion, motion.sensorsRequireManualActivation {
				motion.sensorsActive = isStreaming
			}
			setSystemGestures(of: controller, disabled: isStreaming)
		}

		/// Like SDL_mfijoystick.m: buttons bound to a system gesture give it up while used.
		private func setSystemGestures(of controller: GCController, disabled: Bool) {
			for button in controller.physicalInputProfile.buttons.values where button.isBoundToSystemGesture {
				button.preferredSystemGestureState = disabled ? .disabled : .enabled
			}
		}

		/// Reads the controller and sends the state if it changed.
		private func update(motion: GamepadSnapshot.Motion?) {
			var snapshot = GamepadSnapshot()
			if let gamepad = controller?.extendedGamepad {
				snapshot = Input.snapshot(of: gamepad)
				#if os(macOS)
				Input.applyButtonsByPosition(&snapshot, productCategory: controller?.productCategory ?? "",
					byPosition: settings.buttonsByPosition)
				#endif
			}
			snapshot.motion = motion
			let state = mapper.apply(snapshot, timestampUs: Input.motionTimestampUs())
			deliver(state)
		}

		/// `Manager.deliver`: only while streaming, and only a changed state.
		private func deliver(_ state: ChiakiControllerState, placeholder: Bool = false) {
			guard isStreaming else { return }
			#if os(macOS)
			var state = runsDpadTouch ? dpadTouch.apply(state, placeholder: placeholder) : state
			#else
			var state = state
			#endif
			if var last = lastSentState, chiaki_controller_state_equals(&last, &state) {
				return
			}
			lastSentState = state
			onStateChanged?(state)
		}
	}
}

#if os(macOS)
extension Input {
	/// The Mac's controller source after task TSK-612: GameController input, and DualSense output
	/// through IOKit HID and Core Audio (`MacControllerFeedback`). Task TSK-612 calls it from
	/// `Backends.makeInput`. `runsDpadTouch` false: the caller runs the D-pad touch mode.
	@MainActor
	static func makeMacControllerSource(settings: SettingsStore, runsDpadTouch: Bool = true) -> GameControllerSource {
		let source = GameControllerSource(settings: settings, feedback: MacControllerFeedback())
		source.runsDpadTouch = runsDpadTouch
		return source
	}
}
#endif
