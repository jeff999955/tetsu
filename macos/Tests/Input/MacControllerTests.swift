// Tests of the Mac controller path (task WI, docs/ipados/WI-mac-controllers.md): the
// GameController source on the Mac, the DualSense HID reports and the haptic audio.
//
// The runner lists these tests through `GameControllerTests.all` (the runner is not edited).
//
// The probe runs only with CHIAKI_CONTROLLER_PROBE=1 and a connected DualSense. It measures
// what macOS gives: GameController's Core Haptics engines, IOKit HID output reports while
// GameController has the controller, and the Core Audio output devices.

import Foundation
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
	]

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
		probeCoreAudio()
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
