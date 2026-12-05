// The DualSense effect report and the haptics-to-rumble rules of the Mac controller
// feedback (Input.MacControllerFeedback, task TSK-610). They came from the SDL sink, which task TSK-612
// removed. A port of controllermanager.cpp (SetRumble, SetTriggerEffects, SetDualsenseMic)
// and streamsession.cpp (PushHapticsFrame).
//
// macOS only (docs/ipados/README.md, CON-604).

import Foundation

extension Input {
	// MARK: - DualSense output report

	/// The DualSense effects report (`DS5EffectsState_t`, 47 bytes, from SDL's
	/// testgamecontroller.c). The HID output report carries it (DualSenseHID.swift).
	enum DualSenseEffect {
		static let size = 47
		static let enableBits1 = 0
		static let enableBits2 = 1
		static let rumbleRight = 2
		static let rumbleLeft = 3
		static let micLightMode = 8
		static let audioMuteBits = 9
		static let rightTrigger = 10
		static let leftTrigger = 21
		/// `rgucUnknown1[4]`: the rumble and trigger intensity.
		static let intensity = 36
		static let enableBits3 = 38

		/// `Controller::SetDualSenseRumble`.
		static func rumble(left: UInt8, right: UInt8, edge: Bool, firmware: UInt16, intensity: UInt8) -> [UInt8] {
			var r = [UInt8](repeating: 0, count: size)
			// Like SDL's DualSense driver: the Edge and firmware 0 take the current rumble bits
			if !edge && firmware != 0 && firmware < 0x0224 {
				r[enableBits1] |= 0x01
				r[rumbleLeft] = left >> 1
				r[rumbleRight] = right >> 1
			} else {
				r[enableBits3] |= 0x04
				r[rumbleLeft] = left
				r[rumbleRight] = right
			}
			r[self.intensity] = intensity
			r[enableBits2] |= 0x40
			r[enableBits1] |= 0x02
			return r
		}

		/// `Controller::SetTriggerEffects`. `left` and `right` are 10 bytes.
		static func triggers(typeLeft: UInt8, left: [UInt8], typeRight: UInt8, right: [UInt8], intensity: UInt8) -> [UInt8] {
			var r = [UInt8](repeating: 0, count: size)
			r[self.intensity] = intensity
			r[enableBits2] |= 0x40
			r[enableBits1] |= 0x04 | 0x08 // left and right trigger
			r[leftTrigger] = typeLeft
			r[rightTrigger] = typeRight
			for i in 0..<10 {
				r[leftTrigger + 1 + i] = i < left.count ? left[i] : 0
				r[rightTrigger + 1 + i] = i < right.count ? right[i] : 0
			}
			return r
		}

		/// `Controller::SetDualsenseMic`.
		static func mic(on: Bool) -> [UInt8] {
			var r = [UInt8](repeating: 0, count: size)
			r[enableBits2] |= 0x01 | 0x02 // mic light, mic
			r[micLightMode] = on ? 0x01 : 0x00
			r[audioMuteBits] = on ? 0x08 : 0x00
			return r
		}
	}

	// MARK: - Haptics to rumble

	/// streamsession.cpp HAPTIC_RUMBLE_MIN_STRENGTH.
	static let hapticRumbleMinStrength: UInt32 = 100

	/// Scales one channel of the haptics-to-rumble fallback by the "Rumble haptics intensity"
	/// setting (the switch in `StreamSession::PushHapticsFrame`). Values above zero get the
	/// floor 1 << 9, for controllers that shift the value right by up to 9 bits.
	static func scaleHapticRumble(_ value: UInt32, intensity: SettingsStore.RumbleHapticsIntensity) -> UInt16 {
		let scaled: UInt32
		switch intensity {
		case .off: return 0
		case .veryWeak: scaled = value / 5
		case .weak: scaled = value / 2
		case .normal: scaled = value
		case .strong: scaled = value * 2
		case .veryStrong: scaled = value * 5
		}
		let clamped = UInt16(clamping: scaled)
		return clamped > 0 && clamped < (1 << 9) ? 1 << 9 : clamped
	}

	/// The rumble strength for one haptics frame (interleaved stereo Int16), or nil if both
	/// channels stay below the threshold. `StreamSession::PushHapticsFrame`, rumble branch.
	static func hapticRumbleStrength(_ samples: UnsafeBufferPointer<Int16>,
		intensity: SettingsStore.RumbleHapticsIntensity) -> UInt16? {
		let frames = samples.count / 2
		guard frames > 0, intensity != .off else { return nil }
		var sumLeft: UInt32 = 0, sumRight: UInt32 = 0
		for i in 0..<frames {
			sumLeft &+= UInt32(samples[2 * i].magnitude) * 2
			sumRight &+= UInt32(samples[2 * i + 1].magnitude) * 2
		}
		var left = sumLeft / UInt32(frames)
		var right = sumRight / UInt32(frames)
		left = left > hapticRumbleMinStrength ? left : 0
		right = right > hapticRumbleMinStrength ? right : 0
		if left == 0 && right == 0 { return nil }
		return max(scaleHapticRumble(left, intensity: intensity), scaleHapticRumble(right, intensity: intensity))
	}
}

extension Input {
	/// The constants of the controller feedback (streamsession.cpp).
	enum Feedback {
		/// The substring of the DualSense audio device name (DUALSENSE_AUDIO_DEVICE_NEEDLE).
		static let dualSenseAudioNeedle = "Wireless Controller"
		/// RUMBLE_HAPTICS_PACKETS_PER_RUMBLE.
		static let rumblePacketsPerRumble = 3
		/// `StreamSession::RetryHaptics`: the delays between the haptics device retries.
		static let retryDelaysMs = [500, 1000, 1000, 2000, 2000, 4000, 4000]
	}
}
