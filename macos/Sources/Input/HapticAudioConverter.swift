// The PS5's haptic stream as sound for the DualSense's channels 3 and 4: the remix and
// resampler of task TSK-610, moved unchanged from Platform/macOS/Input/HapticAudio.swift (task TSK-613)
// so that the iOS haptic sound (`HapticAudioBus`) uses it too. Shared by macOS and iOS.

import Foundation

extension Input {
	// MARK: - Remix and resample (pure, tested)

	/// Stereo 3 kHz haptics to 4-channel 48 kHz: channels 1 and 2 silent, channels 3 and 4
	/// the left and right haptics times the haptic override. Linear interpolation between
	/// input frames; it keeps the last frame for the next packet.
	struct HapticAudioConverter {
		static let inputRate = 3000
		static let outputRate = 48000
		static let ratio = outputRate / inputRate
		static let outputChannels = 4

		private var previous: (Int32, Int32) = (0, 0)

		/// `samples`: interleaved stereo. `scale`: the haptic override (1 = unchanged).
		/// Returns interleaved 4-channel samples, `ratio` frames per input frame.
		mutating func convert(_ samples: UnsafeBufferPointer<Int16>, scale: Double) -> [Int16] {
			let frames = samples.count / 2
			var out = [Int16](repeating: 0, count: frames * Self.ratio * Self.outputChannels)
			let scaled = !(scale > 0.99 && scale < 1.01)
			var o = 0
			for i in 0..<frames {
				var l = Int32(samples[2 * i]), r = Int32(samples[2 * i + 1])
				if scaled {
					l = Int32(clamping: Int64((Double(l) * scale).rounded(.towardZero)))
					r = Int32(clamping: Int64((Double(r) * scale).rounded(.towardZero)))
				}
				let (pl, pr) = previous
				for k in 1...Self.ratio {
					out[o + 2] = Int16(clamping: pl + (l - pl) * Int32(k) / Int32(Self.ratio))
					out[o + 3] = Int16(clamping: pr + (r - pr) * Int32(k) / Int32(Self.ratio))
					o += Self.outputChannels
				}
				previous = (l, r)
			}
			return out
		}

		mutating func reset() {
			previous = (0, 0)
		}
	}
}
