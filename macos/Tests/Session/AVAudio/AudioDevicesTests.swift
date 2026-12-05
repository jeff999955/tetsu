// Mac tests of the device choice of the AVAudioEngine backends (docs/ipados/TSK-611-mac-audio.md,
// step 4): the Core Audio device lists, the name lookup, the sound out on the default and on
// a named device, and the microphone blocks.
//
// No loud sound: the sound out opens at volume 0, so nothing is written and the engine plays
// silence. No permission prompt: the microphone test checks the authorization status first
// and skips unless the runner may record already. On iOS these tests skip (macOS only).

import AVFoundation
import Foundation
@testable import ChiakiMacCore

extension AVAudioTests {
	static let macDeviceTests: [TestCase] = [
		TestCase("AudioDevices: the output and input lists are not empty on this Mac", deviceLists),
		TestCase("AudioDevices: name lookup: empty, Auto and unknown give the default device", nameLookup),
		TestCase("AVAudio out (macOS): opens on the default device at volume 0", outputDefaultDevice),
		TestCase("AVAudio out (macOS): opens on a named device at volume 0", outputNamedDevice),
		TestCase("AVAudio mic (macOS): delivers blocks of bufferSize/4 S16 frames", micBlocks),
	]

	#if os(macOS)
	@MainActor static func deviceLists() throws {
		let devices = AudioDevices.shared
		devices.refresh()
		try expect(!devices.outputDevices.isEmpty, "no output device")
		try expect(!devices.inputDevices.isEmpty, "no input device")
		// SDL2's names: no empty name, no trailing space
		for name in devices.outputDevices + devices.inputDevices {
			try expect(!name.isEmpty && !name.hasSuffix(" "), "name '\(name)'")
		}
		try expectEqual(devices.outputDevices, AudioDevices.names(input: false))
		try expectEqual(devices.inputDevices, AudioDevices.names(input: true))
	}

	@MainActor static func nameLookup() throws {
		for input in [false, true] {
			guard let fallback = AudioDevices.defaultDevice(input: input) else {
				throw TestFailure(description: "no default \(input ? "input" : "output") device")
			}
			let auto = AudioDevices.Selection(id: fallback, name: "Auto")
			try expectEqual(AudioDevices.resolve("", input: input), auto)
			try expectEqual(AudioDevices.resolve("Auto", input: input), auto)
			// Unknown: the default device (and one log line)
			try expectEqual(AudioDevices.resolve("No Such Audio Device WA", input: input), auto)
			try expectEqual(AudioDevices.resolve("No Such Audio Device WA", input: input), auto)
			try expect(AudioDevices.resolve("", input: input).isDefault)
			try expectEqual(AudioDevices.deviceID(named: "", input: input), fallback)
			// Every listed name finds its own device
			let names = input ? AudioDevices.shared.inputDevices : AudioDevices.shared.outputDevices
			for name in names {
				let selection = AudioDevices.resolve(name, input: input)
				try expectEqual(selection.name, name)
				try expect(!selection.isDefault)
				try expect(AudioDevices.isAlive(selection.id), "'\(name)' alive")
			}
		}
		try expect(!AudioDevices.isAlive(AudioDeviceID(kAudioObjectUnknown)))
	}

	/// Opens `deviceName` at volume 0, pushes one block and checks that nothing is played.
	static func openAtVolumeZero(_ deviceName: String, expectName: String) throws {
		let out = Session.AVAudioOutput(bufferSize: Session.defaultAudioBufferSize, volume: 0)
		defer { out.close() }
		guard let name = out.open(channels: 2, rate: 48000, deviceName: deviceName) else {
			throw TestFailure(description: "open '\(deviceName)' failed")
		}
		try expectEqual(name, expectName)
		try expect(out.isOpen)
		let samples = [Int16](repeating: 1000, count: Session.microphoneSamples * 2)
		var echoes = 0
		samples.withUnsafeBufferPointer { s in
			out.push(s.baseAddress!, frames: Session.microphoneSamples) { _ in echoes += 1 }
		}
		// Volume 0, as SDL: no echo reference and nothing in the ring
		try expectEqual(echoes, 0)
		try expectEqual(out.currentStream?.ring.fill, 0)
		out.close()
		try expect(!out.isOpen)
	}

	static func outputDefaultDevice() throws {
		try openAtVolumeZero("", expectName: "Auto")
		try openAtVolumeZero("Auto", expectName: "Auto")
	}

	@MainActor static func outputNamedDevice() throws {
		// The default device by its name: a real named open, on a device that plays anyway
		let names = AudioDevices.shared.outputDevices
		guard let fallback = AudioDevices.defaultDevice(input: false),
			let name = names.first(where: { AudioDevices.device(named: $0, input: false) == fallback }) ?? names.first else {
			throw TestFailure(description: "no output device")
		}
		try openAtVolumeZero(name, expectName: name)
	}

	@MainActor static func micBlocks() throws {
		// Never ask: a prompt that nobody answers would hang the runner
		guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
			throw TestSkipped(reason: "no microphone permission for the test runner (not asked)")
		}
		guard !AudioDevices.shared.inputDevices.isEmpty else {
			throw TestSkipped(reason: "no audio input device")
		}
		final class Blocks: @unchecked Sendable {
			let lock = NSLock()
			var sizes: [Int] = []
			let enough = DispatchSemaphore(value: 0)
		}
		let blocks = Blocks()
		let bufferSize = Session.defaultAudioBufferSize
		let mic = Session.AVAudioMicrophoneCapture()
		defer { mic.close() }
		let opened = mic.open(rate: 48000, channels: 1, bufferSize: bufferSize, deviceName: "") { data in
			let count = blocks.lock.withLock {
				blocks.sizes.append(data.count)
				return blocks.sizes.count
			}
			if count == 3 { blocks.enough.signal() }
		}
		try expect(opened, "open")
		mic.setMuted(false)
		let result = blocks.enough.wait(timeout: .now() + 3)
		mic.close()
		try expect(result == .success, "fewer than 3 blocks in 3 s")
		let sizes = blocks.lock.withLock { blocks.sizes }
		// bufferSize/4 frames of one S16 channel, as SDL's spec.samples
		try expect(sizes.allSatisfy { $0 == bufferSize / 4 * 2 }, "sizes \(sizes)")
	}
	#else
	static func deviceLists() throws { throw TestSkipped(reason: "macOS only (Core Audio devices)") }
	static func nameLookup() throws { throw TestSkipped(reason: "macOS only (Core Audio devices)") }
	static func outputDefaultDevice() throws { throw TestSkipped(reason: "macOS only (device choice)") }
	static func outputNamedDevice() throws { throw TestSkipped(reason: "macOS only (device choice)") }
	static func micBlocks() throws { throw TestSkipped(reason: "macOS only (device choice)") }
	#endif
}
