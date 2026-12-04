// Controller feedback from the stream (task I2): rumble, adaptive triggers and DualSense
// haptics. A port of controllermanager.cpp (SetRumble, SetTriggerEffects, SetHapticRumble)
// and streamsession.cpp (InitHaptics, ConnectHaptics, WaitHaptics, RetryHaptics,
// PushHapticsFrame, ConnectRumbleHaptics).

import Foundation
import Observation
import CChiaki

extension Input {
	// MARK: - DualSense output report

	/// The DualSense effects report that SDL_GameControllerSendEffect takes
	/// (`DS5EffectsState_t`, 47 bytes, from SDL's testgamecontroller.c).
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

	/// Handheld pads (Steam Deck, ...) do not rumble while a separate controller is
	/// connected (streamsession.cpp `haptics_handheld`).
	@MainActor
	static func rumbleTargets(_ controllers: [Controller]) -> [Controller] {
		var handheldCounter = 0
		for c in controllers {
			if c.isHandheld { handheldCounter += 1 }
			if !c.isHandheld && !c.isSteamVirtualUnmasked { handheldCounter -= 1 }
		}
		return controllers.filter { handheldCounter >= 1 || !$0.isHandheld }
	}

	// MARK: - Feedback sink

	/// Implements `ControllerFeedbackSink`.
	///
	/// `haptics(_:)` runs on a lib/ thread. Everything it reads (the haptics audio device, the
	/// resampler, the settings copy and the rumble queue) is guarded by `lock`. The other
	/// members are used on the main actor only.
	final class Feedback: ControllerFeedbackSink, @unchecked Sendable {
		/// The substring of the DualSense audio device name (DUALSENSE_AUDIO_DEVICE_NEEDLE).
		static let dualSenseAudioNeedle = "Wireless Controller"
		/// streamsession.cpp `haptics_buffer_size`: 10 ms at 48 kHz.
		static let hapticsBufferFrames: UInt16 = 480
		/// RUMBLE_HAPTICS_PACKETS_PER_RUMBLE.
		static let rumblePacketsPerRumble = 3
		static let retryDelaysMs = [500, 1000, 1000, 2000, 2000, 4000, 4000]

		private let lock = NSLock()
		// Guarded by `lock`:
		private var active = false
		private var hapticsDevice: SDL_AudioDeviceID = 0
		private var resampler: OpaquePointer?
		private var rumbleIntensity: SettingsStore.RumbleHapticsIntensity = .normal
		private var hapticOverride: Double = 1
		private var hasRumbleTargets = false
		private var rumbleQueue: [UInt16] = []

		// Main actor only:
		@MainActor private weak var controllerManager: ControllerManager?
		@MainActor private var retryGeneration: UInt64 = 0
		@MainActor private var retryAttempt = 0
		@MainActor private var rumbleTimer: Timer?
		@MainActor private var rumbleHapticsOn = false
		/// The DualSense rumble and trigger intensity byte (`DualSenseIntensityChanged`).
		/// The contract has no event for it, so it keeps the Qt default 0.
		@MainActor private var dualSenseIntensity: UInt8 = 0

		@MainActor
		init(controllerManager: ControllerManager) {
			self.controllerManager = controllerManager
		}

		@MainActor private var controllers: [Controller] { controllerManager?.controllers ?? [] }

		// MARK: ControllerFeedbackSink

		@MainActor func rumble(left: UInt8, right: UInt8) {
			for controller in Input.rumbleTargets(controllers) {
				controller.setRumble(left: left, right: right, intensity: dualSenseIntensity)
			}
		}

		@MainActor func triggerEffects(_ effects: TriggerEffects) {
			for controller in controllers {
				controller.setTriggerEffects(typeLeft: effects.typeLeft, left: effects.left,
					typeRight: effects.typeRight, right: effects.right, intensity: dualSenseIntensity)
			}
		}

		nonisolated func haptics(_ samples: UnsafeBufferPointer<Int16>) {
			guard !samples.isEmpty, samples.count % 2 == 0 else { return }
			lock.lock()
			defer { lock.unlock() }
			guard active else { return }
			if rumbleIntensity != .off && hapticsDevice == 0 {
				// No haptics audio device: turn the haptics into rumble
				if hasRumbleTargets, let strength = Input.hapticRumbleStrength(samples, intensity: rumbleIntensity) {
					if rumbleQueue.count >= 60 { rumbleQueue.removeFirst(rumbleQueue.count - 59) }
					rumbleQueue.append(strength)
				}
				return
			}
			guard hapticsDevice != 0, let resampler else { return }
			// Remix stereo to 4 channels: channels 3 and 4 drive the DualSense actuators
			let frames = samples.count / 2
			var quad = [Int16](repeating: 0, count: frames * 4)
			let scale = hapticOverride
			let scaled = !(scale > 0.99 && scale < 1.01)
			for i in 0..<frames {
				var l = Int32(samples[2 * i]), r = Int32(samples[2 * i + 1])
				if scaled {
					l = Int32(Double(l) * scale)
					r = Int32(Double(r) * scale)
				}
				quad[4 * i + 2] = Int16(clamping: l)
				quad[4 * i + 3] = Int16(clamping: r)
			}
			// Resample 3 kHz to 48 kHz
			let putOK = quad.withUnsafeBytes { SDL_AudioStreamPut(resampler, $0.baseAddress, Int32($0.count)) == 0 }
			guard putOK else { return }
			let available = Int(SDL_AudioStreamAvailable(resampler))
			guard available > 0 else { return }
			var out = [UInt8](repeating: 0, count: available)
			let got = out.withUnsafeMutableBytes { SDL_AudioStreamGet(resampler, $0.baseAddress, Int32(available)) }
			guard got > 0 else { return }
			// Keep at most 60 ms queued so haptics do not fall behind after a network stall
			let mostQueued = UInt32(Self.hapticsBufferFrames) * 4 * 2 * 6
			if SDL_GetQueuedAudioSize(hapticsDevice) > mostQueued {
				SDL_ClearQueuedAudio(hapticsDevice)
			}
			_ = out.withUnsafeBytes { SDL_QueueAudio(hapticsDevice, $0.baseAddress, UInt32(got)) }
		}

		// MARK: Stream life

		/// The stream started: copy the settings and start the rumble-haptics timer.
		@MainActor func streamStarted(settings: SettingsStore) {
			lock.lock()
			active = true
			rumbleIntensity = settings.rumbleHapticsIntensity
			hapticOverride = settings.hapticOverride
			rumbleQueue.removeAll()
			lock.unlock()
			controllersChanged()
			rumbleTimer?.invalidate()
			let timer = Timer(timeInterval: Double(Self.rumblePacketsPerRumble * 10) / 1000, repeats: true) { [weak self] _ in
				MainActor.assumeIsolated { self?.rumbleTick() }
			}
			RunLoop.main.add(timer, forMode: .common)
			rumbleTimer = timer
			if controllers.contains(where: \.isAnyDualSense) {
				waitHapticsLater()
			}
		}

		/// The stream ended: close the haptics device, stop rumble and clear the triggers.
		@MainActor func streamStopped() {
			rumbleTimer?.invalidate()
			rumbleTimer = nil
			disconnectHaptics()
			lock.lock()
			active = false
			rumbleQueue.removeAll()
			lock.unlock()
			let clear = [UInt8](repeating: 0, count: 10)
			for controller in controllers {
				controller.setRumble(left: 0, right: 0, intensity: dualSenseIntensity)
				controller.setTriggerEffects(typeLeft: 0x05, left: clear, typeRight: 0x05, right: clear, intensity: dualSenseIntensity)
			}
			rumbleHapticsOn = false
		}

		@MainActor var isActive: Bool {
			lock.lock()
			defer { lock.unlock() }
			return active
		}

		@MainActor var hasHapticsDevice: Bool {
			lock.lock()
			defer { lock.unlock() }
			return hapticsDevice != 0
		}

		/// Controllers were added or removed (`UpdateGamepads`).
		@MainActor func controllersChanged(added: [Controller] = [], removed: [Controller] = []) {
			let targets = !Input.rumbleTargets(controllers).isEmpty
			lock.lock()
			hasRumbleTargets = targets
			let streaming = active
			lock.unlock()
			guard streaming else { return }
			if removed.contains(where: \.isAnyDualSense) {
				disconnectHaptics()
			}
			if added.contains(where: \.isAnyDualSense) || (removed.contains(where: \.isAnyDualSense)
				&& controllers.contains(where: \.isAnyDualSense)) {
				waitHapticsLater()
			}
		}

		/// An audio output device appeared. A DualSense's haptics device can appear well after
		/// the controller.
		@MainActor func audioOutputAdded(names: [String]) {
			guard isActive, !hasHapticsDevice, names.contains(where: { $0.contains(Self.dualSenseAudioNeedle) }),
				controllers.contains(where: \.isAnyDualSense) else { return }
			// Restart the retries: the device may not open for a moment after it appears
			waitHaptics()
		}

		// MARK: Haptics device

		/// Connect the haptics device with a delay, to give the sound system time to set up.
		@MainActor private func waitHapticsLater() {
			guard !hasHapticsDevice else { return }
			DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
				MainActor.assumeIsolated {
					guard let self, self.isActive else { return }
					self.waitHaptics()
				}
			}
		}

		/// `StreamSession::WaitHaptics`.
		@MainActor func waitHaptics() {
			retryAttempt = 0
			retryGeneration &+= 1
			retryHaptics(generation: retryGeneration)
		}

		/// `StreamSession::RetryHaptics`: try again with a growing delay, while a DualSense
		/// that may be wired is connected (one on battery has no audio device).
		@MainActor private func retryHaptics(generation: UInt64) {
			guard generation == retryGeneration, isActive else { return }
			if connectHaptics() { return }
			let possiblyWired = controllers.contains { $0.isAnyDualSense && !$0.isWireless }
			guard possiblyWired, retryAttempt < Self.retryDelaysMs.count else { return }
			let delay = Self.retryDelaysMs[retryAttempt]
			retryAttempt += 1
			DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
				MainActor.assumeIsolated { self?.retryHaptics(generation: generation) }
			}
		}

		/// `StreamSession::ConnectHaptics`. Returns true if the device is open.
		@MainActor private func connectHaptics() -> Bool {
			if hasHapticsDevice { return true }
			Input.log.warning("If haptics aren't working, configure your DualSense audio device as quadraphonic in Audio MIDI Setup")
			var want = SDL_AudioSpec()
			want.freq = 48000
			want.format = SDL_AudioFormat(AUDIO_S16LSB)
			want.channels = 4
			want.samples = Self.hapticsBufferFrames
			want.callback = nil
			for i in 0..<SDL_GetNumAudioDevices(0) {
				guard let cName = SDL_GetAudioDeviceName(i, 0) else { continue }
				let name = String(cString: cName)
				guard name.contains(Self.dualSenseAudioNeedle) else { continue }
				var have = SDL_AudioSpec()
				let device = SDL_OpenAudioDevice(cName, 0, &want, &have, 0)
				if device == 0 {
					Input.log.error("Could not open SDL audio device \(name) for haptics output: \(String(cString: SDL_GetError()))")
					continue
				}
				guard let stream = SDL_NewAudioStream(SDL_AudioFormat(AUDIO_S16LSB), 4, 3000,
					have.format, have.channels, have.freq) else {
					Input.log.error("Failed to build the haptics resampler: \(String(cString: SDL_GetError()))")
					SDL_CloseAudioDevice(device)
					return false
				}
				SDL_PauseAudioDevice(device, 0)
				lock.lock()
				hapticsDevice = device
				resampler = stream
				lock.unlock()
				Input.log.info("Haptics audio device '\(name)' opened with \(have.channels) channels @ \(have.freq) Hz")
				let clear = [UInt8](repeating: 0, count: 10)
				for controller in controllers where controller.isAnyDualSense {
					controller.setTriggerEffects(typeLeft: 0x05, left: clear, typeRight: 0x05, right: clear, intensity: dualSenseIntensity)
				}
				return true
			}
			Input.log.warning("A DualSense is connected, but its audio device for haptics was not found")
			return false
		}

		/// `StreamSession::DisconnectHaptics`.
		@MainActor private func disconnectHaptics() {
			retryGeneration &+= 1
			lock.lock()
			if hapticsDevice != 0 {
				SDL_CloseAudioDevice(hapticsDevice)
				hapticsDevice = 0
			}
			if let resampler {
				SDL_FreeAudioStream(resampler)
				self.resampler = nil
			}
			lock.unlock()
		}

		/// The rumble-haptics timer of `ConnectRumbleHaptics`: average the queued strengths
		/// and send them as rumble.
		@MainActor private func rumbleTick() {
			lock.lock()
			var strength: UInt32 = 0
			for _ in 0..<Self.rumblePacketsPerRumble where !rumbleQueue.isEmpty {
				strength += UInt32(rumbleQueue.removeFirst())
			}
			lock.unlock()
			strength /= UInt32(Self.rumblePacketsPerRumble)
			let value = UInt16(clamping: strength)
			if value > 0 || rumbleHapticsOn {
				for controller in Input.rumbleTargets(controllers) {
					controller.setHapticRumble(left: value, right: value, intensity: dualSenseIntensity)
				}
			}
			rumbleHapticsOn = value > 0
		}
	}
}

// MARK: - Controller output

extension Input.Controller {
	/// `Controller::SetRumble`: 8-bit rumble from the console.
	func setRumble(left: UInt8, right: UInt8, intensity: UInt8) {
		guard let handle else { return }
		if isAnyDualSense {
			sendEffect(Input.DualSenseEffect.rumble(left: left, right: right, edge: isDualSenseEdge,
				firmware: firmwareVersion, intensity: intensity))
		} else {
			SDL_GameControllerRumble(handle, UInt16(left) << 8, UInt16(right) << 8, 5000)
		}
	}

	/// `Controller::SetHapticRumble`: 16-bit rumble made from the haptics audio.
	func setHapticRumble(left: UInt16, right: UInt16, intensity: UInt8) {
		guard let handle else { return }
		if isAnyDualSense {
			sendEffect(Input.DualSenseEffect.rumble(left: UInt8(left >> 8), right: UInt8(right >> 8),
				edge: isDualSenseEdge, firmware: firmwareVersion, intensity: intensity))
		} else {
			SDL_GameControllerRumble(handle, left, right, 5000)
		}
	}

	/// `Controller::SetTriggerEffects`. Only a DualSense has adaptive triggers.
	func setTriggerEffects(typeLeft: UInt8, left: [UInt8], typeRight: UInt8, right: [UInt8], intensity: UInt8) {
		guard isAnyDualSense, handle != nil else { return }
		sendEffect(Input.DualSenseEffect.triggers(typeLeft: typeLeft, left: left, typeRight: typeRight,
			right: right, intensity: intensity))
	}

	/// `Controller::SetDualsenseMic`: the mic LED. The contract has no mute event yet.
	func setDualSenseMic(on: Bool) {
		guard isAnyDualSense, handle != nil else { return }
		sendEffect(Input.DualSenseEffect.mic(on: on))
	}

	/// Clears the trigger effects and the rumble (`Controller::~Controller`).
	func clearFeedback() {
		let clear = [UInt8](repeating: 0, count: 10)
		setTriggerEffects(typeLeft: 0x05, left: clear, typeRight: 0x05, right: clear, intensity: 0)
		setRumble(left: 0, right: 0, intensity: 0)
	}

	private func sendEffect(_ bytes: [UInt8]) {
		guard let handle else { return }
		bytes.withUnsafeBytes { raw in
			_ = SDL_GameControllerSendEffect(handle, raw.baseAddress, Int32(raw.count))
		}
	}
}
