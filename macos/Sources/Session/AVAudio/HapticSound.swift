// The DualSense haptics as sound on iOS (task HP, docs/ipados/README.md C5). On USB, iPadOS
// routes the stream sound to the DualSense's audio device, which has 4 output channels. As
// on the Mac (task WI), channels 3 and 4 drive the haptic actuators: `AVAudioOutput` opens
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

	/// The probe tone of `CHIAKI_HAPTIC_AUDIO_PROBE=1` (pure, tested): 0.5 s of a quiet
	/// 150 Hz sine (amplitude 0.1) on channels 3 and 4 only. Render thread only.
	struct HapticProbeTone {
		static let frequency: Double = 150
		static let amplitude: Float = 0.1
		static let seconds: Double = 0.5

		/// Frames still to play.
		private(set) var remaining: Int
		private let step: Double
		private var phase: Double = 0

		init(rate: Double) {
			remaining = Int(rate * Self.seconds)
			step = 2 * Double.pi * Self.frequency / rate
		}

		/// True when the tone is over.
		var isDone: Bool { remaining == 0 }

		/// Adds the next frames of the tone to `ch3` and `ch4` (clamped to -1...1). Returns
		/// the frames written.
		@discardableResult
		mutating func add(to ch3: UnsafeMutablePointer<Float>, _ ch4: UnsafeMutablePointer<Float>, frames: Int) -> Int {
			let n = min(frames, remaining)
			for i in 0..<n {
				let v = Self.amplitude * Float(sin(phase))
				ch3[i] = max(-1, min(1, ch3[i] + v))
				ch4[i] = max(-1, min(1, ch4[i] + v))
				phase += step
				if phase > 2 * Double.pi { phase -= 2 * Double.pi }
			}
			remaining -= n
			return n
		}
	}
}
