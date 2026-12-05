// Controller feedback through GameController and Core Haptics (task TSK-604, docs/ipados/README.md
// CON-605): rumble, the PS5's haptic sound, and the DualSense adaptive triggers. Builds on macOS
// and iOS.
//
// iPadOS gives no access to the DualSense's audio channels (risk RSK-602). So the haptic sound
// becomes an intensity envelope per channel, played by one continuous Core Haptics player on
// each handle. Rumble drives the same players; each handle plays the larger of the two.
//
// Light bar: lib/ reports the colour (CHIAKI_EVENT_LED_COLOR), but `ControllerFeedbackSink`
// has no method for it and the session drops the event (contract CON-605). The light bar keeps
// the system colour; the stream start logs this gap once.

import Foundation
import CoreHaptics
import GameController

extension Input {
	// MARK: - Adaptive trigger effects (pure, tested)

	/// A DualSense trigger effect, decoded from the PS5's bytes into the modes of
	/// `GCDualSenseAdaptiveTrigger`. Positions and strengths are 0...1.
	///
	/// The byte layout is the DualSense output report's (Nielk1's TriggerEffectGenerator).
	/// `TriggerEffects.left`/`right` hold the 10 bytes after the type byte.
	enum AdaptiveTriggerMode: Equatable {
		case off
		case feedback(start: Float, strength: Float)
		case slopeFeedback(start: Float, end: Float, startStrength: Float, endStrength: Float)
		/// One resistance per position (10 positions).
		case feedbackPositional([Float])
		case weapon(start: Float, end: Float, strength: Float)
		case vibration(start: Float, amplitude: Float, frequency: Float)
		/// One amplitude per position (10 positions).
		case vibrationPositional(amplitudes: [Float], frequency: Float)
		/// A type that GameController has no mode for (Bow, Galloping, Machine, ...).
		case unsupported(UInt8)

		/// Effect type bytes.
		static let typeOff: UInt8 = 0x05
		static let typeFeedback: UInt8 = 0x21
		static let typeWeapon: UInt8 = 0x25
		static let typeVibration: UInt8 = 0x26
		static let typeSimpleFeedback: UInt8 = 0x01
		static let typeSimpleWeapon: UInt8 = 0x02
		static let typeSimpleVibration: UInt8 = 0x06

		/// The number of trigger positions (zones).
		static let zones = 10

		static func parse(type: UInt8, bytes: [UInt8]) -> AdaptiveTriggerMode {
			let b = bytes + [UInt8](repeating: 0, count: max(0, 10 - bytes.count))
			switch type {
			case 0x00, typeOff:
				return .off
			case typeFeedback:
				return feedback(zones: zoneValues(b))
			case typeWeapon:
				// [0..1] one bit for the start zone and one for the end zone; [2] strength - 1
				let bits = UInt16(b[0]) | UInt16(b[1]) << 8
				guard bits != 0 else { return .off }
				let start = bits.trailingZeroBitCount
				let end = 15 - bits.leadingZeroBitCount
				guard end > start, end < zones else { return .off }
				return .weapon(start: position(start), end: position(end), strength: Float(min(b[2], 7) + 1) / 8)
			case typeVibration:
				// Zones as in feedback; [8] the frequency in Hz
				let values = zoneValues(b)
				let frequency = Float(b[8]) / 255
				guard frequency > 0, values.contains(where: { $0 > 0 }) else { return .off }
				if let (start, value) = uniformTail(values) {
					return .vibration(start: position(start), amplitude: Float(value) / 8, frequency: frequency)
				}
				return .vibrationPositional(amplitudes: values.map { Float($0) / 8 }, frequency: frequency)
			case typeSimpleFeedback:
				// [0] position, [1] strength, both 0...255
				guard b[1] > 0 else { return .off }
				return .feedback(start: Float(b[0]) / 255, strength: Float(b[1]) / 255)
			case typeSimpleWeapon:
				// [0] start, [1] end, [2] strength, all 0...255
				guard b[2] > 0, b[1] > b[0] else { return .off }
				return .weapon(start: Float(b[0]) / 255, end: Float(b[1]) / 255, strength: Float(b[2]) / 255)
			case typeSimpleVibration:
				// [0] frequency, [1] amplitude, [2] position, all 0...255
				guard b[0] > 0, b[1] > 0 else { return .off }
				return .vibration(start: Float(b[2]) / 255, amplitude: Float(b[1]) / 255, frequency: Float(b[0]) / 255)
			default:
				return .unsupported(type)
			}
		}

		/// Zone i (0...9) as a trigger position 0...1.
		static func position(_ zone: Int) -> Float {
			Float(zone) / Float(zones - 1)
		}

		/// The 10 zone values 0...8 (0 = inactive) of a feedback or vibration effect:
		/// [0..1] the active zones (bit i = zone i), [2..5] 3 bits per zone, value - 1.
		static func zoneValues(_ b: [UInt8]) -> [Int] {
			let active = UInt16(b[0]) | UInt16(b[1]) << 8
			let packed = UInt32(b[2]) | UInt32(b[3]) << 8 | UInt32(b[4]) << 16 | UInt32(b[5]) << 24
			return (0..<zones).map { i in
				active & (1 << i) != 0 ? Int((packed >> (3 * UInt32(i))) & 7) + 1 : 0
			}
		}

		/// If the values are 0 up to a start zone and one value from there to the end:
		/// (start zone, value).
		static func uniformTail(_ values: [Int]) -> (Int, Int)? {
			guard let start = values.firstIndex(where: { $0 > 0 }) else { return nil }
			let value = values[start]
			return values[start...].allSatisfy { $0 == value } ? (start, value) : nil
		}

		/// Feedback zones to the simplest mode: one strength, a linear slope (as
		/// TriggerEffectGenerator's SlopeFeedback writes it), or one strength per zone.
		static func feedback(zones values: [Int]) -> AdaptiveTriggerMode {
			guard let start = values.firstIndex(where: { $0 > 0 }) else { return .off }
			if let (s, value) = uniformTail(values) {
				return .feedback(start: position(s), strength: Float(value) / 8)
			}
			let last = values[zones - 1]
			// The slope ends where the values stop changing
			var end = zones - 1
			while end > start && values[end - 1] == last { end -= 1 }
			let first = values[start]
			let isSlope = last > 0 && values[start...].allSatisfy { $0 > 0 } && (start...end).allSatisfy { x in
				let slope = Double(last - first) / Double(end - start)
				return values[x] == Int((Double(first) + slope * Double(x - start)).rounded(.toNearestOrEven))
			}
			if isSlope {
				return .slopeFeedback(start: position(start), end: position(end),
					startStrength: Float(first) / 8, endStrength: Float(last) / 8)
			}
			return .feedbackPositional(values.map { Float($0) / 8 })
		}

		/// The kind for the "unsupported" log.
		static func name(of type: UInt8) -> String {
			switch type {
			case 0x22: "Bow"
			case 0x23: "Galloping"
			case 0x27: "Machine"
			case 0x11: "Limited feedback"
			case 0x12: "Limited weapon"
			case 0xFC, 0xFD, 0xFE: "Debug"
			default: "unknown"
			}
		}
	}

	// MARK: - Haptic sound to envelope (pure, tested)

	/// The PS5's haptic sound: interleaved stereo S16 at 3 kHz (`sessionHapticsCallback`).
	enum HapticEnvelope {
		static let sampleRate: Double = 3000
		/// 10 ms windows.
		static let windowFrames = 30
		/// Smaller levels count as silence (about the SDL rumble path's threshold).
		static let floor: Float = 0.005

		/// The intensity (0...1) of each window of each channel: the RMS times sqrt(2) (the
		/// amplitude of a sine), times `gain`. The last window may be shorter.
		static func levels(_ samples: UnsafeBufferPointer<Int16>, gain: Float = 1,
			windowFrames: Int = windowFrames) -> (left: [Float], right: [Float]) {
			let frames = samples.count / 2
			guard frames > 0, windowFrames > 0 else { return ([], []) }
			var left: [Float] = [], right: [Float] = []
			let windows = (frames + windowFrames - 1) / windowFrames
			left.reserveCapacity(windows)
			right.reserveCapacity(windows)
			var frame = 0
			while frame < frames {
				let end = min(frame + windowFrames, frames)
				var sumL: Float = 0, sumR: Float = 0
				for i in frame..<end {
					let l = Float(samples[2 * i]), r = Float(samples[2 * i + 1])
					sumL += l * l
					sumR += r * r
				}
				let n = Float(end - frame)
				left.append(level(sumL / n, gain: gain))
				right.append(level(sumR / n, gain: gain))
				frame = end
			}
			return (left, right)
		}

		private static func level(_ meanSquare: Float, gain: Float) -> Float {
			let v = meanSquare.squareRoot() * Float(2).squareRoot() / 32767 * gain
			return v < floor ? 0 : min(v, 1)
		}
	}

	// MARK: - Feedback sink

	/// The feedback sink of `GameControllerSource`: `GameControllerFeedback` on the iPad,
	/// `MacControllerFeedback` (IOKit HID and Core Audio for a DualSense) on the Mac.
	protocol GameControllerFeedbackDriver: ControllerFeedbackSink {
		/// The source picked a controller (or none).
		@MainActor func attach(_ controller: GCController?)
		/// The stream started: read the settings and start the outputs.
		@MainActor func streamStarted(settings: SettingsStore)
		/// The stream ended: stop the outputs, triggers off.
		@MainActor func streamStopped()
	}

	/// Implements `ControllerFeedbackSink`.
	///
	/// All Core Haptics work runs on `queue`. `haptics(_:)` (lib/ thread) computes the
	/// envelope and hands it to the queue; it never waits. `lock` guards `active` and `gain`.
	/// The other members are used on the main actor only.
	final class GameControllerFeedback: GameControllerFeedbackDriver, @unchecked Sendable {
		private let queue = DispatchQueue(label: "com.chiaki.gamecontroller.haptics", qos: .userInteractive)
		private let lock = NSLock()
		// Guarded by `lock`:
		private var active = false
		private var gain: Float = 1
		// Queue only:
		private var channels: [HapticChannel] = []
		private var hapticGeneration: UInt64 = 0
		// Main actor only:
		@MainActor private weak var controller: GCController?
		@MainActor private var lastEffects: TriggerEffects?
		@MainActor private var loggedTriggerKinds: Set<UInt8> = []
		@MainActor private var loggedLightBar = false
		#if os(iOS)
		/// The haptic sound path (task TSK-613): the iOS output plays the haptics on the
		/// DualSense's channels 3 and 4. While it is active, Core Haptics stays off.
		private let hapticBus = HapticAudioBus.shared
		private var busObserver: (any NSObjectProtocol)?
		#endif

		init() {
			#if os(iOS)
			// No observer queue: a post with a queue waits for the block, and the output posts
			// under its engine lock. So the block only hands the work to the main queue.
			busObserver = NotificationCenter.default.addObserver(forName: HapticAudioBus.activeChanged,
				object: hapticBus, queue: nil) { [weak self] _ in
				DispatchQueue.main.async { [weak self] in
					MainActor.assumeIsolated { self?.hapticSoundChanged() }
				}
			}
			#endif
		}

		deinit {
			#if os(iOS)
			if let busObserver { NotificationCenter.default.removeObserver(busObserver) }
			#endif
		}

		// MARK: ControllerFeedbackSink

		/// `left` is the large (low-frequency) motor: the left handle. `right`: the right one.
		@MainActor func rumble(left: UInt8, right: UInt8) {
			#if os(iOS)
			if hapticBus.isActive {
				hapticBus.setRumble(left: left, right: right)
				return
			}
			#endif
			let levels = [Float(left) / 255, Float(right) / 255]
			queue.async { [self] in
				for (i, channel) in channels.enumerated() {
					channel.rumble = channels.count == 1 ? levels.max()! : levels[min(i, 1)]
					channel.send([(channel.level, 0)])
				}
			}
		}

		@MainActor func triggerEffects(_ effects: TriggerEffects) {
			lastEffects = effects
			applyTriggers()
		}

		nonisolated func haptics(_ samples: UnsafeBufferPointer<Int16>) {
			guard !samples.isEmpty, samples.count % 2 == 0 else { return }
			lock.lock()
			let isActive = active, gain = gain
			lock.unlock()
			guard isActive else { return }
			#if os(iOS)
			// The haptic sound: the haptic override scales it, the volume does not
			if hapticBus.isActive {
				hapticBus.push(samples, scale: Double(gain))
				return
			}
			#endif
			let levels = HapticEnvelope.levels(samples, gain: gain)
			let duration = Double(samples.count / 2) / HapticEnvelope.sampleRate
			queue.async { [self] in
				playHaptics(left: levels.left, right: levels.right, duration: duration)
			}
		}

		// MARK: Stream life and controller

		/// The source picked a controller (or none).
		@MainActor func attach(_ controller: GCController?) {
			guard controller !== self.controller else { return }
			self.controller = controller
			guard isActive else { return }
			makeChannels()
			applyTriggers()
		}

		/// The stream started: read the settings and start the haptic players.
		@MainActor func streamStarted(settings: SettingsStore) {
			lock.lock()
			active = true
			gain = Float(max(settings.hapticOverride, 0))
			lock.unlock()
			if !loggedLightBar {
				loggedLightBar = true
				Input.log.info("GameController: light bar not set: the session drops CHIAKI_EVENT_LED_COLOR (no sink method)")
			}
			makeChannels()
		}

		/// The stream ended: triggers off, haptic players stopped.
		@MainActor func streamStopped() {
			lock.lock()
			active = false
			lock.unlock()
			#if os(iOS)
			hapticBus.setRumble(left: 0, right: 0)
			#endif
			lastEffects = nil
			if let ds = controller?.extendedGamepad as? GCDualSenseGamepad {
				ds.leftTrigger.setModeOff()
				ds.rightTrigger.setModeOff()
			}
			queue.async { [self] in
				hapticGeneration &+= 1
				channels.forEach { $0.stop() }
				channels = []
			}
		}

		@MainActor private var isActive: Bool {
			lock.withLock { active }
		}

		#if os(iOS)
		/// The iOS output started or stopped the haptic sound (main queue).
		@MainActor private func hapticSoundChanged() {
			guard isActive else { return }
			if hapticBus.isActive {
				Input.log.info("GameController: haptic sound on the DualSense's channels 3 and 4; Core Haptics off")
			} else {
				Input.log.info("GameController: haptic sound stopped; Core Haptics on")
			}
			makeChannels()
		}
		#endif

		/// One engine per handle, or one for the whole controller if it has no handles.
		/// None while the haptic sound runs (iOS).
		@MainActor private func makeChannels() {
			var engines: [CHHapticEngine] = []
			#if os(iOS)
			let hapticSound = hapticBus.isActive
			#else
			let hapticSound = false
			#endif
			if !hapticSound, let haptics = controller?.haptics {
				let localities: [GCHapticsLocality] =
					haptics.supportedLocalities.contains(.leftHandle) && haptics.supportedLocalities.contains(.rightHandle)
					? [.leftHandle, .rightHandle] : [.default]
				engines = localities.compactMap { haptics.createEngine(withLocality: $0) }
				if engines.isEmpty {
					Input.log.warning("GameController: no haptic engine for \"\(controller?.vendorName ?? "controller")\"")
				}
			}
			let new = engines.map { HapticChannel(engine: $0) }
			queue.async { [self] in
				hapticGeneration &+= 1
				channels.forEach { $0.stop() }
				channels = new
				for channel in new {
					channel.start(on: queue)
				}
			}
		}

		/// Plays one haptics packet: one intensity step per 10 ms window, then back to the
		/// rumble level if no newer packet comes.
		private func playHaptics(left: [Float], right: [Float], duration: TimeInterval) {
			guard !channels.isEmpty else { return }
			let step = Double(HapticEnvelope.windowFrames) / HapticEnvelope.sampleRate
			for (i, channel) in channels.enumerated() {
				let env = channels.count == 1 ? zip(left, right).map { max($0, $1) } : (i == 0 ? left : right)
				guard let lastLevel = env.last else { continue }
				channel.send(env.enumerated().map { (max(channel.rumble, $0.element), Double($0.offset) * step) })
				channel.haptic = lastLevel
			}
			hapticGeneration &+= 1
			let generation = hapticGeneration
			queue.asyncAfter(deadline: .now() + duration + 0.03) { [self] in
				guard generation == hapticGeneration else { return }
				for channel in channels where channel.haptic > 0 {
					channel.haptic = 0
					channel.send([(channel.level, 0)])
				}
			}
		}

		/// Applies the last effects to the DualSense triggers.
		@MainActor private func applyTriggers() {
			guard let effects = lastEffects, let ds = controller?.extendedGamepad as? GCDualSenseGamepad else { return }
			apply(.parse(type: effects.typeLeft, bytes: effects.left), to: ds.leftTrigger)
			apply(.parse(type: effects.typeRight, bytes: effects.right), to: ds.rightTrigger)
		}

		@MainActor private func apply(_ mode: AdaptiveTriggerMode, to trigger: GCDualSenseAdaptiveTrigger) {
			switch mode {
			case .off:
				trigger.setModeOff()
			case .feedback(let start, let strength):
				trigger.setModeFeedbackWithStartPosition(start, resistiveStrength: strength)
			case .slopeFeedback(let start, let end, let startStrength, let endStrength):
				trigger.setModeSlopeFeedback(startPosition: start, endPosition: end,
					startStrength: startStrength, endStrength: endStrength)
			case .feedbackPositional(let values):
				var strengths = GCDualSenseAdaptiveTrigger.PositionalResistiveStrengths()
				withUnsafeMutableBytes(of: &strengths.values) { raw in
					let floats = raw.bindMemory(to: Float.self)
					for i in 0..<min(values.count, floats.count) { floats[i] = values[i] }
				}
				trigger.setModeFeedback(resistiveStrengths: strengths)
			case .weapon(let start, let end, let strength):
				trigger.setModeWeaponWithStartPosition(start, endPosition: end, resistiveStrength: strength)
			case .vibration(let start, let amplitude, let frequency):
				trigger.setModeVibrationWithStartPosition(start, amplitude: amplitude, frequency: frequency)
			case .vibrationPositional(let values, let frequency):
				var amplitudes = GCDualSenseAdaptiveTrigger.PositionalAmplitudes()
				withUnsafeMutableBytes(of: &amplitudes.values) { raw in
					let floats = raw.bindMemory(to: Float.self)
					for i in 0..<min(values.count, floats.count) { floats[i] = values[i] }
				}
				trigger.setModeVibration(amplitudes: amplitudes, frequency: frequency)
			case .unsupported(let type):
				trigger.setModeOff()
				if loggedTriggerKinds.insert(type).inserted {
					Input.log.warning(String(format: "GameController: trigger effect 0x%02x (%@) not supported; trigger off",
						type, AdaptiveTriggerMode.name(of: type)))
				}
			}
		}
	}

	// MARK: - Start rule (pure, tested)

	/// When a `HapticChannel` may start its engine (task TSK-613). iPadOS 27 fails every Core
	/// Haptics engine on the DualSense (DEC-605), and Core Haptics logs each failed start itself.
	/// So a failed channel stays failed: `send` never starts it again. A new channel comes
	/// with the next `attach` or `streamStarted`.
	struct HapticStartGate {
		/// The last start failed.
		private(set) var failed = false
		/// The failure was logged (once per channel).
		private(set) var logged = false
		/// The engine reset gave its one new start after a failure.
		private(set) var resetRetryUsed = false

		/// A start from `start(on:)` or after the engine stopped.
		var mayStart: Bool { !failed }

		/// The engine was reset. Returns true if the channel may try a start: always if it
		/// did not fail, else one time per channel.
		mutating func engineReset() -> Bool {
			guard failed else { return true }
			guard !resetRetryUsed else { return false }
			resetRetryUsed = true
			return true
		}

		mutating func startSucceeded() {
			failed = false
		}

		/// A start failed. Returns true if this failure must be logged (the first one).
		mutating func startFailed() -> Bool {
			failed = true
			guard !logged else { return false }
			logged = true
			return true
		}

		/// "CoreHaptics -4810" for an error of the domain "com.apple.CoreHaptics".
		static func describe(_ error: any Error) -> String {
			let e = error as NSError
			let domain = e.domain.hasPrefix("com.apple.") ? String(e.domain.dropFirst("com.apple.".count)) : e.domain
			return "\(domain) \(e.code)"
		}
	}

	// MARK: - Engine access

	/// What a `HapticChannel` uses of a haptic engine. `CoreHapticsEngine` in the app; a
	/// stand-in in the tests.
	protocol HapticEngineControl: AnyObject {
		/// `reset` and `stopped` run on any thread.
		func setHandlers(reset: @escaping @Sendable () -> Void, stopped: @escaping @Sendable (Int) -> Void)
		func clearHandlers()
		/// Starts the engine and a looping continuous player at intensity `level`.
		func startPlayer(level: Float) throws -> any HapticPlayerControl
		func stop()
	}

	protocol HapticPlayerControl: AnyObject {
		/// Intensity steps (value, seconds from now).
		func send(_ steps: [(Float, TimeInterval)])
		func stop()
	}

	/// `HapticEngineControl` on a `CHHapticEngine`.
	final class CoreHapticsEngine: HapticEngineControl {
		private let engine: CHHapticEngine

		init(_ engine: CHHapticEngine) {
			self.engine = engine
			engine.playsHapticsOnly = true
			engine.isAutoShutdownEnabled = false
		}

		func setHandlers(reset: @escaping @Sendable () -> Void, stopped: @escaping @Sendable (Int) -> Void) {
			engine.resetHandler = reset
			engine.stoppedHandler = { stopped($0.rawValue) }
		}

		func clearHandlers() {
			engine.resetHandler = {}
			engine.stoppedHandler = { _ in }
		}

		func startPlayer(level: Float) throws -> any HapticPlayerControl {
			try engine.start()
			let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
				CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
				CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
			], relativeTime: 0, duration: 30)
			let pattern = try CHHapticPattern(events: [event], parameters: [])
			let player = try engine.makeAdvancedPlayer(with: pattern)
			player.loopEnabled = true
			try player.start(atTime: CHHapticTimeImmediate)
			try player.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl,
				value: level, relativeTime: 0)], atTime: CHHapticTimeImmediate)
			return CoreHapticsPlayer(player)
		}

		func stop() {
			engine.stop(completionHandler: nil)
		}
	}

	final class CoreHapticsPlayer: HapticPlayerControl {
		private let player: CHHapticAdvancedPatternPlayer

		init(_ player: CHHapticAdvancedPatternPlayer) {
			self.player = player
		}

		func send(_ steps: [(Float, TimeInterval)]) {
			let parameters = steps.map {
				CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: $0.0, relativeTime: $0.1)
			}
			try? player.sendParameters(parameters, atTime: CHHapticTimeImmediate)
		}

		func stop() {
			try? player.stop(atTime: CHHapticTimeImmediate)
		}
	}

	// MARK: - Haptic channel

	/// One haptic engine with a looping continuous player. Its intensity control follows
	/// `level`. Used on the feedback queue only.
	///
	/// Start rule (`HapticStartGate`): `start(on:)` starts the player one time. A stopped
	/// engine starts again from its stopped handler; a reset engine from its reset handler.
	/// `send` never starts the player. After a failure the channel stays silent and logs one
	/// line with the error domain and code.
	final class HapticChannel: @unchecked Sendable {
		private let engine: any HapticEngineControl
		private let log: (String) -> Void
		private var player: (any HapticPlayerControl)?
		private var stopped = false
		private(set) var gate = HapticStartGate()
		/// Start attempts (tests).
		private(set) var startAttempts = 0
		/// 0...1 from the console's rumble.
		var rumble: Float = 0
		/// 0...1 from the last haptics window.
		var haptic: Float = 0
		var level: Float { max(rumble, haptic) }

		init(engine: any HapticEngineControl, log: @escaping (String) -> Void = { Input.log.error($0) }) {
			self.engine = engine
			self.log = log
		}

		convenience init(engine: CHHapticEngine) {
			self.init(engine: CoreHapticsEngine(engine))
		}

		var isPlaying: Bool { player != nil }

		func start(on queue: DispatchQueue) {
			engine.setHandlers(reset: { [weak self] in
				queue.async { [weak self] in self?.engineReset() }
			}, stopped: { [weak self] reason in
				Input.log.info("GameController: haptic engine stopped (\(reason))")
				queue.async { [weak self] in self?.engineStopped() }
			})
			startPlayer()
		}

		/// Sends intensity steps (value, seconds from now). Does nothing without a player.
		func send(_ steps: [(Float, TimeInterval)]) {
			guard let player, !steps.isEmpty else { return }
			player.send(steps)
		}

		func stop() {
			stopped = true
			engine.clearHandlers()
			player?.stop()
			player = nil
			engine.stop()
		}

		/// The engine's reset handler (on the queue): one new start, by the gate's rule.
		func engineReset() {
			player = nil
			guard !stopped, gate.engineReset() else { return }
			startPlayer(afterReset: true)
		}

		/// The engine's stopped handler (on the queue): start again if it did not fail.
		func engineStopped() {
			player = nil
			startPlayer()
		}

		/// Starts the engine and the player if the gate allows it.
		private func startPlayer(afterReset: Bool = false) {
			guard !stopped, player == nil, afterReset || gate.mayStart else { return }
			startAttempts += 1
			do {
				player = try engine.startPlayer(level: level)
				gate.startSucceeded()
			} catch {
				if gate.startFailed() {
					log("GameController: haptic player failed (\(HapticStartGate.describe(error))), haptics off for this controller until the next stream: \(error.localizedDescription)")
				}
			}
		}
	}
}
