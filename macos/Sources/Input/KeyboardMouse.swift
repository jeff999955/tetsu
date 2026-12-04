// Keyboard, mouse and touch input of the stream view (task I3). A port of
// streamsession.cpp HandleKeyboardEvent, HandleMouse*Event, HandleTouchEvent and
// HandleDpadTouchEvent, with the key map of settings.cpp GetControllerMapping.

import AppKit
import CChiaki

extension Input {
	/// `ControllerButtonExt` of gui/include/settings.h: stick directions for the key map.
	enum ButtonExt {
		static let leftXUp: UInt32 = 1 << 18
		static let leftXDown: UInt32 = 1 << 19
		static let leftYUp: UInt32 = 1 << 20
		static let leftYDown: UInt32 = 1 << 21
		static let rightXUp: UInt32 = 1 << 22
		static let rightXDown: UInt32 = 1 << 23
		static let rightYUp: UInt32 = 1 << 24
		static let rightYDown: UInt32 = 1 << 25
		static let leftX: UInt32 = 1 << 26
		static let leftY: UInt32 = 1 << 27
		static let rightX: UInt32 = 1 << 28
		static let rightY: UInt32 = 1 << 29
		static let misc1: UInt32 = 1 << 30
	}

	static let l2Button = CHIAKI_CONTROLLER_ANALOG_BUTTON_L2.rawValue
	static let r2Button = CHIAKI_CONTROLLER_ANALOG_BUTTON_R2.rawValue

	/// The display name of a button (`Settings::GetChiakiControllerButtonName`).
	static func buttonName(_ button: UInt32) -> String {
		switch button {
		case CHIAKI_CONTROLLER_BUTTON_CROSS.rawValue: "Cross"
		case CHIAKI_CONTROLLER_BUTTON_MOON.rawValue: "Moon"
		case CHIAKI_CONTROLLER_BUTTON_BOX.rawValue: "Box"
		case CHIAKI_CONTROLLER_BUTTON_PYRAMID.rawValue: "Pyramid"
		case CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT.rawValue: "D-Pad Left"
		case CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue: "D-Pad Right"
		case CHIAKI_CONTROLLER_BUTTON_DPAD_UP.rawValue: "D-Pad Up"
		case CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN.rawValue: "D-Pad Down"
		case CHIAKI_CONTROLLER_BUTTON_L1.rawValue: "L1"
		case CHIAKI_CONTROLLER_BUTTON_R1.rawValue: "R1"
		case CHIAKI_CONTROLLER_BUTTON_L3.rawValue: "L3"
		case CHIAKI_CONTROLLER_BUTTON_R3.rawValue: "R3"
		case CHIAKI_CONTROLLER_BUTTON_OPTIONS.rawValue: "Options"
		case CHIAKI_CONTROLLER_BUTTON_SHARE.rawValue: "Share"
		case CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue: "Touchpad"
		case CHIAKI_CONTROLLER_BUTTON_PS.rawValue: "PS"
		case l2Button: "L2"
		case r2Button: "R2"
		case ButtonExt.leftXUp: "Left Stick Right"
		case ButtonExt.leftYUp: "Left Stick Up"
		case ButtonExt.rightXUp: "Right Stick Right"
		case ButtonExt.rightYUp: "Right Stick Up"
		case ButtonExt.leftXDown: "Left Stick Left"
		case ButtonExt.leftYDown: "Left Stick Down"
		case ButtonExt.rightXDown: "Right Stick Left"
		case ButtonExt.rightYDown: "Right Stick Down"
		case ButtonExt.leftX: "Left Stick X"
		case ButtonExt.leftY: "Left Stick Y"
		case ButtonExt.rightX: "Right Stick X"
		case ButtonExt.rightY: "Right Stick Y"
		case ButtonExt.misc1: "MIC"
		default: "Unknown"
		}
	}

	// MARK: - Key map

	/// The keyboard map. Keys are QKeySequence PortableText strings ("Return", "C", "Esc"),
	/// as the Qt app stores them in `keymap.<button_name>`.
	struct KeyMap: Equatable, Sendable {
		/// The `keymap.` key of a button: its name in lower case, spaces as "_".
		static func settingName(_ button: UInt32) -> String {
			KeyNames.storageName(Input.buttonName(button))
		}

		/// The key of each button.
		private(set) var keys: [UInt32: String]
		/// Key name (upper case) to button (`GetControllerMappingForDecoding`).
		private var decoding: [String: UInt32]

		/// - Parameter stored: `SettingsStore.keyMapping` (only the changed buttons).
		init(stored: [String: String] = [:]) {
			var keys: [UInt32: String] = [:]
			var decoding: [String: UInt32] = [:]
			// In button order, so a later button wins if two buttons have the same key, as in Qt
			for (button, key) in KeyNames.defaultKeys {
				let value = stored[Self.settingName(button)].flatMap { $0.isEmpty ? nil : $0 } ?? key
				keys[button] = value
				decoding[value.uppercased()] = button
			}
			self.keys = keys
			self.decoding = decoding
		}

		/// The button for a key name.
		func button(forKey name: String) -> UInt32? {
			decoding[name.uppercased()]
		}

		/// The button for a key event: special keys by key code, others by character.
		func button(keyCode: UInt16, characters: String?) -> UInt32? {
			if let names = KeyNames.specialKeys[keyCode] {
				for name in names {
					if let button = decoding[name.uppercased()] { return button }
				}
				return nil
			}
			guard let characters, characters.count == 1 else { return nil }
			return decoding[characters.uppercased()]
		}
	}

	// MARK: - Keyboard and mouse state

	/// `keyboard_state` and the mouse touch of StreamSession.
	struct KeyboardMouseState {
		var state = Input.idleState()
		var mouseTouchID: Int8 = -1

		/// `HandleKeyboardEvent` after the map lookup.
		mutating func key(_ button: UInt32, pressed: Bool) {
			let full: Int16 = 0x7fff
			switch button {
			case Input.l2Button: state.l2_state = pressed ? 0xff : 0
			case Input.r2Button: state.r2_state = pressed ? 0xff : 0
			case ButtonExt.rightYUp: state.right_y = pressed ? -full : 0
			case ButtonExt.rightYDown: state.right_y = pressed ? full : 0
			case ButtonExt.rightXUp: state.right_x = pressed ? full : 0
			case ButtonExt.rightXDown: state.right_x = pressed ? -full : 0
			case ButtonExt.leftYUp: state.left_y = pressed ? -full : 0
			case ButtonExt.leftYDown: state.left_y = pressed ? full : 0
			case ButtonExt.leftXUp: state.left_x = pressed ? full : 0
			case ButtonExt.leftXDown: state.left_x = pressed ? -full : 0
			default:
				if pressed {
					state.buttons |= button
				} else {
					state.buttons &= ~button
				}
			}
		}

		/// `HandleMousePressEvent`: buttons other than the left one are a touchpad click.
		mutating func mouseDown(left: Bool) {
			if !left {
				state.buttons |= CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue
			}
		}

		/// `HandleMouseReleaseEvent`: the left button ends the touchpad gesture.
		mutating func mouseUp(left: Bool) {
			if left && mouseTouchID >= 0 {
				chiaki_controller_state_stop_touch(&state, UInt8(mouseTouchID))
				mouseTouchID = -1
			}
			state.buttons &= ~CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue
		}

		/// `HandleMouseMoveEvent` with only the left button held: a touchpad gesture.
		/// `x` and `y` have a top-left origin in view points.
		mutating func mouseDragged(x: Double, y: Double, viewSize: CGSize, touchpad: CGSize) {
			guard viewSize.width > 0, viewSize.height > 0 else { return }
			let cx = min(max(x, 0), viewSize.width)
			let cy = min(max(y, 0), viewSize.height)
			let psx = UInt16(clamping: Int(cx * (touchpad.width / viewSize.width)))
			let psy = UInt16(clamping: Int(cy * (touchpad.height / viewSize.height)))
			if mouseTouchID >= 0 {
				chiaki_controller_state_set_touch_pos(&state, UInt8(mouseTouchID), psx, psy)
			} else {
				mouseTouchID = chiaki_controller_state_start_touch(&state, psx, psy)
			}
		}
	}

	// MARK: - Touch screen

	/// One touch point of a touch event, normalized to 0...1 with a top-left origin.
	struct TouchPoint {
		enum Phase { case began, moved, stationary, ended }
		var id: AnyHashable
		var phase: Phase
		var x: Double
		var y: Double
	}

	/// `touch_state` and the touch tracker of `HandleTouchEvent`.
	struct TouchScreenState {
		var state = Input.idleState()
		private var tracker: [AnyHashable: UInt8] = [:]
		private var lastTap: TimeInterval?

		/// - Parameter now: seconds, for the double tap (500 ms).
		mutating func handle(_ points: [TouchPoint], touchpad: CGSize, now: TimeInterval) {
			// unset touchpad (set again if the user touches the edge of the screen)
			state.buttons &= ~CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue
			for point in points {
				switch point.phase {
				case .stationary:
					continue
				case .began, .moved:
					let nx = min(max(point.x, 0), 1)
					let ny = min(max(point.y, 0), 1)
					if nx <= 0.05 || nx >= 0.95 || ny <= 0.05 || ny >= 0.95 {
						// Touching the edges of the screen is a touchpad click
						state.buttons |= CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue
					} else if tracker.isEmpty {
						// A double tap is a touchpad click
						if let lastTap, now - lastTap < 0.5 {
							state.buttons |= CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue
						}
						lastTap = now
					}
					let psx = UInt16(clamping: Int(nx * touchpad.width))
					let psy = UInt16(clamping: Int(ny * touchpad.height))
					if let id = tracker[point.id] {
						chiaki_controller_state_set_touch_pos(&state, id, psx, psy)
					} else {
						let id = chiaki_controller_state_start_touch(&state, psx, psy)
						// below zero: already too many touches
						if id >= 0 {
							tracker[point.id] = UInt8(id)
						}
					}
				case .ended:
					if let id = tracker.removeValue(forKey: point.id) {
						chiaki_controller_state_stop_touch(&state, id)
					}
				}
			}
		}
	}

	// MARK: - D-pad touch

	/// The D-pad touch mode (`HandleDpadTouchEvent`): with it on, the D-pad moves a finger on
	/// the touchpad. The timers stay in `Input.Manager`.
	struct DpadTouch {
		static let dpadMask = CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT.rawValue | CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue
			| CHIAKI_CONTROLLER_BUTTON_DPAD_UP.rawValue | CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN.rawValue
		static let maxX = UInt16(Input.controllerTouchpadMaxX)
		static let maxY = UInt16(Input.controllerTouchpadMaxY)

		/// The touch, merged into the sent state.
		var state = Input.idleState()
		private(set) var touchID: Int8 = -1
		private(set) var x: UInt16 = 0
		private(set) var y: UInt16 = 0

		var isTouching: Bool { touchID >= 0 }

		/// Takes the first pressed D-pad direction (left, right, down, up) out of `buttons` and
		/// starts the touch at that edge, or moves it by `increment`. Returns false if no
		/// D-pad direction is pressed.
		mutating func step(buttons: inout UInt32, increment: UInt16) -> Bool {
			let left = CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT.rawValue
			let right = CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue
			let down = CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN.rawValue
			let up = CHIAKI_CONTROLLER_BUTTON_DPAD_UP.rawValue
			let direction: UInt32
			if buttons & left != 0 {
				direction = left
			} else if buttons & right != 0 {
				direction = right
			} else if buttons & down != 0 {
				direction = down
			} else if buttons & up != 0 {
				direction = up
			} else {
				return false
			}
			buttons &= ~direction
			if touchID < 0 {
				// Start a new touch at the edge of the direction
				switch direction {
				case left: (x, y) = (0, Self.maxY / 2)
				case right: (x, y) = (Self.maxX, Self.maxY / 2)
				case down: (x, y) = (Self.maxX / 2, Self.maxY)
				default: (x, y) = (Self.maxX / 2, 0)
				}
				touchID = chiaki_controller_state_start_touch(&state, x, y)
				return true
			}
			switch direction {
			case left: x = x < increment ? 0 : x - increment
			case right: x = x > Self.maxX - increment ? Self.maxX : x + increment
			case down: y = y > Self.maxY - increment ? Self.maxY : y + increment
			default: y = y < increment ? 0 : y - increment
			}
			chiaki_controller_state_set_touch_pos(&state, UInt8(touchID), x, y)
			return true
		}

		/// Lifts the finger.
		mutating func stop() {
			guard touchID >= 0 else { return }
			chiaki_controller_state_stop_touch(&state, UInt8(touchID))
			touchID = -1
		}
	}

	/// The touchpad size that the console expects (streamsession.cpp PS4/PS5_TOUCHPAD_MAX_X/Y).
	static func touchpadSize(isPS5: Bool) -> CGSize {
		isPS5 ? CGSize(width: 1919, height: 1079) : CGSize(width: 1920, height: 942)
	}
}

// MARK: - Event handling

extension Input.Manager {
	/// `ControllerStateSource.handle`: keys, mouse and touches of the stream view.
	func handle(_ event: NSEvent, in viewSize: CGSize) -> Bool {
		guard isStreaming else { return false }
		switch event.type {
		case .keyDown, .keyUp:
			return handleKey(event)
		case .leftMouseDown, .rightMouseDown, .otherMouseDown:
			guard settings.mouseTouchEnabled else { return false }
			keyboard.mouseDown(left: event.type == .leftMouseDown)
			sendFeedbackState()
			return true
		case .leftMouseUp, .rightMouseUp, .otherMouseUp:
			guard settings.mouseTouchEnabled else { return false }
			keyboard.mouseUp(left: event.type == .leftMouseUp)
			sendFeedbackState()
			return true
		case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .mouseMoved:
			guard settings.mouseTouchEnabled else { return false }
			// Only the left button alone makes a touchpad gesture
			if event.type == .leftMouseDragged && NSEvent.pressedMouseButtons == 1 {
				// locationInWindow has a bottom-left origin; the stream view fills the window
				let location = event.locationInWindow
				keyboard.mouseDragged(x: location.x, y: viewSize.height - location.y, viewSize: viewSize,
					touchpad: Input.touchpadSize(isPS5: isPS5))
			}
			sendFeedbackState()
			return true
		case .gesture:
			let touches = event.touches(matching: .any, in: nil)
			guard !touches.isEmpty else { return false }
			let points = touches.map { touch -> Input.TouchPoint in
				let phase: Input.TouchPoint.Phase = switch touch.phase {
				case .began: .began
				case .moved: .moved
				case .ended, .cancelled: .ended
				default: .stationary
				}
				let p = touch.normalizedPosition
				return Input.TouchPoint(id: AnyHashable(touch.identity as! NSObject), phase: phase, x: p.x, y: 1 - p.y)
			}
			touchScreen.handle(points, touchpad: Input.touchpadSize(isPS5: isPS5), now: ProcessInfo.processInfo.systemUptime)
			sendFeedbackState()
			return true
		default:
			return false
		}
	}

	private func handleKey(_ event: NSEvent) -> Bool {
		let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
		let pressed = event.type == .keyDown
		if pressed && (flags.contains(.command) || flags.contains(.control)) {
			// Ctrl+O in Qt (Command+O on macOS) opens the stream menu
			if event.charactersIgnoringModifiers?.lowercased() == "o" {
				if !event.isARepeat {
					requestStreamMenu()
				}
				return true
			}
			// Other shortcuts (Command+S/Z/M/Q, ...) are for Session and the app
			if flags.contains(.command) {
				return false
			}
		}
		guard settings.keyboardEnabled else { return false }
		guard let button = keyMap.button(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) else {
			return false
		}
		if event.isARepeat { return true }
		keyboard.key(button, pressed: pressed)
		sendFeedbackState()
		return true
	}
}
