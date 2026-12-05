// The AppKit keyboard, mouse and trackpad events of the stream view (task I3): the port of
// streamsession.cpp HandleKeyboardEvent, HandleMouse*Event and HandleTouchEvent.
//
// macOS only (docs/ipados/README.md, C4 and C5). The state types are in
// Input/KeyboardMouse.swift.

import AppKit
import CChiaki

// MARK: - Event handling

extension Input.Manager: KeyboardMouseEventHandling {
	/// `KeyboardMouseEventHandling.handle`: keys, mouse and touches of the stream view.
	func handle(_ event: NSEvent, in viewSize: CGSize) -> Bool {
		guard isStreaming else {
			if event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "o" {
				Input.log.info("Stream menu key: Input is not streaming")
			}
			return false
		}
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
		if pressed, event.charactersIgnoringModifiers?.lowercased() == "o" {
			Input.log.info("Stream menu key: flags \(flags.rawValue), command \(flags.contains(.command)), control \(flags.contains(.control))")
		}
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
