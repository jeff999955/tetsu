// Tests of task I: key map, D-pad touch, merging, rumble scaling and controller mappings.
// Task F1 adds the D4 tests: all controller input goes to the PlayStation.

#if os(macOS)
import AppKit
#endif
import Foundation
import CChiaki
@testable import ChiakiMacCore

enum InputTests {
	static let all: [TestCase] = [
		TestCase("key map: each default key gives its button", keyMapDefaults),
		TestCase("key map: stored keys replace the defaults", keyMapStored),
		TestCase("keyboard: stick and trigger keys", keyboardSticks),
		TestCase("D-pad touch: positions and steps", dpadTouchPositions),
		TestCase("D-pad touch shortcuts", shortcuts),
		TestCase("D4: the old stream menu combo goes to the PlayStation and opens no menu", comboGoesToConsole),
		TestCase("D4: controller input goes on while the stream menu is open", inputWhileMenuOpen),
		TestCase("Mac input: one D-pad touch mode after the merge; keyboard D-pad keys move the touch", dpadTouchAfterMerge),
		TestCase("merge: union of buttons, larger sticks", mergeSources),
		TestCase("rumble: haptics intensity scaling", rumbleScaling),
		TestCase("DualSense effect report offsets", dualSenseEffect),
		TestCase("mapping: parse, store and build", mappingParseBuild),
		TestCase("mapping: save, load and apply round trip", mappingRoundTrip),
	]

	static let cross = CHIAKI_CONTROLLER_BUTTON_CROSS.rawValue
	static let dpadLeft = CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT.rawValue
	static let dpadRight = CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue
	static let dpadUp = CHIAKI_CONTROLLER_BUTTON_DPAD_UP.rawValue
	static let dpadDown = CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN.rawValue

	// MARK: Key map

	@MainActor
	static func keyMapDefaults() throws {
		let map = Input.KeyMap()
		// (macOS key code, characters, expected button), one line per default of settings.cpp
		let cases: [(UInt16, String?, UInt32)] = [
			(36, "\r", cross),
			(51, "\u{7f}", CHIAKI_CONTROLLER_BUTTON_MOON.rawValue),
			(42, "\\", CHIAKI_CONTROLLER_BUTTON_BOX.rawValue),
			(8, "c", CHIAKI_CONTROLLER_BUTTON_PYRAMID.rawValue),
			(123, nil, dpadLeft),
			(124, nil, dpadRight),
			(126, nil, dpadUp),
			(125, nil, dpadDown),
			(19, "2", CHIAKI_CONTROLLER_BUTTON_L1.rawValue),
			(20, "3", CHIAKI_CONTROLLER_BUTTON_R1.rawValue),
			(23, "5", CHIAKI_CONTROLLER_BUTTON_L3.rawValue),
			(22, "6", CHIAKI_CONTROLLER_BUTTON_R3.rawValue),
			(31, "o", CHIAKI_CONTROLLER_BUTTON_OPTIONS.rawValue),
			(3, "f", CHIAKI_CONTROLLER_BUTTON_SHARE.rawValue),
			(17, "t", CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue),
			(53, "\u{1b}", CHIAKI_CONTROLLER_BUTTON_PS.rawValue),
			(18, "1", Input.l2Button),
			(21, "4", Input.r2Button),
			(30, "]", Input.ButtonExt.leftXUp),
			(33, "[", Input.ButtonExt.leftXDown),
			(114, nil, Input.ButtonExt.leftYUp),
			(117, nil, Input.ButtonExt.leftYDown),
			(24, "=", Input.ButtonExt.rightXUp),
			(27, "-", Input.ButtonExt.rightXDown),
			(116, nil, Input.ButtonExt.rightYUp),
			(121, nil, Input.ButtonExt.rightYDown),
		]
		try expectEqual(cases.count, KeyNames.defaultKeys.count, "one case per default")
		for (code, chars, button) in cases {
			try expectEqual(map.button(keyCode: code, characters: chars), button, "key code \(code)")
		}
		try expectEqual(map.button(keyCode: 0, characters: "a"), nil, "an unmapped key")
		try expectEqual(Input.KeyMap.settingName(dpadLeft), "d-pad_left")
		try expectEqual(Input.KeyMap.settingName(Input.ButtonExt.leftXUp), "left_stick_right")
	}

	@MainActor
	static func keyMapStored() throws {
		try withScratchStore { store in
			store.keyMapping = ["cross": "Space", "pyramid": "Q"]
			let map = Input.KeyMap(stored: store.keyMapping)
			try expectEqual(map.button(keyCode: 49, characters: " "), cross)
			try expectEqual(map.button(keyCode: 36, characters: "\r"), nil, "Return is free now")
			try expectEqual(map.button(keyCode: 12, characters: "q"), CHIAKI_CONTROLLER_BUTTON_PYRAMID.rawValue)
			try expectEqual(map.button(keyCode: 8, characters: "c"), nil)
		}
		// The synthetic Qt fixture stores keymap.cross = "Space"
		let fixture = NSDictionary(contentsOf: TestEnvironment.fixturesURL.appendingPathComponent("com.chiaki.Chiaki.plist"))
		let stored = fixture?["keymap.cross"] as? String
		try expectEqual(stored, "Space")
		try expectEqual(Input.KeyMap(stored: ["cross": stored ?? ""]).button(forKey: "Space"), cross)
	}

	@MainActor
	static func keyboardSticks() throws {
		var k = Input.KeyboardMouseState()
		k.key(Input.ButtonExt.leftXUp, pressed: true)
		try expectEqual(k.state.left_x, 0x7fff, "left_stick_right gives +x")
		k.key(Input.ButtonExt.leftYUp, pressed: true)
		try expectEqual(k.state.left_y, -0x7fff, "left_stick_up gives -y")
		k.key(Input.ButtonExt.rightXDown, pressed: true)
		try expectEqual(k.state.right_x, -0x7fff)
		k.key(Input.l2Button, pressed: true)
		try expectEqual(k.state.l2_state, 0xff)
		k.key(cross, pressed: true)
		try expectEqual(k.state.buttons, cross, "L2 is not a button bit")
		k.key(cross, pressed: false)
		k.key(Input.ButtonExt.leftXUp, pressed: false)
		try expectEqual(k.state.buttons, 0)
		try expectEqual(k.state.left_x, 0)
	}

	// MARK: D-pad touch

	@MainActor
	static func dpadTouchPositions() throws {
		var d = Input.DpadTouch()
		var buttons = dpadLeft | cross
		try expect(d.step(buttons: &buttons, increment: 30))
		try expectEqual(buttons, cross, "the D-pad bit is taken out")
		try expectEqual(d.touchID >= 0, true)
		try expectEqual(d.x, 0, "left starts at the left edge")
		try expectEqual(d.y, 539)
		try expectEqual(d.state.touches.0.x, 0)
		try expectEqual(d.state.touches.0.y, 539)

		buttons = dpadUp
		_ = d.step(buttons: &buttons, increment: 30)
		try expectEqual(d.y, 509, "an existing touch moves by the increment")
		buttons = dpadRight
		_ = d.step(buttons: &buttons, increment: 30)
		try expectEqual(d.x, 30)
		buttons = dpadLeft
		_ = d.step(buttons: &buttons, increment: 30)
		_ = d.step(buttons: &buttons, increment: 30)
		try expectEqual(d.x, 0, "clamped at the edge")

		d.stop()
		try expect(!d.isTouching)
		try expectEqual(d.state.touches.0.id, -1)

		let starts: [(UInt32, UInt16, UInt16)] = [(dpadRight, 1920, 539), (dpadDown, 960, 1079), (dpadUp, 960, 0)]
		for (button, x, y) in starts {
			var fresh = Input.DpadTouch()
			var b = button
			_ = fresh.step(buttons: &b, increment: 30)
			try expectEqual(fresh.x, x, "start x of \(button)")
			try expectEqual(fresh.y, y, "start y of \(button)")
			b = button
			_ = fresh.step(buttons: &b, increment: 30)
			try expectEqual(fresh.x, x, "already at the edge")
			try expectEqual(fresh.y, y)
		}

		var none = cross
		try expect(!d.step(buttons: &none, increment: 30), "no D-pad, no touch")
		try expectEqual(none, cross)
	}

	@MainActor
	static func shortcuts() throws {
		#if os(macOS)
		// Input.Manager runs the D-pad touch mode with Input.DpadTouchFilter
		try expectEqual(Input.DpadTouchFilter.shortcutMask(0), 0)
		try expectEqual(Input.DpadTouchFilter.shortcutMask(9), CHIAKI_CONTROLLER_BUTTON_L1.rawValue)

		// The default D-pad touch combo: settings 9, 10, 7, 0
		let dpad = [9, 10, 7, 0].map(Input.DpadTouchFilter.shortcutMask)
		try expect(Input.DpadTouchFilter.shortcutPressed(dpad[0] | dpad[1] | dpad[2], shortcuts: dpad))
		try expect(!Input.DpadTouchFilter.shortcutPressed(dpad[0] | dpad[1], shortcuts: dpad))
		try expect(!Input.DpadTouchFilter.shortcutPressed(UInt32.max, shortcuts: [0, 0, 0, 0]), "all zero never fires")
		#else
		throw TestSkipped(reason: "the Mac's D-pad touch shortcuts (macOS only)")
		#endif
	}

	// MARK: Controller and stream menu (D4)

	#if os(macOS)
	/// A controller source without controllers: the tests set the controller state through
	/// `Input.Manager.controllerStates`. No real controller gets a report.
	@MainActor
	final class FakeControllerSource: ControllerStateSource {
		final class Sink: ControllerFeedbackSink {
			func rumble(left: UInt8, right: UInt8) {}
			func triggerEffects(_ effects: TriggerEffects) {}
			func haptics(_ samples: UnsafeBufferPointer<Int16>) {}
		}

		var onStateChanged: ((ChiakiControllerState) -> Void)?
		var streamMenuRequested: (() -> Void)?
		let feedback: ControllerFeedbackSink = Sink()
		private(set) var streaming: [Bool] = []

		func setStreaming(_ streaming: Bool, isPS5: Bool) {
			self.streaming.append(streaming)
		}
	}

	/// A streaming input manager with one fake controller. `body` gets the manager, a setter
	/// for the controller buttons, the delivered states and the count of menu requests.
	@MainActor
	static func withStreamingManager(_ body: (Input.Manager, (UInt32) -> Void, () -> [UInt32], () -> Int) throws -> Void) throws {
		try withScratchStore { store in
			// The Qt defaults of the old combo: enabled, L1+R1+L3+R3
			store.streamMenuEnabled = true
			let manager = Input.Manager(settings: store, controllers: FakeControllerSource())
			var controller = Input.idleState()
			manager.controllerStates = { return [controller] }
			var delivered: [UInt32] = []
			var menuRequests = 0
			manager.onStateChanged = { delivered.append($0.buttons) }
			manager.streamMenuRequested = { menuRequests += 1 }
			manager.setStreaming(true, isPS5: true)
			defer { manager.setStreaming(false, isPS5: false) }
			// The stream start sends one idle state; record only the presses below
			try expectEqual(delivered, [0], "the idle state at the stream start")
			delivered.removeAll()
			let press: (UInt32) -> Void = { buttons in
				controller.buttons = buttons
				manager.controllerStateChanged()
			}
			try body(manager, press, { delivered }, { menuRequests })
		}
	}
	#endif

	@MainActor
	static func comboGoesToConsole() throws {
		#if os(macOS)
		try withStreamingManager { _, press, delivered, menuRequests in
			let combo = [9, 10, 11, 12].map(Input.DpadTouchFilter.shortcutMask).reduce(0, |)
			try expectEqual(combo, CHIAKI_CONTROLLER_BUTTON_L1.rawValue | CHIAKI_CONTROLLER_BUTTON_R1.rawValue
				| CHIAKI_CONTROLLER_BUTTON_L3.rawValue | CHIAKI_CONTROLLER_BUTTON_R3.rawValue)
			press(combo)
			press(combo & ~CHIAKI_CONTROLLER_BUTTON_L1.rawValue)
			press(0)
			try expectEqual(delivered(), [combo, combo & ~CHIAKI_CONTROLLER_BUTTON_L1.rawValue, 0],
				"every combo state goes to the PlayStation")
			try expectEqual(menuRequests(), 0, "no controller combo opens the stream menu")
		}
		#else
		throw TestSkipped(reason: "Input.Manager is the Mac input (macOS only)")
		#endif
	}

	@MainActor
	static func inputWhileMenuOpen() throws {
		#if os(macOS)
		try withStreamingManager { manager, press, delivered, menuRequests in
			press(cross)
			// Command+O opens the stream menu while Cross is held
			let commandO = try unwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
				timestamp: 0, windowNumber: 0, context: nil, characters: "o", charactersIgnoringModifiers: "o",
				isARepeat: false, keyCode: 31))
			try expect(manager.handle(commandO, in: CGSize(width: 1280, height: 720)), "Command+O is used")
			try expectEqual(menuRequests(), 1, "the key shortcut opens the menu")
			press(cross | dpadUp)
			press(dpadUp)
			try expectEqual(delivered(), [cross, cross | dpadUp, dpadUp],
				"the held and new buttons go to the PlayStation, no idle state in between")
		}
		#else
		throw TestSkipped(reason: "Input.Manager and NSEvent (macOS only)")
		#endif
	}

	@MainActor
	static func dpadTouchAfterMerge() throws {
		#if os(macOS)
		try withScratchStore { store in
			store.dpadTouchEnabled = true
			store.dpadTouchIncrement = 30
			store.dpadTouchShortcut1 = 9 // L1
			store.dpadTouchShortcut2 = 0
			store.dpadTouchShortcut3 = 0
			store.dpadTouchShortcut4 = 0
			let source = FakeControllerSource()
			let manager = Input.Manager(settings: store, controllers: source)
			var controller = Input.idleState()
			manager.controllerStates = { [controller] }
			var delivered: [ChiakiControllerState] = []
			manager.onStateChanged = { delivered.append($0) }
			manager.setStreaming(true, isPS5: true)
			try expectEqual(source.streaming, [true], "the source streams with the Manager")

			// L1 on the controller switches the D-pad to touch mode
			controller.buttons = CHIAKI_CONTROLLER_BUTTON_L1.rawValue
			manager.controllerStateChanged()
			controller.buttons = 0
			manager.controllerStateChanged()

			// A keyboard D-pad key now moves the touch: no D-pad button reaches the PlayStation
			manager.keyboard.key(dpadLeft, pressed: true)
			manager.sendFeedbackState()
			let touched = try unwrap(delivered.last)
			try expectEqual(touched.buttons & dpadLeft, 0, "the D-pad bit is taken out")
			try expect(touched.touches.0.id >= 0, "a touch started")
			try expectEqual(touched.touches.0.x, 0, "left starts at the left edge")

			manager.setStreaming(false, isPS5: false)
			try expectEqual(source.streaming, [true, false])
		}
		#else
		throw TestSkipped(reason: "Input.Manager is the Mac input (macOS only)")
		#endif
	}

	static func unwrap<T>(_ value: T?, file: StaticString = #fileID, line: UInt = #line) throws -> T {
		guard let value else { throw TestFailure(description: "\(file):\(line): unexpected nil") }
		return value
	}

	// MARK: Merge

	@MainActor
	static func mergeSources() throws {
		var a = Input.idleState()
		a.buttons = cross
		a.left_x = 1000
		a.right_y = -20000
		a.l2_state = 10
		var b = Input.idleState()
		b.buttons = dpadUp
		b.left_x = -5000
		b.right_y = 300
		b.l2_state = 200
		let merged = Input.merge([a, b])
		try expectEqual(merged.buttons, cross | dpadUp)
		try expectEqual(merged.left_x, -5000, "the larger magnitude wins")
		try expectEqual(merged.right_y, -20000)
		try expectEqual(merged.l2_state, 200)
		let idle = Input.merge([])
		try expectEqual(idle.buttons, 0)
		try expectEqual(idle.touches.0.id, -1)
	}

	// MARK: Rumble

	@MainActor
	static func rumbleScaling() throws {
		#if os(macOS)
		try expectEqual(Input.scaleHapticRumble(10000, intensity: .off), 0)
		try expectEqual(Input.scaleHapticRumble(10000, intensity: .veryWeak), 2000)
		try expectEqual(Input.scaleHapticRumble(10000, intensity: .weak), 5000)
		try expectEqual(Input.scaleHapticRumble(10000, intensity: .normal), 10000)
		try expectEqual(Input.scaleHapticRumble(10000, intensity: .strong), 20000)
		try expectEqual(Input.scaleHapticRumble(10000, intensity: .veryStrong), 50000)
		try expectEqual(Input.scaleHapticRumble(40000, intensity: .veryStrong), UInt16.max, "clamped")
		try expectEqual(Input.scaleHapticRumble(200, intensity: .veryWeak), 512, "floor of 1 << 9")
		try expectEqual(Input.scaleHapticRumble(0, intensity: .strong), 0)

		// |sample| * 2 averaged per channel; 100 or less is nothing
		let quiet: [Int16] = [10, -20, 30, -40]
		try expectEqual(quiet.withUnsafeBufferPointer { Input.hapticRumbleStrength($0, intensity: .normal) }, nil)
		let loud: [Int16] = [1000, -3000, -1000, 3000]
		try expectEqual(loud.withUnsafeBufferPointer { Input.hapticRumbleStrength($0, intensity: .normal) }, 6000)
		try expectEqual(loud.withUnsafeBufferPointer { Input.hapticRumbleStrength($0, intensity: .weak) }, 3000)
		try expectEqual(loud.withUnsafeBufferPointer { Input.hapticRumbleStrength($0, intensity: .off) }, nil)
		#else
		throw TestSkipped(reason: "the SDL controller feedback (macOS only)")
		#endif
	}

	@MainActor
	static func dualSenseEffect() throws {
		#if os(macOS)
		let new = Input.DualSenseEffect.rumble(left: 200, right: 100, edge: false, firmware: 0x0300, intensity: 0x03)
		try expectEqual(new.count, 47)
		try expectEqual(new[3], 200, "left rumble")
		try expectEqual(new[2], 100, "right rumble")
		try expectEqual(new[38], 0x04, "enableBits3 for newer firmware")
		try expectEqual(new[0], 0x02)
		try expectEqual(new[1], 0x40)
		try expectEqual(new[36], 0x03, "intensity")
		let old = Input.DualSenseEffect.rumble(left: 200, right: 100, edge: false, firmware: 0x0200, intensity: 0)
		try expectEqual(old[3], 100, "older firmware halves the rumble")
		try expectEqual(old[0], 0x03)
		try expectEqual(old[38], 0)

		let left = Array(UInt8(1)...10), right = Array(UInt8(11)...20)
		let t = Input.DualSenseEffect.triggers(typeLeft: 0x21, left: left, typeRight: 0x26, right: right, intensity: 0)
		try expectEqual(t[0], 0x0c)
		try expectEqual(t[10], 0x26, "right trigger type")
		try expectEqual(Array(t[11...20]), right)
		try expectEqual(t[21], 0x21, "left trigger type")
		try expectEqual(Array(t[22...31]), left)
		#else
		throw TestSkipped(reason: "the SDL DualSense effect report (macOS only)")
		#endif
	}

	// MARK: Mappings

	static let originalMapping = "030000004c050000e60c000000010000,PS5 Controller,a:b1,b:b2,x:b0,y:b3,back:b8,dpup:h0.1,leftx:a0,platform:Mac OS X,"

	@MainActor
	static func mappingParseBuild() throws {
		#if os(macOS)
		guard let parsed = Input.SDLMapping(originalMapping) else { throw TestFailure(description: "parse failed") }
		try expectEqual(parsed.guid, "030000004c050000e60c000000010000")
		try expectEqual(parsed.type, "PS5 Controller")
		try expectEqual(parsed.mappings["a"], ["b1"])
		try expectEqual(parsed.mappings["dpup"], ["h0.1"])
		try expectEqual(parsed.mappings["platform"], ["Mac OS X"])
		try expectEqual(parsed.physicalButtons["b1"], "a")
		try expectEqual(parsed.physicalButtons["Mac OS X"], nil, "platform is not a button")
		let stored = Input.SDLMapping.storedString(type: parsed.type, mappings: parsed.mappings)
		try expectEqual(stored, "PS5 Controller,a:b1,b:b2,back:b8,dpup:h0.1,leftx:a0,platform:Mac OS X,x:b0,y:b3")
		try expectEqual(Input.SDLMapping("guid-only"), nil)

		let list = Input.upsertMapping([ControllerMapping(vidpid: "0x054c:0x0ce6", mapping: "old")], vidpid: "0x054c:0x0ce6", mapping: "new")
		try expectEqual(list, [ControllerMapping(vidpid: "0x054c:0x0ce6", mapping: "new")])
		try expectEqual(Input.upsertMapping(list, vidpid: "0x1:0x2", mapping: "x").count, 2)
		#else
		throw TestSkipped(reason: "SDL controller mappings (macOS only)")
		#endif
	}

	@MainActor
	static func mappingRoundTrip() throws {
		#if os(macOS)
		guard var parsed = Input.SDLMapping(originalMapping) else { throw TestFailure(description: "parse failed") }
		// Swap cross and circle, as the mapping screen does
		parsed.mappings["a"] = ["b2"]
		parsed.mappings["b"] = ["b1"]
		let stored = Input.SDLMapping.storedString(type: parsed.type, mappings: parsed.mappings)
		let vidpid = Input.VidPid(vendor: 0x054c, product: 0x0ce6).string
		try expectEqual(vidpid, "0x054c:0x0ce6")

		try withScratchStore { store in
			store.controllerMappings = Input.upsertMapping(store.controllerMappings, vidpid: vidpid, mapping: stored)
			let reloaded = SettingsStore(suiteName: TestEnvironment.scratchSuite)
			guard let loaded = reloaded.controllerMappings.first(where: { $0.vidpid == vidpid }) else {
				throw TestFailure(description: "mapping not stored")
			}
			try expectEqual(loaded.mapping, stored)

			// Apply: SDL gets "<guid>,<stored>"; a test GUID keeps real pads out of it
			let guid = "0300feed4c050000e60c000000010000"
			try expect(Input.addSDLMapping("\(guid),\(loaded.mapping)", guid: guid), "SDL_GameControllerAddMapping")
			guard let raw = SDL_GameControllerMappingForGUID(SDL_JoystickGetGUIDFromString(guid)) else {
				throw TestFailure(description: "SDL has no mapping: \(String(cString: SDL_GetError()))")
			}
			defer { SDL_free(raw) }
			guard let applied = Input.SDLMapping(String(cString: raw)) else { throw TestFailure(description: "SDL mapping does not parse") }
			try expectEqual(applied.guid, guid)
			try expectEqual(applied.mappings["a"], ["b2"])
			try expectEqual(applied.mappings["b"], ["b1"])
			try expectEqual(applied.mappings["dpup"], ["h0.1"])
		}
		#else
		throw TestSkipped(reason: "SDL controller mappings (macOS only)")
		#endif
	}

	// MARK: Helpers

	/// A store on the scratch domain, empty. `body` runs, then the domain is cleared.
	@MainActor
	static func withScratchStore(_ body: (SettingsStore) throws -> Void) throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		try body(SettingsStore(suiteName: TestEnvironment.scratchSuite))
	}
}
