// The DualSense haptics as sound on iOS (task TSK-613, docs/ipados/README.md CON-605). On USB, iPadOS
// routes the stream sound to the DualSense's audio device, which has 4 output channels. As
// on the Mac (task TSK-610), channels 3 and 4 drive the haptic actuators: `AVAudioOutput` opens
// the output with 4 channels, the stream sound on channels 1 and 2.
//
// The pure parts below build on both platforms so the Mac tests reach them. Only the iOS
// output uses them: the Mac path does not change.

import Foundation

extension Session {
	/// When the iOS output plays the haptics as sound (pure, tested).
	enum HapticSoundRoute {
		/// The DualSense's audio port name contains this text.
		static let portNeedle = "Wireless Controller"
		/// Output channels 3 and 4 carry the haptics.
		static let channels = 4
		/// `Input.HapticAudioConverter` gives 48 kHz.
		static let rate: Double = 48000
		/// Off by default (owner test 2026-12-05, iPadOS 27.2, DualSense on USB): the output
		/// wrote the haptics to channels 3 and 4 (peaks 0.5 to 0.8, identity channel map) and
		/// the owner felt nothing. iPadOS does not pass these channels to the actuators.
		/// `CHIAKI_HAPTIC_AUDIO=1` turns it on again, to test a later iPadOS.
		static let enabled = ProcessInfo.processInfo.environment["CHIAKI_HAPTIC_AUDIO"] == "1"

		/// True if an output port is the DualSense and the session can give 4 or more
		/// output channels: then ask the session for 4 channels.
		static func wantsHapticSound(portNames: [String], maximumOutputChannels: Int) -> Bool {
			maximumOutputChannels >= channels && portNames.contains { $0.contains(portNeedle) }
		}

		/// True if the output plays the haptics: the route wants it, the hardware format
		/// has 4 or more channels and the stream runs at 48 kHz.
		static func usesHapticSound(portNames: [String], maximumOutputChannels: Int,
			hardwareChannels: Int, streamRate: Double) -> Bool {
			wantsHapticSound(portNames: portNames, maximumOutputChannels: maximumOutputChannels)
				&& hardwareChannels >= channels && streamRate == rate
		}
	}

	/// The probe tone of `CHIAKI_HAPTIC_AUDIO_PROBE=1` (pure, tested): 1.5 s of a 150 Hz sine
	/// (amplitude 0.5) on channels 3 and 4 only, again every 10 s, so the owner can feel it
	/// at any time. Render thread only.
	struct HapticProbeTone {
		static let frequency: Double = 150
		static let amplitude: Float = 0.5
		static let seconds: Double = 1.5
		static let period: Double = 10

		/// Frames of one tone and of one period.
		let toneFrames: Int
		let periodFrames: Int
		/// The frame in the current period.
		private(set) var position = 0
		private let step: Double
		private var phase: Double = 0

		init(rate: Double) {
			toneFrames = Int(rate * Self.seconds)
			periodFrames = Int(rate * Self.period)
			step = 2 * Double.pi * Self.frequency / rate
		}

		/// Adds the next `frames` frames to `ch3` and `ch4` (clamped to -1...1): the tone in
		/// the first 1.5 s of each period, nothing in the rest. Returns the tone frames.
		@discardableResult
		mutating func add(to ch3: UnsafeMutablePointer<Float>, _ ch4: UnsafeMutablePointer<Float>, frames: Int) -> Int {
			var written = 0
			for i in 0..<frames {
				if position < toneFrames {
					let v = Self.amplitude * Float(sin(phase))
					ch3[i] = max(-1, min(1, ch3[i] + v))
					ch4[i] = max(-1, min(1, ch4[i] + v))
					phase += step
					if phase > 2 * Double.pi { phase -= 2 * Double.pi }
					written += 1
				} else {
					phase = 0
				}
				position += 1
				if position == periodFrames { position = 0 }
			}
			return written
		}
	}
}
