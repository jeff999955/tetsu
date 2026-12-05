// Tests of the GameController input and feedback (task TSK-604, docs/ipados/README.md). No real
// controller and no haptic engine: they test the pure mapping, parsing and envelope code.

import Foundation
import CChiaki
@testable import ChiakiMacCore

enum GameControllerTests {
	static let all: [TestCase] = [
		TestCase("GameController: each button gives its PlayStation button", buttons),
		TestCase("GameController: sticks and analog triggers", sticksAndTriggers),
		TestCase("GameController: touchpad fingers, scaling and lift", touchpad),
		TestCase("GameController: motion axes and units", motion),
		TestCase("GameController: trigger effects, mapped modes", triggerModes),
		TestCase("GameController: trigger effects, slope and positional", triggerPositional),
		TestCase("GameController: trigger effects, unknown and invalid", triggerUnknown),
		TestCase("GameController: haptic PCM to envelope", hapticEnvelope),
		TestCase("GameController: haptic start rule (gate)", hapticStartGate),
		TestCase("GameController: failing haptic engine, one start and one log", hapticChannelFailing),
		TestCase("GameController: working haptic engine restarts after a stop", hapticChannelWorking),
		TestCase("GameController: haptic audio bus, channels 3 and 4, inactive drops", hapticBusBasics),
		TestCase("GameController: haptic audio bus, 10 ms backlog and full ring, newest wins", hapticBusLimits),
		TestCase("GameController: haptic audio bus, rumble tone capped and stopped", hapticBusRumble),
		TestCase("GameController: haptic sound render, bus on channels 3 and 4 only", hapticSoundRender),
	] + MacControllerTests.all

	typealias Snapshot = Input.GamepadSnapshot
	typealias Mode = Input.AdaptiveTriggerMode

	static func close(_ a: Float, _ b: Float, _ eps: Float = 0.001) -> Bool { abs(a - b) <= eps }

	// MARK: State

	@MainActor
	static func buttons() throws {
		let cases: [(WritableKeyPath<Snapshot, Bool>, ChiakiControllerButton)] = [
			(\.cross, CHIAKI_CONTROLLER_BUTTON_CROSS),
			(\.circle, CHIAKI_CONTROLLER_BUTTON_MOON),
			(\.square, CHIAKI_CONTROLLER_BUTTON_BOX),
			(\.triangle, CHIAKI_CONTROLLER_BUTTON_PYRAMID),
			(\.dpadLeft, CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT),
			(\.dpadRight, CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT),
			(\.dpadUp, CHIAKI_CONTROLLER_BUTTON_DPAD_UP),
			(\.dpadDown, CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN),
			(\.l1, CHIAKI_CONTROLLER_BUTTON_L1),
			(\.r1, CHIAKI_CONTROLLER_BUTTON_R1),
			(\.l3, CHIAKI_CONTROLLER_BUTTON_L3),
			(\.r3, CHIAKI_CONTROLLER_BUTTON_R3),
			(\.options, CHIAKI_CONTROLLER_BUTTON_OPTIONS),
			(\.create, CHIAKI_CONTROLLER_BUTTON_SHARE),
			(\.touchpadClick, CHIAKI_CONTROLLER_BUTTON_TOUCHPAD),
			(\.ps, CHIAKI_CONTROLLER_BUTTON_PS),
		]
		var all = Snapshot()
		var mask: UInt32 = 0
		for (path, button) in cases {
			var s = Snapshot()
			s[keyPath: path] = true
			try expectEqual(Input.GamepadStateMapper.buttons(s), button.rawValue, "\(path)")
			all[keyPath: path] = true
			mask |= button.rawValue
		}
		try expectEqual(Input.GamepadStateMapper.buttons(Snapshot()), 0)
		try expectEqual(Input.GamepadStateMapper.buttons(all), mask)
		try expectEqual(mask.nonzeroBitCount, Int(CHIAKI_CONTROLLER_BUTTONS_COUNT))

		// Through the mapper: a release clears the button
		var mapper = Input.GamepadStateMapper()
		var s = Snapshot()
		s.cross = true
		try expectEqual(mapper.apply(s, timestampUs: 0).buttons, CHIAKI_CONTROLLER_BUTTON_CROSS.rawValue)
		s.cross = false
		try expectEqual(mapper.apply(s, timestampUs: 0).buttons, 0)
	}

	@MainActor
	static func sticksAndTriggers() throws {
		var mapper = Input.GamepadStateMapper()
		var s = Snapshot()
		s.leftX = 1
		s.leftY = 1 // up in GameController, negative in SDL and lib/
		s.rightX = -1
		s.rightY = -2 // clamped
		s.l2 = 1
		s.r2 = 0.5
		let state = mapper.apply(s, timestampUs: 0)
		try expectEqual(state.left_x, 32767)
		try expectEqual(state.left_y, -32767)
		try expectEqual(state.right_x, -32767)
		try expectEqual(state.right_y, 32767)
		try expectEqual(state.l2_state, 255)
		try expectEqual(state.r2_state, 128)
		try expectEqual(Input.GamepadStateMapper.axis(0), 0)
		try expectEqual(Input.GamepadStateMapper.axis(0.5), 16384)
		try expectEqual(Input.GamepadStateMapper.trigger(0), 0)
		try expectEqual(Input.GamepadStateMapper.trigger(-1), 0)
	}

	@MainActor
	static func touchpad() throws {
		// Corners and centre: -1...1 (y up) to 0...1920 and 0...1079 (y down)
		let p = Input.GamepadStateMapper.touchPosition
		try expect(p(SIMD2(-1, 1)) == (0, 0))
		try expect(p(SIMD2(1, -1)) == (1920, 1079))
		try expect(p(SIMD2(0.5, 0)) == (1440, 539))

		var mapper = Input.GamepadStateMapper()
		var s = Snapshot()
		s.touches = [SIMD2(-1, 1), nil]
		var state = mapper.apply(s, timestampUs: 0)
		try expect(state.touches.0.id >= 0, "first finger down")
		try expect(state.touches.1.id < 0, "no second finger")
		try expectEqual(state.touches.0.x, 0)

		s.touches = [SIMD2(1, -1), SIMD2(0.5, 0)]
		state = mapper.apply(s, timestampUs: 0)
		let firstID = state.touches.0.id
		try expect(firstID >= 0 && state.touches.1.id >= 0, "two fingers down")
		try expect(state.touches.1.id != firstID, "two IDs")
		try expectEqual(state.touches.0.x, 1920)
		try expectEqual(state.touches.0.y, 1079)
		try expectEqual(state.touches.1.x, 1440)
		try expectEqual(state.touches.1.y, 539)

		s.touches = [nil, SIMD2(0.5, 0)]
		state = mapper.apply(s, timestampUs: 0)
		try expect(state.touches.0.id < 0, "first finger up")
		try expect(state.touches.1.id >= 0, "second finger stays")

		mapper.releaseTouches()
		try expect(mapper.state.touches.0.id < 0 && mapper.state.touches.1.id < 0, "all fingers up")
	}

	@MainActor
	static func motion() throws {
		// SDL_mfijoystick.m: gyro (x, z, -y); accel -(x, y, z) in G
		let m = Input.GamepadStateMapper.motion(.init(acceleration: SIMD3(0, -1, 0), rotationRate: SIMD3(1, 2, 3)))
		try expect(m.gyro == SIMD3(1, 3, -2), "gyro \(m.gyro)")
		try expect(m.accel == SIMD3(0, 1, 0), "a pad at rest reads +1 G on y, like AccelNewZero(realAccel: true)")
		let m2 = Input.GamepadStateMapper.motion(.init(acceleration: SIMD3(0.5, 0.25, -1), rotationRate: SIMD3(0, 0, 0)))
		try expect(m2.accel == SIMD3(-0.5, -0.25, 1), "accel \(m2.accel)")

		var mapper = Input.GamepadStateMapper()
		var s = Snapshot()
		s.motion = .init(acceleration: SIMD3(0, -1, 0), rotationRate: SIMD3(0.1, 0.2, 0.3))
		var state = mapper.apply(s, timestampUs: 1000)
		try expect(close(state.gyro_x, 0.1) && close(state.gyro_y, 0.3) && close(state.gyro_z, -0.2), "gyro fields")
		try expect(close(state.accel_x, 0) && close(state.accel_y, 1) && close(state.accel_z, 0), "accel fields")
		s.motion = .init(acceleration: SIMD3(0, -1, 0), rotationRate: SIMD3(0.1, 0.2, 0.3))
		state = mapper.apply(s, timestampUs: 11000)
		let norm = state.orient_w * state.orient_w + state.orient_x * state.orient_x
			+ state.orient_y * state.orient_y + state.orient_z * state.orient_z
		try expect(close(norm, 1, 0.01), "orientation is a unit quaternion (\(norm))")

		// A snapshot without motion keeps the last motion values
		s.motion = nil
		s.cross = true
		let kept = mapper.apply(s, timestampUs: 12000)
		try expect(kept.gyro_x == state.gyro_x && kept.accel_y == state.accel_y && kept.orient_w == state.orient_w,
			"motion kept")
	}

	// MARK: Trigger effects

	/// Feedback or vibration bytes as TriggerEffectGenerator writes them (without the type).
	static func zoneBytes(_ values: [Int], frequency: UInt8 = 0) -> [UInt8] {
		var active: UInt16 = 0
		var packed: UInt32 = 0
		for (i, v) in values.enumerated() where v > 0 {
			active |= 1 << i
			packed |= UInt32((v - 1) & 7) << (3 * UInt32(i))
		}
		var b = [UInt8](repeating: 0, count: 10)
		b[0] = UInt8(active & 0xff)
		b[1] = UInt8(active >> 8)
		for i in 0..<4 { b[2 + i] = UInt8((packed >> (8 * UInt32(i))) & 0xff) }
		b[8] = frequency
		return b
	}

	@MainActor
	static func triggerModes() throws {
		let zero = [UInt8](repeating: 0, count: 10)
		try expectEqual(Mode.parse(type: 0x05, bytes: zero), .off)
		try expectEqual(Mode.parse(type: 0x00, bytes: zero), .off)

		// Feedback(position 3, strength 8): zones 3...9 at 8
		try expectEqual(Mode.parse(type: 0x21, bytes: zoneBytes([0, 0, 0, 8, 8, 8, 8, 8, 8, 8])),
			.feedback(start: Float(3) / 9, strength: 1))
		try expectEqual(Mode.parse(type: 0x21, bytes: zero), .off)

		// Weapon(start 2, end 6, strength 5): bits 2 and 6, byte strength - 1
		let weapon: [UInt8] = [0x44, 0x00, 4, 0, 0, 0, 0, 0, 0, 0]
		try expectEqual(Mode.parse(type: 0x25, bytes: weapon),
			.weapon(start: Float(2) / 9, end: Float(6) / 9, strength: Float(5) / 8))

		// Vibration(position 0, amplitude 4, frequency 40)
		try expectEqual(Mode.parse(type: 0x26, bytes: zoneBytes([4, 4, 4, 4, 4, 4, 4, 4, 4, 4], frequency: 40)),
			.vibration(start: 0, amplitude: 0.5, frequency: Float(40) / 255))
		// No frequency: off
		try expectEqual(Mode.parse(type: 0x26, bytes: zoneBytes([4, 4, 4, 4, 4, 4, 4, 4, 4, 4])), .off)

		// Simple modes: raw 0...255 bytes
		try expectEqual(Mode.parse(type: 0x01, bytes: [51, 255, 0, 0, 0, 0, 0, 0, 0, 0]),
			.feedback(start: 0.2, strength: 1))
		try expectEqual(Mode.parse(type: 0x02, bytes: [51, 102, 255, 0, 0, 0, 0, 0, 0, 0]),
			.weapon(start: 0.2, end: 0.4, strength: 1))
		try expectEqual(Mode.parse(type: 0x06, bytes: [255, 51, 0, 0, 0, 0, 0, 0, 0, 0]),
			.vibration(start: 0, amplitude: 0.2, frequency: 1))
		// Short input is padded with zeros
		try expectEqual(Mode.parse(type: 0x01, bytes: [10]), .off)
	}

	@MainActor
	static func triggerPositional() throws {
		// SlopeFeedback(start 2, end 6, strength 1 to 5): 1, 2, 3, 4, 5, then 5 to the end
		try expectEqual(Mode.parse(type: 0x21, bytes: zoneBytes([0, 0, 1, 2, 3, 4, 5, 5, 5, 5])),
			.slopeFeedback(start: Float(2) / 9, end: Float(6) / 9, startStrength: 0.125, endStrength: 0.625))
		// A falling slope with rounding: SlopeFeedback(0, 9, 8, 1)
		let falling = (0..<10).map { x in Int((8 + (Double(1 - 8) / 9) * Double(x)).rounded(.toNearestOrEven)) }
		try expectEqual(Mode.parse(type: 0x21, bytes: zoneBytes(falling)),
			.slopeFeedback(start: 0, end: 1, startStrength: 1, endStrength: 0.125))
		// MultiplePositionFeedback: one value per zone
		let multi = [0, 8, 0, 4, 2, 0, 0, 7, 0, 1]
		try expectEqual(Mode.parse(type: 0x21, bytes: zoneBytes(multi)), .feedbackPositional(multi.map { Float($0) / 8 }))
		// MultiplePositionVibration
		let amps = [1, 2, 3, 4, 5, 6, 7, 8, 8, 8]
		try expectEqual(Mode.parse(type: 0x26, bytes: zoneBytes(amps, frequency: 255)),
			.vibrationPositional(amplitudes: amps.map { Float($0) / 8 }, frequency: 1))
		// The zone decoder round-trips every value
		try expectEqual(Mode.zoneValues(zoneBytes(multi)), multi)
	}

	@MainActor
	static func triggerUnknown() throws {
		let some: [UInt8] = [0x44, 0x00, 4, 1, 2, 3, 0, 0, 0, 0]
		for type: UInt8 in [0x22, 0x23, 0x27, 0x11, 0x12, 0xFC, 0x7F] {
			try expectEqual(Mode.parse(type: type, bytes: some), .unsupported(type))
		}
		try expectEqual(Mode.name(of: 0x22), "Bow")
		try expectEqual(Mode.name(of: 0x7F), "unknown")
		// Invalid weapons are off: one bit only, end past zone 9, simple end before start
		try expectEqual(Mode.parse(type: 0x25, bytes: [0x04, 0, 4, 0, 0, 0, 0, 0, 0, 0]), .off)
		try expectEqual(Mode.parse(type: 0x25, bytes: [0x04, 0x04, 4, 0, 0, 0, 0, 0, 0, 0]), .off)
		try expectEqual(Mode.parse(type: 0x02, bytes: [100, 50, 255, 0, 0, 0, 0, 0, 0, 0]), .off)
	}

	// MARK: Haptics

	@MainActor
	static func hapticEnvelope() throws {
		// 75 frames (25 ms at 3 kHz): left a 300 Hz sine of amplitude 0.5, right silent
		let frames = 75
		var samples = [Int16](repeating: 0, count: frames * 2)
		for i in 0..<frames {
			samples[2 * i] = Int16((0.5 * 32767 * sin(2 * Double.pi * 300 * Double(i) / 3000)).rounded())
		}
		let env = samples.withUnsafeBufferPointer { Input.HapticEnvelope.levels($0) }
		try expectEqual(env.left.count, 3, "two full 10 ms windows and one short one")
		try expectEqual(env.right, [0, 0, 0])
		for level in env.left {
			try expect(close(level, 0.5, 0.01), "left level \(level)")
		}
		// Gain and clamp
		let loud = samples.withUnsafeBufferPointer { Input.HapticEnvelope.levels($0, gain: 4) }
		try expect(loud.left.allSatisfy { $0 == 1 }, "clamped to 1: \(loud.left)")
		// A very small signal counts as silence; channels stay apart
		var tiny = [Int16](repeating: 0, count: 60)
		for i in 0..<30 { tiny[2 * i] = 50; tiny[2 * i + 1] = i % 2 == 0 ? 16384 : -16384 }
		let t = tiny.withUnsafeBufferPointer { Input.HapticEnvelope.levels($0) }
		try expectEqual(t.left, [0])
		try expect(close(t.right[0], 0.707, 0.01), "square wave level \(t.right)")
		// Empty input
		let empty = [Int16]().withUnsafeBufferPointer { Input.HapticEnvelope.levels($0) }
		try expect(empty.left.isEmpty && empty.right.isEmpty)
	}

	// MARK: Haptic start rule (task TSK-613)

	@MainActor
	static func hapticStartGate() throws {
		var gate = Input.HapticStartGate()
		try expect(gate.mayStart)
		try expect(gate.engineReset(), "a reset of a working engine may start")
		try expect(gate.startFailed(), "the first failure logs")
		try expect(!gate.mayStart, "no start after a failure")
		try expect(!gate.startFailed(), "the second failure does not log")
		try expect(gate.engineReset(), "one start after a reset")
		try expect(!gate.engineReset(), "only one start after a reset")
		gate.startSucceeded()
		try expect(gate.mayStart)
		let error = NSError(domain: "com.apple.CoreHaptics", code: -4810)
		try expectEqual(Input.HapticStartGate.describe(error), "CoreHaptics -4810")
		try expectEqual(Input.HapticStartGate.describe(NSError(domain: "Other", code: 3)), "Other 3")
	}

	/// A haptic engine stand-in: counts the starts, throws `error` if it is set.
	final class FakeEngine: Input.HapticEngineControl, @unchecked Sendable {
		var error: (any Error)?
		var starts = 0
		var reset: (@Sendable () -> Void)?
		var stopped: (@Sendable (Int) -> Void)?
		let player = FakePlayer()

		func setHandlers(reset: @escaping @Sendable () -> Void, stopped: @escaping @Sendable (Int) -> Void) {
			self.reset = reset
			self.stopped = stopped
		}
		func clearHandlers() { reset = nil; stopped = nil }
		func startPlayer(level: Float) throws -> any Input.HapticPlayerControl {
			starts += 1
			if let error { throw error }
			return player
		}
		func stop() {}
	}

	final class FakePlayer: Input.HapticPlayerControl {
		var sent = 0
		func send(_ steps: [(Float, TimeInterval)]) { sent += 1 }
		func stop() {}
	}

	@MainActor
	static func hapticChannelFailing() throws {
		let engine = FakeEngine()
		engine.error = NSError(domain: "com.apple.CoreHaptics", code: -4810)
		nonisolated(unsafe) var logs: [String] = []
		let channel = Input.HapticChannel(engine: engine, log: { logs.append($0) })
		let queue = DispatchQueue(label: "test.haptics")
		queue.sync {
			channel.start(on: queue)
			for i in 0..<500 {
				channel.rumble = Float(i % 3) / 2
				channel.send([(channel.level, 0)])
			}
		}
		try expectEqual(engine.starts, 1, "one start attempt for 500 send calls")
		try expectEqual(channel.startAttempts, 1)
		try expectEqual(logs.count, 1, "one log line")
		try expect(logs.first?.contains("CoreHaptics -4810") == true, "domain and code in \(logs)")
		try expect(!channel.isPlaying)
		// A stop does not start a failed channel again
		queue.sync { channel.engineStopped() }
		try expectEqual(engine.starts, 1)
		// Resets: one new start, no new log line
		queue.sync {
			channel.engineReset()
			channel.engineReset()
			channel.engineReset()
			channel.send([(1, 0)])
		}
		try expectEqual(engine.starts, 2, "one start after the resets")
		try expectEqual(logs.count, 1)
		queue.sync { channel.stop() }
	}

	@MainActor
	static func hapticChannelWorking() throws {
		let engine = FakeEngine()
		nonisolated(unsafe) var logs: [String] = []
		let channel = Input.HapticChannel(engine: engine, log: { logs.append($0) })
		let queue = DispatchQueue(label: "test.haptics")
		queue.sync {
			channel.start(on: queue)
			channel.send([(0.5, 0)])
			channel.send([])
		}
		try expectEqual(engine.starts, 1)
		try expectEqual(engine.player.sent, 1, "steps reach the player; empty steps do not")
		// The system stops the engine: the stopped handler starts it again
		queue.sync { channel.engineStopped() }
		try expectEqual(engine.starts, 2)
		try expect(channel.isPlaying)
		// A reset starts it again too, any number of times
		queue.sync { channel.engineReset(); channel.engineReset() }
		try expectEqual(engine.starts, 4)
		try expect(logs.isEmpty, "\(logs)")
		// After stop, nothing starts
		queue.sync { channel.stop(); channel.engineStopped(); channel.engineReset() }
		try expectEqual(engine.starts, 4)
		try expect(engine.reset == nil, "stop clears the handlers")
	}

	// MARK: Haptic audio bus (task TSK-613)

	/// Reads `frames` frames of the bus into two float arrays (starting as 99).
	static func readBus(_ bus: Input.HapticAudioBus, frames: Int) -> (Bool, [Float], [Float]) {
		var ch3 = [Float](repeating: 99, count: frames)
		var ch4 = [Float](repeating: 99, count: frames)
		let sound = ch3.withUnsafeMutableBufferPointer { a in
			ch4.withUnsafeMutableBufferPointer { b in
				bus.read(ch3: a.baseAddress!, ch4: b.baseAddress!, frames: frames)
			}
		}
		return (sound, ch3, ch4)
	}

	static func pushBus(_ bus: Input.HapticAudioBus, _ samples: [Int16], scale: Double = 1) {
		samples.withUnsafeBufferPointer { bus.push($0, scale: scale) }
	}

	@MainActor
	static func hapticBusBasics() throws {
		let bus = Input.HapticAudioBus()
		// Inactive: the packet is dropped, the read is silent
		pushBus(bus, [16384, -16384])
		try expectEqual(bus.queuedFrames, 0)
		var (sound, ch3, ch4) = readBus(bus, frames: 4)
		try expect(!sound)
		try expectEqual(ch3, [0, 0, 0, 0])
		try expectEqual(ch4, [0, 0, 0, 0])
		// Active: one 3 kHz frame gives 16 frames at 48 kHz; left to channel 3, right to 4
		bus.setActive(true)
		pushBus(bus, [16384, -16384, 16384, -16384])
		try expectEqual(bus.queuedFrames, 32)
		(sound, ch3, ch4) = readBus(bus, frames: 40)
		try expect(sound)
		try expect(close(ch3[15], 0.5) && close(ch4[15], -0.5), "\(ch3[15]) \(ch4[15])")
		try expect(close(ch3[31], 0.5))
		try expect(close(ch3[0], 0.5 / 16), "interpolated from 0: \(ch3[0])")
		try expectEqual(Array(ch3[32...]), [Float](repeating: 0, count: 8), "silence after the queued frames")
		// The haptic override scales
		pushBus(bus, [16384, 16384], scale: 0.5)
		(_, ch3, _) = readBus(bus, frames: 16)
		try expect(close(ch3[15], 0.25), "\(ch3[15])")
		// Inactive again: cleared, and a new activation starts the converter from 0
		pushBus(bus, [16384, 16384])
		bus.setActive(false)
		try expectEqual(bus.queuedFrames, 0)
		bus.setActive(true)
		pushBus(bus, [16384, 16384])
		(_, ch3, _) = readBus(bus, frames: 16)
		try expect(close(ch3[0], 0.5 / 16), "converter reset: \(ch3[0])")
	}

	@MainActor
	static func hapticBusLimits() throws {
		let bus = Input.HapticAudioBus()
		try expectEqual(Input.HapticAudioBus.latencyFrames, 480, "10 ms at 48 kHz")
		bus.setActive(true)
		// 100 input frames = 1600 frames; frame k has the value k (in 1/32768)
		var samples: [Int16] = []
		for k in 0..<100 { samples += [Int16(k * 16 + 16), 0] }
		pushBus(bus, samples)
		try expectEqual(bus.queuedFrames, 1600)
		// A read of 256 frames keeps at most 480 after it: the oldest 864 go
		var (_, ch3, _) = readBus(bus, frames: 256)
		try expectEqual(bus.queuedFrames, 480)
		try expectEqual(bus.droppedFrames, 864)
		try expect(close(ch3[0] * 32768, 865, 0.5), "the oldest left frame: \(ch3[0] * 32768)")
		// A full ring (4800 frames) drops its oldest frames: the newest win
		let small = Input.HapticAudioBus(capacityFrames: 64, latencyFrames: 1000)
		small.setActive(true)
		pushBus(small, samples)
		try expectEqual(small.queuedFrames, 64)
		(_, ch3, _) = readBus(small, frames: 64)
		try expect(close(ch3[63] * 32768, 1600, 0.5), "the newest frame: \(ch3[63] * 32768)")
		try expect(close(ch3[0] * 32768, 1537, 0.5), "\(ch3[0] * 32768)")
	}

	@MainActor
	static func hapticBusRumble() throws {
		let bus = Input.HapticAudioBus()
		// Inactive: rumble ignored
		bus.setRumble(left: 255, right: 255)
		var (sound, ch3, ch4) = readBus(bus, frames: 960)
		try expect(!sound)
		bus.setActive(true)
		try expect(!readBus(bus, frames: 16).0, "no rumble after the activation")
		bus.setRumble(left: 255, right: 51)
		(sound, ch3, ch4) = readBus(bus, frames: 960)
		try expect(sound)
		let peak3 = ch3.map(abs).max()!, peak4 = ch4.map(abs).max()!
		try expect(peak3 <= Input.HapticAudioBus.rumbleMaxAmplitude && peak3 > 0.49, "full rumble capped: \(peak3)")
		try expect(close(peak4, 0.1, 0.002), "right motor 51/255: \(peak4)")
		// 100 Hz: 480 frames per period; from phase 0, one rising zero crossing inside 960
		// frames (at frame 480)
		let rising = (1..<960).filter { ch3[$0 - 1] < 0 && ch3[$0] >= 0 }
		try expectEqual(rising.count, 1)
		try expect(abs(rising[0] - 480) <= 1, "\(rising)")
		// Rumble 0 stops it; so does a deactivation
		bus.setRumble(left: 0, right: 0)
		(sound, ch3, _) = readBus(bus, frames: 16)
		try expect(!sound && ch3.allSatisfy { $0 == 0 })
		bus.setRumble(left: 255, right: 255)
		bus.setActive(false)
		bus.setActive(true)
		try expect(!readBus(bus, frames: 16).0, "a new activation clears the rumble")
		// The tone adds to the haptics and clamps
		var a: [Float] = [0.9, -0.9], b: [Float] = [0, 0]
		var phase = Double.pi / 2
		let on = a.withUnsafeMutableBufferPointer { pa in b.withUnsafeMutableBufferPointer { pb in
			Input.HapticAudioBus.addRumble(ch3: pa.baseAddress!, ch4: pb.baseAddress!, frames: 1, left: 1, right: 0, phase: &phase)
		} }
		try expect(on)
		try expectEqual(a[0], 1, "clamped")
		try expectEqual(b[0], 0)
	}

	@MainActor
	static func hapticSoundRender() throws {
		let bus = Input.HapticAudioBus()
		let stream = Session.AVAudioOutput.Stream(channels: 2, bufferSize: 64)
		stream.hapticBus = bus
		bus.setActive(true)
		// Stream sound at volume 0: nothing in the ring; the haptics still play
		let sound: [Int16] = [8000, 8000]
		sound.withUnsafeBufferPointer { stream.push($0.baseAddress!, frames: 1, volume: 0) { _ in } }
		try expectEqual(stream.ring.fill, 0)
		pushBus(bus, [16384, 8192])
		var ch3 = [Float](repeating: 99, count: 32), ch4 = [Float](repeating: 99, count: 32)
		let on = ch3.withUnsafeMutableBufferPointer { a in ch4.withUnsafeMutableBufferPointer { b in
			stream.renderHaptics(frames: 32, ch3: a.baseAddress!, ch4: b.baseAddress!)
		} }
		try expect(on)
		try expect(close(ch3[15], 0.5) && close(ch4[15], 0.25), "\(ch3[15]) \(ch4[15])")
		try expectEqual(Array(ch3[16...]), [Float](repeating: 0, count: 16))
		// The evidence line (task TSK-613 step 5): peaks, bus reads and frames, then reset
		try expectEqual(bus.writtenFrames, 16)
		try expectEqual(stream.takeHapticEvidence(busWritten: 16),
			"Haptic sound: ch3/ch4 peak 0.500/0.250, bus reads 1, bus frames 16, bus frames written 16")
		try expectEqual(stream.takeHapticEvidence(busWritten: 0),
			"Haptic sound: ch3/ch4 peak 0.000/0.000, bus reads 0, bus frames 0, bus frames written 0")
	}
}
