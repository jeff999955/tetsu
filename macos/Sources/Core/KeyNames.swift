// The key names of the keyboard map (decision DEC-205, task TSK-208).
//
// The key map stores each key as Qt's QKeySequence text (PortableText), as the Qt app does in
// `keymap.<button>`. SettingsUI writes these names when it captures a key. Input reads them
// when it maps a key event in the stream. Both use this one table, so they cannot drift.

import Foundation
#if os(macOS)
import AppKit
#endif

/// The QKeySequence names of macOS keys, and the default key of each controller button.
public enum KeyNames {
	/// macOS virtual key codes of the keys that have no printable character, with their Qt
	/// names. The first name is the one that a key capture writes. Input accepts every name.
	/// 114 is the Help key, which a PC keyboard's Insert key sends.
	public static let specialKeys: [UInt16: [String]] = [
		36: ["Return"], 76: ["Enter"], 52: ["Enter"], 48: ["Tab"], 49: ["Space"], 51: ["Backspace"],
		53: ["Esc"], 117: ["Del"], 114: ["Ins", "Help"], 115: ["Home"], 119: ["End"],
		116: ["PgUp"], 121: ["PgDown"], 123: ["Left"], 124: ["Right"], 125: ["Down"], 126: ["Up"],
		57: ["CapsLock"],
		122: ["F1"], 120: ["F2"], 99: ["F3"], 118: ["F4"], 96: ["F5"], 97: ["F6"], 98: ["F7"],
		100: ["F8"], 101: ["F9"], 109: ["F10"], 103: ["F11"], 111: ["F12"], 105: ["F13"],
		107: ["F14"], 113: ["F15"], 106: ["F16"], 64: ["F17"], 79: ["F18"], 80: ["F19"], 90: ["F20"],
	]

	#if os(macOS)
	/// Modifier keys: key code, the flag it sets, and the Qt name.
	///
	/// Qt on macOS maps the Command key to Qt::Key_Control ("Ctrl") and the Control key to
	/// Qt::Key_Meta ("Meta").
	public static let modifierKeys: [UInt16: (NSEvent.ModifierFlags, String)] = [
		56: (.shift, "Shift"), 60: (.shift, "Shift"),
		59: (.control, "Meta"), 62: (.control, "Meta"),
		58: (.option, "Alt"), 61: (.option, "Alt"),
		55: (.command, "Ctrl"), 54: (.command, "Ctrl"),
		57: (.capsLock, "CapsLock"),
	]
	#endif

	/// The default key of each button of the key map (settings.cpp `GetControllerMapping`),
	/// in the order of the Qt list (the button values, `1 << 0` to `1 << 25`).
	///
	/// `button` is the chiaki button value: `ChiakiControllerButton`, the analog L2 and R2
	/// buttons, and `ControllerButtonExt` of gui/include/settings.h for the stick directions.
	public static let defaultKeys: [(button: UInt32, key: String)] = [
		(1 << 0, "Return"),     // Cross
		(1 << 1, "Backspace"),  // Moon
		(1 << 2, "\\"),         // Box
		(1 << 3, "C"),          // Pyramid
		(1 << 4, "Left"),       // D-Pad Left
		(1 << 5, "Right"),      // D-Pad Right
		(1 << 6, "Up"),         // D-Pad Up
		(1 << 7, "Down"),       // D-Pad Down
		(1 << 8, "2"),          // L1
		(1 << 9, "3"),          // R1
		(1 << 10, "5"),         // L3
		(1 << 11, "6"),         // R3
		(1 << 12, "O"),         // Options
		(1 << 13, "F"),         // Share
		(1 << 14, "T"),         // Touchpad
		(1 << 15, "Esc"),       // PS
		(1 << 16, "1"),         // L2
		(1 << 17, "4"),         // R2
		(1 << 18, "]"),         // Left Stick Right
		(1 << 19, "["),         // Left Stick Left
		(1 << 20, "Ins"),       // Left Stick Up
		(1 << 21, "Del"),       // Left Stick Down
		(1 << 22, "="),         // Right Stick Right
		(1 << 23, "-"),         // Right Stick Left
		(1 << 24, "PgUp"),      // Right Stick Up
		(1 << 25, "PgDown"),    // Right Stick Down
	]

	/// The default key of a button, or nil if the button has no key in the map.
	public static func defaultKey(for button: UInt32) -> String? {
		defaultKeys.first { $0.button == button }?.key
	}

	/// The `keymap.` key of a button name: lower case, spaces as "_" (settings.cpp).
	public static func storageName(_ buttonName: String) -> String {
		buttonName.replacingOccurrences(of: " ", with: "_").lowercased()
	}

	#if os(macOS)
	/// The name that a key capture writes for an event, or nil for an event that is no key
	/// press (for example a modifier release).
	public static func name(for event: NSEvent) -> String? {
		switch event.type {
		case .flagsChanged:
			guard let (flag, name) = modifierKeys[event.keyCode] else { return nil }
			return event.modifierFlags.contains(flag) ? name : nil
		case .keyDown:
			if let name = specialKeys[event.keyCode]?.first { return name }
			guard let chars = event.characters(byApplyingModifiers: []), let first = chars.first else { return nil }
			return name(forCharacter: first)
		default:
			return nil
		}
	}
	#endif

	/// The name of a printable character: letters are upper case, other characters are
	/// themselves. Nil for white space and control characters.
	public static func name(forCharacter c: Character) -> String? {
		if c.isWhitespace || c.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
			return nil
		}
		return String(c).uppercased()
	}
}
