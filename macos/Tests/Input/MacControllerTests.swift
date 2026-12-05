// Tests of the Mac controller path (task TSK-610, docs/ipados/TSK-610-mac-controllers.md): the
// GameController source on the Mac, the DualSense HID reports and the haptic audio.
//
// The runner lists these tests through `GameControllerTests.all` (the runner is not edited).
//
// The probe runs only with CHIAKI_CONTROLLER_PROBE=1 and a connected DualSense. It measures
// what macOS gives: GameController's Core Haptics engines, IOKit HID output reports while
// GameController has the controller, and the Core Audio output devices.

import Foundation
import CChiaki
import GameController
import CoreHaptics
#if os(macOS)
import IOKit
import IOKit.hid
import CoreAudio
#endif
@testable import ChiakiMacCore

enum MacControllerTests {
	static let all: [TestCase] = [
		TestCase("MacController: probe (CHIAKI_CONTROLLER_PROBE=1)", probe),
		TestCase("MacController: HID report, USB framing", hidUSB),
		TestCase("MacController: HID report, Bluetooth framing and CRC32 (SDL bytes)", hidBluetooth),
		TestCase("MacController: HID firmware and device match", hidMatch),
		TestCase("MacController: haptic audio remix and resampling", hapticRemix),
		TestCase("MacController: haptic audio queue limit, newest wins", hapticQueue),
		TestCase("MacController: haptic audio device choice", hapticDevice),
		TestCase("MacController: fallback rules", fallbackRules),
		TestCase("MacController: sink without a controller", sinkWithoutController),
		TestCase("MacController: buttons by position", buttonsByPosition),
		TestCase("MacController: D-pad touch mode", dpadTouch),
	]

	static func skipOnIOS() throws {
		#if !os(macOS)
		throw TestSkipped(reason: "the IOKit HID and Core Audio path is macOS only")
		#endif
	}

	// MARK: - HID reports

	#if os(macOS)
	typealias Report = Input.DualSenseHIDReport

	/// A rumble effect (left 0x80, right 0x40, firmware 0x0630) and a trigger effect
	/// (left 0x21 with bytes 1...10, right 0x26 with bytes 0xA0...0xA9).
	static func rumbleEffect() -> [UInt8] {
		Input.DualSenseEffect.rumble(left: 0x80, right: 0x40, edge: false, firmware: 0x0630, intensity: 0)
	}

	static func triggerEffect() -> [UInt8] {
		Input.DualSenseEffect.triggers(typeLeft: 0x21, left: Array(1...10), typeRight: 0x26,
			right: Array(0xA0...0xA9), intensity: 0)
	}

	static func littleEndian(_ bytes: ArraySlice<UInt8>) -> UInt32 {
		bytes.enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
	}
	#endif

	@MainActor
	static func hidUSB() throws {
		try skipOnIOS()
		#if os(macOS)
		let rumble = Report.usb(rumbleEffect())
		try expectEqual(rumble.count, 48)
		try expectEqual(rumble[0], 0x02)
		try expectEqual(Array(rumble[1...]), rumbleEffect(), "SDL: the effect at offset 1")
		try expectEqual(rumble[1], 0x02, "enable bits 1")
		try expectEqual(rumble[2], 0x40, "enable bits 2")
		try expectEqual(rumble[3], 0x40, "right motor")
		try expectEqual(rumble[4], 0x80, "left motor")
		try expectEqual(rumble[39], 0x04, "enable bits 3: new rumble (firmware >= 0x0224)")
		let trigger = Report.usb(triggerEffect())
		try expectEqual(trigger.count, 48)
		try expectEqual(trigger[1], 0x0C, "both triggers")
		try expectEqual(trigger[11], 0x26, "right trigger type")
		try expectEqual(Array(trigger[12...21]), Array(0xA0...0xA9))
		try expectEqual(trigger[22], 0x21, "left trigger type")
		try expectEqual(Array(trigger[23...32]), Array(1...10))
		#endif
	}

	@MainActor
	static func hidBluetooth() throws {
		try skipOnIOS()
		#if os(macOS)
		try expectEqual(Report.crc32(Array("123456789".utf8)), 0xCBF4_3926, "the zlib check value")
		// The CRCs were computed with Python's zlib.crc32 over 0xA2 and bytes 0...73 of the
		// report that SDL's HIDAPI_DriverPS5_InternalSendJoystickEffect builds.
		let cases: [([UInt8], UInt8, UInt32)] = [
			(rumbleEffect(), 0, 0x10CB_B1F3),
			(rumbleEffect(), 5, 0x4775_91BF),
			(triggerEffect(), 0, 0x7A9A_5F92),
			(triggerEffect(), 5, 0x2D24_7FDE),
		]
		for (effect, sequence, crc) in cases {
			let r = Report.bluetooth(effect, sequence: sequence)
			try expectEqual(r.count, 78)
			try expectEqual(r[0], 0x31)
			try expectEqual(r[1], sequence << 4, "sequence in the high nibble")
			try expectEqual(r[2], 0x10, "tag")
			try expectEqual(Array(r[3..<50]), effect, "the effect at offset 3")
			try expectEqual(Array(r[50..<74]), [UInt8](repeating: 0, count: 24))
			try expectEqual(littleEndian(r[74..<78]), crc, "CRC32, sequence \(sequence)")
		}
		// SDL sends sequence 0: the same bytes
		try expectEqual(Report.bluetooth(rumbleEffect(), sequence: 16)[1], 0, "the sequence wraps at 16")
		#endif
	}

	@MainActor
	static func hidMatch() throws {
		try skipOnIOS()
		#if os(macOS)
		var feature = [UInt8](repeating: 0, count: 64)
		feature[0] = 0x20
		feature[44] = 0x30
		feature[45] = 0x06
		try expectEqual(Report.firmware(fromFeatureReport: feature), 0x0630)
		try expectEqual(Report.firmware(fromFeatureReport: Array(feature.prefix(45))), 0, "too short: 0")

		typealias C = Input.DualSenseHIDCandidate
		let usb = C(productID: 0x0CE6, locationID: 0x0200, transport: "USB")
		let bt = C(productID: 0x0CE6, locationID: 0x0100, transport: "Bluetooth")
		let edge = C(productID: 0x0DF2, locationID: 0x0300, transport: "USB")
		let match = Input.DualSenseHIDMatch.match
		try expect(match(false, 0, 1, [usb]) == usb, "one candidate")
		try expect(match(false, 0, 1, [usb, edge]) == usb, "one of the kind")
		try expect(match(true, 0, 1, [usb, edge]) == edge, "the Edge")
		try expect(match(false, 0, 2, [usb, bt]) == bt, "two: location order")
		try expect(match(false, 1, 2, [usb, bt]) == usb, "two: location order")
		try expect(match(false, 0, 3, [usb, bt]) == nil, "counts differ: GameController")
		try expect(match(false, 0, 1, []) == nil, "none")
		try expect(match(true, 0, 1, [usb]) == nil, "no Edge")
		#endif
	}

	// MARK: - Haptic audio

	@MainActor
	static func hapticRemix() throws {
		try skipOnIOS()
		#if os(macOS)
		var converter = Input.HapticAudioConverter()
		let input: [Int16] = [1600, -3200, 1600, -3200]
		let out = input.withUnsafeBufferPointer { converter.convert($0, scale: 1) }
		try expectEqual(out.count, 2 * 16 * 4, "16 frames of 4 channels per input frame")
		for f in 0..<32 {
			try expectEqual(out[4 * f], 0, "channel 1 silent")
			try expectEqual(out[4 * f + 1], 0, "channel 2 silent")
		}
		// From the previous frame (0) up to the first frame, then flat
		try expectEqual(out[2], 100)
		try expectEqual(out[3], -200)
		try expectEqual(out[4 * 15 + 2], 1600)
		try expectEqual(out[4 * 15 + 3], -3200)
		try expectEqual(out[4 * 31 + 2], 1600)
		try expectEqual(out[4 * 31 + 3], -3200)
		// The next packet starts from the last frame: flat
		let next = input.withUnsafeBufferPointer { converter.convert($0, scale: 1) }
		try expectEqual(next[2], 1600)
		// The haptic override scales and clamps
		var scaled = Input.HapticAudioConverter()
		let loud: [Int16] = [20000, -20000]
		let big = loud.withUnsafeBufferPointer { scaled.convert($0, scale: 2) }
		try expectEqual(big[4 * 15 + 2], Int16.max)
		try expectEqual(big[4 * 15 + 3], Int16.min)
		var half = Input.HapticAudioConverter()
		let small = loud.withUnsafeBufferPointer { half.convert($0, scale: 0.5) }
		try expectEqual(small[4 * 15 + 2], 10000)
		#endif
	}

	@MainActor
	static func hapticQueue() throws {
		try skipOnIOS()
		#if os(macOS)
		try expectEqual(Input.HapticAudioQueue.defaultLimit, 11520, "60 ms of 4-channel 48 kHz, as SDL")
		var queue = Input.HapticAudioQueue(limit: 10)
		queue.push([1, 2, 3, 4, 5, 6])
		queue.push([7, 8, 9, 10, 11, 12]) // 6 waiting, not over the limit: append
		try expectEqual(queue.count, 12)
		queue.push([13, 14]) // 12 waiting, over the limit: the old ones go
		try expectEqual(queue.count, 2)
		var out = [Int16](repeating: -1, count: 4)
		let n = out.withUnsafeMutableBufferPointer { queue.pop(into: $0) }
		try expectEqual(n, 2)
		try expectEqual(out, [13, 14, 0, 0], "the newest, then silence")
		try expectEqual(queue.count, 0)
		// Partial reads keep the order
		queue.push([1, 2, 3])
		var two = [Int16](repeating: 0, count: 2)
		_ = two.withUnsafeMutableBufferPointer { queue.pop(into: $0) }
		try expectEqual(two, [1, 2])
		queue.push([4])
		_ = two.withUnsafeMutableBufferPointer { queue.pop(into: $0) }
		try expectEqual(two, [3, 4])
		#endif
	}

	@MainActor
	static func hapticDevice() throws {
		try skipOnIOS()
		#if os(macOS)
		typealias D = Input.AudioOutputInfo
		let speakers = D(id: 1, name: "MacBook Pro Speakers", channels: 2)
		let stereo = D(id: 2, name: "DualSense Wireless Controller", channels: 2)
		let quad = D(id: 3, name: "DualSense Wireless Controller", channels: 4)
		let needle = Input.Feedback.dualSenseAudioNeedle
		try expect(Input.HapticAudioDevices.pick([speakers, stereo, quad], needle: needle) == quad, "4 channels first")
		try expect(Input.HapticAudioDevices.pick([speakers, stereo], needle: needle) == stereo, "else the first by name")
		try expect(Input.HapticAudioDevices.pick([speakers], needle: needle) == nil, "none")
		#endif
	}

	// MARK: - Rules

	@MainActor
	static func fallbackRules() throws {
		try skipOnIOS()
		#if os(macOS)
		typealias R = Input.MacFeedbackRules
		try expectEqual(R.outputRoute(isDualSense: true, hidOpen: true), .hid)
		try expectEqual(R.outputRoute(isDualSense: true, hidOpen: false), .gameController, "HID failed")
		try expectEqual(R.outputRoute(isDualSense: false, hidOpen: false), .gameController, "other controllers")
		try expectEqual(R.outputRoute(isDualSense: false, hidOpen: true), .gameController)

		try expectEqual(R.hapticsRoute(active: true, audioOpen: true, intensity: .off, hasRumbleTarget: true), .audio,
			"the audio device wins, whatever the intensity")
		try expectEqual(R.hapticsRoute(active: true, audioOpen: false, intensity: .normal, hasRumbleTarget: true), .rumble,
			"Bluetooth: haptics to rumble")
		try expectEqual(R.hapticsRoute(active: true, audioOpen: false, intensity: .off, hasRumbleTarget: true), .drop,
			"Rumble haptics intensity Off")
		try expectEqual(R.hapticsRoute(active: true, audioOpen: false, intensity: .strong, hasRumbleTarget: false), .drop,
			"no controller")
		try expectEqual(R.hapticsRoute(active: false, audioOpen: true, intensity: .normal, hasRumbleTarget: true), .drop,
			"no stream")

		try expect(R.mayRetryHaptics(isDualSense: true, isBluetooth: false, attempt: 0), "USB: retry")
		try expect(R.mayRetryHaptics(isDualSense: true, isBluetooth: false, attempt: 6), "the last delay")
		try expect(!R.mayRetryHaptics(isDualSense: true, isBluetooth: false, attempt: 7), "the delays are used up")
		try expect(!R.mayRetryHaptics(isDualSense: true, isBluetooth: true, attempt: 0), "Bluetooth: no audio device")
		try expect(!R.mayRetryHaptics(isDualSense: false, isBluetooth: false, attempt: 0), "no DualSense")
		try expectEqual(Input.Feedback.retryDelaysMs, [500, 1000, 1000, 2000, 2000, 4000, 4000])
		#endif
	}

	/// No controller attached and no stream: nothing is sent and nothing crashes.
	@MainActor
	static func sinkWithoutController() throws {
		try skipOnIOS()
		#if os(macOS)
		// No GameControllerSource here: it would pick a connected controller.
		let sink = Input.MacControllerFeedback()
		sink.attach(nil)
		sink.rumble(left: 255, right: 255)
		sink.triggerEffects(Input.MacControllerFeedback.triggersOff)
		let samples: [Int16] = [1000, 1000, 2000, 2000]
		samples.withUnsafeBufferPointer { sink.haptics($0) }
		try expect(!sink.isActive)
		try expect(sink.hid == nil)
		try expect(!sink.hapticAudio.isOpen)
		#endif
	}

	// MARK: - Source rules (both platforms)

	@MainActor
	static func buttonsByPosition() throws {
		var s = GameControllerTests.Snapshot()
		s.cross = true // GameController buttonA: the button labelled A
		s.square = true // buttonX
		var labels = s
		Input.applyButtonsByPosition(&labels, productCategory: "Switch Pro Controller", byPosition: false)
		try expect(labels == s, "labels (default): unchanged")
		var position = s
		Input.applyButtonsByPosition(&position, productCategory: "Switch Pro Controller", byPosition: true)
		try expect(position.circle && !position.cross, "A (east) is Circle")
		try expect(position.triangle && !position.square, "X (north) is Triangle")
		var pair = s
		Input.applyButtonsByPosition(&pair, productCategory: "Nintendo Switch Joy-Con (L/R)", byPosition: true)
		try expect(pair.circle && !pair.cross, "Joy-Con pair")
		var ds = s
		Input.applyButtonsByPosition(&ds, productCategory: "DualSense", byPosition: true)
		try expect(ds == s, "a PlayStation pad does not change")
	}

	@MainActor
	static func dpadTouch() throws {
		let right = CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue
		let l1 = CHIAKI_CONTROLLER_BUTTON_L1.rawValue
		let r1 = CHIAKI_CONTROLLER_BUTTON_R1.rawValue
		try expectEqual(Input.DpadTouchFilter.shortcutMask(5), UInt32(1) << 4)
		try expectEqual(Input.DpadTouchFilter.shortcutMask(0), 0)
		let filter = Input.DpadTouchFilter()
		defer { filter.reset() }
		// A shortcut setting is the 1-based bit index of the button
		let l1Index = l1.trailingZeroBitCount + 1, r1Index = r1.trailingZeroBitCount + 1
		try expectEqual(Input.DpadTouchFilter.shortcutMask(l1Index), l1)
		try expectEqual(Input.DpadTouchFilter.shortcutMask(r1Index), r1)
		filter.configure(enabled: true, increment: 30, shortcuts: [l1Index, r1Index, 0, 0])
		var state = Input.idleState()
		state.buttons = right
		var out = filter.apply(state)
		try expectEqual(out.buttons, right, "regular D-pad first")
		try expectEqual(out.touches.0.id, -1)
		state.buttons = l1 | r1
		_ = filter.apply(state)
		try expect(!filter.isRegular, "the shortcut switches to touch mode")
		state.buttons = l1 | r1
		_ = filter.apply(state)
		try expect(!filter.isRegular, "held: no second switch")
		state.buttons = right
		out = filter.apply(state)
		try expectEqual(out.buttons & right, 0, "the D-pad becomes a touch")
		try expect(out.touches.0.id >= 0, "a finger is down")
		try expectEqual(out.touches.0.x, UInt16(Input.controllerTouchpadMaxX), "starts at the right edge")
		// Off: the D-pad stays a D-pad
		let off = Input.DpadTouchFilter()
		off.configure(enabled: false, increment: 30, shortcuts: [l1Index, r1Index, 0, 0])
		state.buttons = l1 | r1
		_ = off.apply(state)
		state.buttons = right
		try expectEqual(off.apply(state).buttons, right)
		off.reset()
	}

	// MARK: - Probe

	@MainActor
	static func probe() throws {
		guard ProcessInfo.processInfo.environment["CHIAKI_CONTROLLER_PROBE"] == "1" else {
			throw TestSkipped(reason: "set CHIAKI_CONTROLLER_PROBE=1 and connect a DualSense")
		}
		#if os(macOS)
		print("PROBE begin")
		let controller = probeGameController()
		probeHID(gameControllerHasIt: controller != nil)
		if let controller, controller.extendedGamepad is GCDualSenseGamepad {
			// The sink's own open (DualSenseHID.swift): match, shared open, firmware. No report.
			switch Input.DualSenseHIDDevice.open(for: controller) {
			case .success(let device):
				out(String(format: "Sink HID open: ok, %@, product 0x%04x, firmware 0x%04x",
					device.isBluetooth ? "Bluetooth" : "USB", device.candidate.productID, device.firmware))
				device.close()
			case .failure(let failure):
				out("Sink HID open: \(failure)")
			}
		}
		probeCoreAudio()
		// The sink's haptic audio output (HapticAudio.swift). Nothing is pushed: it plays silence.
		let audio = Input.HapticAudioOutput()
		let opened = audio.open(needle: Input.Feedback.dualSenseAudioNeedle)
		out("Sink haptic audio open: \(opened ? "ok" : "failed"), device \"\(audio.deviceName ?? "-")\", isOpen=\(audio.isOpen)")
		spin(seconds: 0.3)
		audio.close()
		out("Sink haptic audio closed: isOpen=\(audio.isOpen)")
		print("PROBE end")
		#else
		throw TestSkipped(reason: "the probe is for macOS")
		#endif
	}

	#if os(macOS)
	static func out(_ line: String) {
		print("PROBE \(line)")
	}

	static func describe(_ error: Error) -> String {
		let e = error as NSError
		var s = "\(e.domain) \(e.code)"
		if let under = e.userInfo[NSUnderlyingErrorKey] as? NSError {
			s += " (underlying \(under.domain) \(under.code))"
		}
		return s
	}

	/// Runs the main run loop until `done` or the timeout.
	@MainActor
	static func spin(seconds: Double, until done: () -> Bool = { false }) {
		let end = Date().addingTimeInterval(seconds)
		while Date() < end && !done() {
			RunLoop.main.run(until: Date().addingTimeInterval(0.05))
		}
	}

	// MARK: GameController

	@MainActor
	static func probeGameController() -> GCController? {
		GCController.shouldMonitorBackgroundEvents = true
		spin(seconds: 5) { !GCController.controllers().isEmpty }
		let controllers = GCController.controllers()
		out("GC controllers: \(controllers.count)")
		var dualSense: GCController?
		for c in controllers {
			let isDS = c.extendedGamepad is GCDualSenseGamepad
			out("GC controller: name=\"\(c.vendorName ?? "?")\" category=\"\(c.productCategory)\" dualSense=\(isDS) haptics=\(c.haptics != nil)")
			if isDS && dualSense == nil { dualSense = c }
		}
		guard let c = dualSense ?? controllers.first else {
			out("GC: no controller")
			return nil
		}
		guard let haptics = c.haptics else {
			out("GC haptics: nil")
			return c
		}
		let supported = haptics.supportedLocalities.map(\.rawValue).sorted()
		out("GC haptics localities: \(supported)")
		let localities: [GCHapticsLocality] = [.default, .all, .handles, .leftHandle, .rightHandle, .triggers,
			.leftTrigger, .rightTrigger]
		for locality in localities {
			probeEngine(haptics, locality)
		}
		return c
	}

	@MainActor
	static func probeEngine(_ haptics: GCDeviceHaptics, _ locality: GCHapticsLocality) {
		let name = "GC engine \(locality.rawValue):"
		guard let engine = haptics.createEngine(withLocality: locality) else {
			out("\(name) createEngine nil")
			return
		}
		do {
			try engine.start()
		} catch {
			out("\(name) createEngine ok, start() error \(describe(error))")
			return
		}
		do {
			let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
				CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
				CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
			], relativeTime: 0, duration: 0.3)
			let pattern = try CHHapticPattern(events: [event], parameters: [])
			let player = try engine.makePlayer(with: pattern)
			try player.start(atTime: CHHapticTimeImmediate)
			spin(seconds: 0.4)
			out("\(name) createEngine ok, start() ok, 0.3 s player ok")
		} catch {
			out("\(name) createEngine ok, start() ok, player error \(describe(error))")
		}
		engine.stop(completionHandler: nil)
	}

	// MARK: IOKit HID

	static let sonyVendor = 0x054C
	static let dualSenseProducts = [0x0CE6, 0x0DF2]

	static func hidProperty(_ device: IOHIDDevice, _ key: String) -> Any? {
		IOHIDDeviceGetProperty(device, key as CFString)
	}

	/// zlib's CRC-32 (the one SDL_crc32 computes).
	static func crc32(_ bytes: [UInt8], seed: UInt32 = 0) -> UInt32 {
		var crc = ~seed
		for b in bytes {
			crc ^= UInt32(b)
			for _ in 0..<8 {
				crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1)))
			}
		}
		return ~crc
	}

	/// A rumble-0 effect report. Framing from SDL's SDL_hidapi_ps5.c
	/// (HIDAPI_DriverPS5_InternalSendJoystickEffect; zlib licence, (c) Sam Lantinga).
	static func rumbleZeroReport(bluetooth: Bool) -> [UInt8] {
		var effect = [UInt8](repeating: 0, count: 47)
		effect[0] = 0x02 // enable bits 1: rumble emulation off (fine rumble)
		effect[1] = 0x40 // enable bits 2: motor power (intensity)
		effect[38] = 0x04 // enable bits 3: improved rumble
		if bluetooth {
			var data = [UInt8](repeating: 0, count: 78)
			data[0] = 0x31
			data[1] = 0x00 // sequence << 4
			data[2] = 0x10 // tag
			data.replaceSubrange(3..<(3 + effect.count), with: effect)
			let crc = crc32(Array(data[0..<74]), seed: crc32([0xA2]))
			for i in 0..<4 { data[74 + i] = UInt8(truncatingIfNeeded: crc >> (8 * UInt32(i))) }
			return data
		}
		return [0x02] + effect
	}

	static func probeHID(gameControllerHasIt: Bool) {
		out("HID: GameController has the controller: \(gameControllerHasIt)")
		let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
		let matches = dualSenseProducts.map {
			[kIOHIDVendorIDKey: sonyVendor, kIOHIDProductIDKey: $0] as CFDictionary
		}
		IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
		let openManager = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
		out(String(format: "HID: IOHIDManagerOpen 0x%08x", UInt32(bitPattern: openManager)))
		let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
		out("HID: DualSense devices found: \(devices.count)")
		for device in devices {
			let product = hidProperty(device, kIOHIDProductKey) as? String ?? "?"
			let pid = hidProperty(device, kIOHIDProductIDKey) as? Int ?? 0
			let transport = hidProperty(device, kIOHIDTransportKey) as? String ?? "?"
			let maxOut = hidProperty(device, kIOHIDMaxOutputReportSizeKey) as? Int ?? 0
			let usagePage = hidProperty(device, kIOHIDPrimaryUsagePageKey) as? Int ?? 0
			let usage = hidProperty(device, kIOHIDPrimaryUsageKey) as? Int ?? 0
			out(String(format: "HID device: \"%@\" product=0x%04x transport=%@ maxOutputReport=%d usage=%d/%d",
				product, pid, transport, maxOut, usagePage, usage))
			let openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
			out(String(format: "HID: IOHIDDeviceOpen (not seized) 0x%08x", UInt32(bitPattern: openResult)))
			guard openResult == kIOReturnSuccess else { continue }
			// SDL reads the firmware version from feature report 0x20, bytes 44 and 45
			var feature = [UInt8](repeating: 0, count: 64)
			feature[0] = 0x20
			var featureLength = feature.count
			let getResult = feature.withUnsafeMutableBufferPointer {
				IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0x20, $0.baseAddress!, &featureLength)
			}
			let firmware = featureLength >= 46 ? Int(feature[44]) | Int(feature[45]) << 8 : -1
			out(String(format: "HID: IOHIDDeviceGetReport feature 0x20 0x%08x, %d bytes, firmware 0x%04x",
				UInt32(bitPattern: getResult), featureLength, firmware))
			let bluetooth = transport.lowercased().contains("bluetooth")
			let report = rumbleZeroReport(bluetooth: bluetooth)
			let setResult = report.withUnsafeBufferPointer {
				IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]), $0.baseAddress!, report.count)
			}
			out(String(format: "HID: IOHIDDeviceSetReport output 0x%02x (%d bytes, rumble 0) 0x%08x",
				report[0], report.count, UInt32(bitPattern: setResult)))
			IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
		}
		IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
	}

	// MARK: Core Audio

	static func audioProperty<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
		scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ type: T.Type) -> [T] {
		var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
		var size: UInt32 = 0
		guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
		let count = Int(size) / MemoryLayout<T>.stride
		let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
		defer { raw.deallocate() }
		guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, raw) == noErr else { return [] }
		let typed = raw.bindMemory(to: T.self, capacity: count)
		return Array(UnsafeBufferPointer(start: typed, count: count))
	}

	static func audioString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
		var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
			mElement: kAudioObjectPropertyElementMain)
		var value: Unmanaged<CFString>?
		var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
		guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return "?" }
		return value.takeRetainedValue() as String
	}

	static func outputChannels(_ device: AudioObjectID) -> Int {
		var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
			mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
		var size: UInt32 = 0
		guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
		let list = AudioBufferList.allocate(maximumBuffers: Int(size) / MemoryLayout<AudioBuffer>.stride + 1)
		defer { free(list.unsafeMutablePointer) }
		guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, list.unsafeMutablePointer) == noErr else { return 0 }
		return list.reduce(0) { $0 + Int($1.mNumberChannels) }
	}

	static func probeCoreAudio() {
		let devices = audioProperty(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices, AudioObjectID.self)
		out("Audio devices: \(devices.count)")
		for device in devices {
			let channels = outputChannels(device)
			guard channels > 0 else { continue }
			let name = audioString(device, kAudioObjectPropertyName)
			let uid = audioString(device, kAudioDevicePropertyDeviceUID)
			let nominal = audioProperty(device, kAudioDevicePropertyNominalSampleRate, Float64.self).first ?? 0
			let rates = audioProperty(device, kAudioDevicePropertyAvailableNominalSampleRates, AudioValueRange.self)
				.map { $0.mMinimum == $0.mMaximum ? "\(Int($0.mMinimum))" : "\(Int($0.mMinimum))-\(Int($0.mMaximum))" }
			let isDS = name.contains("Wireless Controller")
			out("Audio output: \"\(name)\" uid=\"\(uid)\" channels=\(channels) rate=\(Int(nominal)) rates=\(rates)\(isDS ? " <- DualSense" : "")")
		}
	}
	#endif
}
