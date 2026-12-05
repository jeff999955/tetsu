// Tests of the AVAudioEngine sound out and microphone (docs/ipados/A-avaudio.md, step 4).
// The ring, the volume, the echo bytes and the S16 conversion run without a device. The
// open and close tests use the real engine; they skip when there is no audio device, and
// the microphone test never asks for permission and never unmutes.

import AVFoundation
import Foundation
@testable import ChiakiMacCore

enum AVAudioTests {
	static let all: [TestCase] = [
		TestCase("AVAudio volume: sample × volume / 128, as SDL_MixAudioFormat", volumeScale),
		TestCase("AVAudio ring: whole frames, wrap, full ring, backlog trim", ringWrapAndTrim),
		TestCase("AVAudio out: ring to float channels with the volume, silence after", renderWithVolume),
		TestCase("AVAudio out: the echo bytes equal the played bytes", echoEqualsPlayed),
		TestCase("AVAudio mic: known float buffer to S16 blocks", micConversion),
		TestCase("AVAudio mic: 44.1 kHz stereo to 48 kHz mono blocks", micResample),
		TestCase("AVAudio out: open and close do not crash", outputOpenClose),
		TestCase("AVAudio mic: open and close do not crash", micOpenClose),
		TestCase("AVAudio haptic sound: route rule (DualSense, 4 channels, 48 kHz)", hapticSoundRoute),
		TestCase("AVAudio haptic sound: probe tone, quiet, 0.5 s, channels 3 and 4", hapticProbeTone),
	] + macDeviceTests

	// MARK: Helpers

	/// Bytes of `samples` (host order).
	static func bytes(_ samples: [Int16]) -> [UInt8] {
		samples.withUnsafeBytes { Array($0) }
	}

	/// The S16 samples of `bytes`.
	static func samples(_ bytes: [UInt8]) -> [Int16] {
		bytes.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
	}

	/// Renders `frames` frames of `stream` to `channels` float arrays.
	static func render(_ ring: Session.AudioSampleRing, channels: Int, frames: Int) -> (got: Int, out: [[Float]]) {
		var out = [[Float]](repeating: [Float](repeating: 99, count: frames), count: channels)
		let scratch = UnsafeMutableRawPointer.allocate(byteCount: frames * ring.frameBytes, alignment: 16)
		defer { scratch.deallocate() }
		let pointers = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: channels)
		defer { pointers.deallocate() }
		let storage = out.indices.map { _ in UnsafeMutablePointer<Float>.allocate(capacity: frames) }
		defer { storage.forEach { $0.deallocate() } }
		for c in 0..<channels {
			storage[c].initialize(repeating: 99, count: frames)
			pointers[c] = storage[c]
		}
		let got = Session.renderFrames(from: ring, scratch: scratch, frames: frames,
			channels: UnsafeBufferPointer(start: pointers, count: channels))
		for c in 0..<channels {
			out[c] = Array(UnsafeBufferPointer(start: storage[c], count: frames))
		}
		return (got, out)
	}

	// MARK: Sound out

	static func volumeScale() throws {
		let src: [Int16] = [1000, -1001, 32767, -32768, 1]
		func scaled(_ volume: Int) -> [Int16] {
			var dst = [Int16](repeating: 7, count: src.count)
			src.withUnsafeBufferPointer { s in
				dst.withUnsafeMutableBufferPointer { d in
					Session.scaleSamples(s.baseAddress!, count: src.count, volume: volume, into: d.baseAddress!)
				}
			}
			return dst
		}
		try expectEqual(scaled(64), [500, -500, 16383, -16384, 0])
		try expectEqual(scaled(128), src)
		try expectEqual(scaled(0), [0, 0, 0, 0, 0])
		try expectEqual(scaled(32), [250, -250, 8191, -8192, 0])
	}

	static func ringWrapAndTrim() throws {
		let ring = Session.AudioSampleRing(capacity: 16, frameBytes: 4)
		try expectEqual(ring.capacity, 16)
		let data = (0..<64).map { UInt8($0) }
		func write(_ range: Range<Int>) -> Int {
			Array(data[range]).withUnsafeBytes { ring.write($0) }
		}
		func read(_ count: Int) -> [UInt8] {
			var out = [UInt8](repeating: 0, count: count)
			let n = out.withUnsafeMutableBytes { ring.read(into: $0.baseAddress!, count: count) }
			return Array(out[0..<n])
		}
		// Only whole frames
		try expectEqual(write(0..<6), 4)
		try expectEqual(read(16), Array(data[0..<4]))
		// Across the end of the storage
		try expectEqual(write(4..<16), 12)
		try expectEqual(read(8), Array(data[4..<12]))
		try expectEqual(write(16..<28), 12)
		try expectEqual(ring.fill, 16)
		// Full: the new data is dropped
		try expectEqual(write(28..<32), 0)
		try expectEqual(read(16), Array(data[12..<28]))
		try expectEqual(ring.fill, 0)
		// The consumer drops the backlog and keeps the newest bytes
		try expectEqual(write(32..<48), 16)
		try expectEqual(ring.trim(above: 12, keep: 4), 12)
		try expectEqual(ring.trim(above: 12, keep: 4), 0)
		try expectEqual(read(16), Array(data[44..<48]))
	}

	static func renderWithVolume() throws {
		let stream = Session.AVAudioOutput.Stream(channels: 2, bufferSize: 64)
		// Two stereo frames: L, R, L, R
		let src: [Int16] = [16384, -16384, 8192, 0]
		src.withUnsafeBufferPointer { s in
			stream.push(s.baseAddress!, frames: 2, volume: 64) { _ in }
		}
		let (got, out) = render(stream.ring, channels: 2, frames: 4)
		try expectEqual(got, 2)
		// Volume 64 halves the samples; the empty ring gives silence for frames 3 and 4
		try expectEqual(out[0], [0.25, 0.125, 0, 0])
		try expectEqual(out[1], [-0.25, 0, 0, 0])
		// Empty ring: all silence
		let (none, silent) = render(stream.ring, channels: 2, frames: 3)
		try expectEqual(none, 0)
		try expectEqual(silent, [[0, 0, 0], [0, 0, 0]])
		// Volume 0: nothing goes into the ring, as the SDL output
		var echoed = false
		src.withUnsafeBufferPointer { s in
			stream.push(s.baseAddress!, frames: 2, volume: 0) { _ in echoed = true }
		}
		try expect(!echoed, "no echo at volume 0")
		try expectEqual(stream.ring.fill, 0)
	}

	static func echoEqualsPlayed() throws {
		let frames = Session.microphoneSamples
		let stream = Session.AVAudioOutput.Stream(channels: 2, bufferSize: Session.defaultAudioBufferSize)
		let src = (0..<(frames * 2)).map { Int16(truncatingIfNeeded: $0 * 97 - 30000) }
		var echo: [UInt8] = []
		src.withUnsafeBufferPointer { s in
			stream.push(s.baseAddress!, frames: frames, volume: 100) { echo = Array($0) }
		}
		// The size `Microphone.pushEchoReference` expects for one stereo frame
		try expectEqual(echo.count, frames * 2 * MemoryLayout<Int16>.size)
		var played = [UInt8](repeating: 0, count: echo.count)
		let n = played.withUnsafeMutableBytes { stream.ring.read(into: $0.baseAddress!, count: $0.count) }
		try expectEqual(n, echo.count)
		try expect(played == echo, "the ring holds the echo bytes")
		try expectEqual(samples(echo)[1], Int16(truncatingIfNeeded: Int32(src[1]) * 100 / 128))
	}

	// MARK: Microphone

	static func micConversion() throws {
		guard let input = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
			let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 8),
			let converter = Session.S16Converter(input: input, rate: 48000, channels: 1, blockFrames: 4) else {
			throw TestFailure(description: "no formats")
		}
		let values: [Float] = [0, 0.5, -0.5, 1, -1, 0.25, -0.25, 0.125]
		buffer.frameLength = 8
		for (i, v) in values.enumerated() {
			buffer.floatChannelData![0][i] = v
		}
		var blocks: [[Int16]] = []
		try expect(converter.convert(buffer) { blocks.append(samples(Array($0))) })
		try expectEqual(blocks.count, 2)
		try expectEqual(converter.blockBytes, 8)
		let got = blocks.flatMap { $0 }
		let expected: [Int16] = [0, 16384, -16384, 32767, -32768, 8192, -8192, 4096]
		for (g, e) in zip(got, expected) {
			try expect(abs(Int(g) - Int(e)) <= 1, "got \(got), expected \(expected)")
		}
	}

	static func micResample() throws {
		guard let input = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2),
			let converter = Session.S16Converter(input: input, rate: 48000, channels: 1, blockFrames: 480) else {
			throw TestFailure(description: "no formats")
		}
		var blocks: [[Int16]] = []
		// One second in ten taps of 4410 frames: a 440 Hz tone at half scale
		for tap in 0..<10 {
			guard let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 4410) else {
				throw TestFailure(description: "no buffer")
			}
			buffer.frameLength = 4410
			for i in 0..<4410 {
				let t = Double(tap * 4410 + i) / 44100
				let v = Float(0.5 * sin(2 * Double.pi * 440 * t))
				buffer.floatChannelData![0][i] = v
				buffer.floatChannelData![1][i] = v
			}
			try expect(converter.convert(buffer) { blocks.append(samples(Array($0))) })
		}
		// About 48000 frames out, in blocks of 480 frames; the resampler keeps a few back
		try expect((95...100).contains(blocks.count), "\(blocks.count) blocks")
		try expect(blocks.allSatisfy { $0.count == 480 })
		let peak = blocks.dropFirst().flatMap { $0 }.map { abs(Int($0)) }.max() ?? 0
		try expect((14000...20000).contains(peak), "peak \(peak)")
	}

	// MARK: Engine

	static func outputOpenClose() throws {
		let out = Session.AVAudioOutput(bufferSize: Session.defaultAudioBufferSize, volume: 128)
		try expect(!out.isOpen)
		out.close()
		// An unknown device name falls back to the default ("Auto"); iOS ignores the name
		guard let name = out.open(channels: 2, rate: 48000, deviceName: "No Such Device") else {
			#if os(macOS)
			throw TestSkipped(reason: "no audio output device on this Mac")
			#else
			throw TestSkipped(reason: "no audio output device in the Simulator")
			#endif
		}
		try expectEqual(name, "Auto")
		try expect(out.isOpen)
		let silence = [Int16](repeating: 0, count: Session.microphoneSamples * 2)
		var echoes = 0
		silence.withUnsafeBufferPointer { s in
			out.push(s.baseAddress!, frames: Session.microphoneSamples) { _ in echoes += 1 }
		}
		try expectEqual(echoes, 1)
		out.close()
		try expect(!out.isOpen)
		out.close()
		silence.withUnsafeBufferPointer { s in
			out.push(s.baseAddress!, frames: Session.microphoneSamples) { _ in echoes += 1 }
		}
		try expectEqual(echoes, 1, "no push after close")
	}

	static func micOpenClose() throws {
		let mic = Session.AVAudioMicrophoneCapture()
		try expect(!mic.isOpen)
		mic.close()
		let opened = mic.open(rate: 48000, channels: 1, bufferSize: Session.defaultAudioBufferSize, deviceName: "") { _ in }
		if !Session.AVAudioMicrophoneCapture.hasPermission {
			// The test runner has no record permission: open refuses and does not ask
			try expect(!opened, "open without permission")
			try expect(!mic.isOpen)
			mic.close()
			return
		}
		guard opened else {
			throw TestSkipped(reason: "no audio input device")
		}
		// Muted after open: the engine does not run, nothing is captured
		try expect(mic.isOpen)
		mic.close()
		try expect(!mic.isOpen)
		mic.close()
	}

	// MARK: Haptic sound (task HP)

	static func hapticSoundRoute() throws {
		typealias R = Session.HapticSoundRoute
		let ds = ["DualSense Wireless Controller"]
		try expect(R.wantsHapticSound(portNames: ds, maximumOutputChannels: 4))
		try expect(!R.wantsHapticSound(portNames: ds, maximumOutputChannels: 2), "2 channels")
		try expect(!R.wantsHapticSound(portNames: ["Speaker"], maximumOutputChannels: 4), "not the DualSense")
		try expect(!R.wantsHapticSound(portNames: [], maximumOutputChannels: 8))
		try expect(R.usesHapticSound(portNames: ds, maximumOutputChannels: 4, hardwareChannels: 4, streamRate: 48000))
		try expect(!R.usesHapticSound(portNames: ds, maximumOutputChannels: 4, hardwareChannels: 2, streamRate: 48000),
			"the hardware format kept 2 channels")
		try expect(!R.usesHapticSound(portNames: ds, maximumOutputChannels: 4, hardwareChannels: 4, streamRate: 44100),
			"the converter gives 48 kHz only")
	}

	static func hapticProbeTone() throws {
		// Silence in, the tone out; channels 1 and 2 stay as the ring gives them
		let stream = Session.AVAudioOutput.Stream(channels: 2, bufferSize: 64)
		let frames = 1024
		let ch3 = UnsafeMutablePointer<Float>.allocate(capacity: frames)
		let ch4 = UnsafeMutablePointer<Float>.allocate(capacity: frames)
		defer { ch3.deallocate(); ch4.deallocate() }
		ch3.initialize(repeating: 99, count: frames)
		ch4.initialize(repeating: 99, count: frames)
		// Without a tone: channels 3 and 4 are cleared and silent
		try expect(!stream.renderHaptics(frames: frames, ch3: ch3, ch4: ch4))
		try expect((0..<frames).allSatisfy { ch3[$0] == 0 && ch4[$0] == 0 }, "cleared")
		stream.probeTone = Session.HapticProbeTone(rate: 48000)
		var total = 0
		var peak: Float = 0
		var calls = 0
		while stream.renderHaptics(frames: frames, ch3: ch3, ch4: ch4) {
			calls += 1
			for i in 0..<frames {
				peak = max(peak, abs(ch3[i]))
				try expectEqual(ch3[i], ch4[i])
				if ch3[i] != 0 { total = calls * frames - frames + i + 1 }
			}
			try expect(calls < 100, "the tone ends")
		}
		try expectEqual(calls, (24000 + frames - 1) / frames, "0.5 s at 48 kHz")
		try expect(total > 23900 && total <= 24000, "last tone frame \(total)")
		try expect(peak <= 0.1 && peak > 0.099, "peak \(peak)")
		try expect(stream.probeTone?.isDone == true)
		// Over: silence, and it does not play again in this stream
		try expect(!stream.renderHaptics(frames: frames, ch3: ch3, ch4: ch4))
		try expect((0..<frames).allSatisfy { ch3[$0] == 0 }, "silent after the tone")
		// 150 Hz: 320 frames per period at 48 kHz, so 3 rising zero crossings in 1024 frames
		var tone = Session.HapticProbeTone(rate: 48000)
		ch3.update(repeating: 0, count: frames)
		ch4.update(repeating: 0, count: frames)
		try expectEqual(tone.add(to: ch3, ch4, frames: frames), frames)
		let rising = (1..<frames).filter { ch3[$0 - 1] < 0 && ch3[$0] >= 0 }.count
		try expectEqual(rising, 3)
	}
}
