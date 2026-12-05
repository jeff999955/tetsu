// The Mac controller feedback without SDL (task TSK-610, decisions DEC-606 and DEC-607). It implements
// `ControllerFeedbackSink` for the GameController source on the Mac:
//
// - DualSense rumble and adaptive triggers: the effect reports of `Input.DualSenseEffect`
//   through IOKit HID (DualSenseHID.swift), on USB and Bluetooth. If the HID device does not
//   open or a report fails, it logs once and uses GameController for that controller.
// - DualSense haptics: the PS5's haptic sound on channels 3 and 4 of the DualSense's audio
//   device (HapticAudio.swift). Without that device (Bluetooth): haptics to rumble.
// - Other controllers: GameController (Core Haptics rumble), through
//   `Input.GameControllerFeedback`.
//
// The rules are those of the SDL sink (removed in task TSK-612): the "Rumble haptics
// intensity" and haptic override settings, the haptics device retry delays, and the
// rumble-haptics timer. The source drives one controller, so the handheld rule
// (`Input.rumbleTargets`) has one controller to keep: it always rumbles.
//
// macOS only (docs/ipados/README.md, CON-604).

import Foundation
import GameController
import IOKit

extension Input {
	// MARK: - Routing rules (pure, tested)

	enum MacFeedbackRules {
		/// Where rumble and trigger effects go.
		enum OutputRoute: Equatable {
			case hid
			case gameController
		}

		/// HID for a DualSense whose HID device is open; else GameController.
		static func outputRoute(isDualSense: Bool, hidOpen: Bool) -> OutputRoute {
			isDualSense && hidOpen ? .hid : .gameController
		}

		/// Where one haptics packet goes.
		enum HapticsRoute: Equatable {
			case audio
			case rumble
			case drop
		}

		/// `StreamSession::PushHapticsFrame`: the audio device if open; else rumble if the
		/// intensity setting is not Off and a controller can rumble; else nothing.
		static func hapticsRoute(active: Bool, audioOpen: Bool, intensity: SettingsStore.RumbleHapticsIntensity,
			hasRumbleTarget: Bool) -> HapticsRoute {
			guard active else { return .drop }
			if audioOpen { return .audio }
			return intensity != .off && hasRumbleTarget ? .rumble : .drop
		}

		/// `RetryHaptics`: retry only while the DualSense may be wired (not on Bluetooth).
		static func mayRetryHaptics(isDualSense: Bool, isBluetooth: Bool, attempt: Int) -> Bool {
			isDualSense && !isBluetooth && attempt < Feedback.retryDelaysMs.count
		}
	}

	// MARK: - Sink

	/// Implements `ControllerFeedbackSink` on the Mac. `haptics(_:)` runs on a lib/ thread;
	/// what it reads is guarded by `lock` (or thread-safe in `HapticAudioOutput`). The other
	/// members are used on the main actor only.
	final class MacControllerFeedback: GameControllerFeedbackDriver, @unchecked Sendable {
		/// The fallback and the output for other controllers.
		let gameController = GameControllerFeedback()
		let hapticAudio = HapticAudioOutput()

		private let lock = NSLock()
		// Guarded by `lock`:
		private var active = false
		private var rumbleIntensity: SettingsStore.RumbleHapticsIntensity = .normal
		private var hapticOverride: Double = 1
		private var hasRumbleTarget = false
		private var rumbleQueue: [UInt16] = []

		// Main actor only:
		@MainActor private weak var controller: GCController?
		@MainActor private(set) var hid: DualSenseHIDDevice?
		@MainActor private var settings: SettingsStore?
		@MainActor private var lastEffects: TriggerEffects?
		@MainActor private var loggedHIDFailure = false
		@MainActor private var retryGeneration: UInt64 = 0
		@MainActor private var retryAttempt = 0
		@MainActor private var rumbleTimer: Timer?
		@MainActor private var rumbleHapticsOn = false
		@MainActor private var watcher: AudioOutputWatcher?
		/// The DualSense intensity byte. The contract has no event for it: the Qt default 0.
		@MainActor private let dualSenseIntensity: UInt8 = 0

		@MainActor
		init() {}

		@MainActor private var isDualSense: Bool { controller?.extendedGamepad is GCDualSenseGamepad }
		@MainActor private var route: MacFeedbackRules.OutputRoute {
			MacFeedbackRules.outputRoute(isDualSense: isDualSense, hidOpen: hid != nil)
		}

		// MARK: ControllerFeedbackSink

		@MainActor func rumble(left: UInt8, right: UInt8) {
			switch route {
			case .hid: sendRumble(left: left, right: right)
			case .gameController: gameController.rumble(left: left, right: right)
			}
		}

		@MainActor func triggerEffects(_ effects: TriggerEffects) {
			lastEffects = effects
			switch route {
			case .hid: sendTriggers(effects)
			case .gameController: gameController.triggerEffects(effects)
			}
		}

		nonisolated func haptics(_ samples: UnsafeBufferPointer<Int16>) {
			guard !samples.isEmpty, samples.count % 2 == 0 else { return }
			lock.lock()
			defer { lock.unlock() }
			switch MacFeedbackRules.hapticsRoute(active: active, audioOpen: hapticAudio.isOpen,
				intensity: rumbleIntensity, hasRumbleTarget: hasRumbleTarget) {
			case .audio:
				hapticAudio.push(samples, scale: hapticOverride)
			case .rumble:
				if let strength = Input.hapticRumbleStrength(samples, intensity: rumbleIntensity) {
					if rumbleQueue.count >= 60 { rumbleQueue.removeFirst(rumbleQueue.count - 59) }
					rumbleQueue.append(strength)
				}
			case .drop:
				break
			}
		}

		// MARK: Controller and stream life

		/// The source picked a controller (or none).
		@MainActor func attach(_ controller: GCController?) {
			guard controller !== self.controller else { return }
			let wasDualSense = isDualSense
			hid?.close()
			hid = nil
			loggedHIDFailure = false
			self.controller = controller
			lock.withLock { hasRumbleTarget = controller != nil }
			if wasDualSense { disconnectHaptics() }
			if let controller, controller.extendedGamepad is GCDualSenseGamepad {
				switch DualSenseHIDDevice.open(for: controller) {
				case .success(let device):
					hid = device
					Input.log.info(String(format: "DualSense HID: %@, product 0x%04x, firmware 0x%04x",
						device.isBluetooth ? "Bluetooth" : "USB", device.candidate.productID, device.firmware))
				case .failure(let failure):
					logHIDFailure("\(failure)")
				}
			}
			gameController.attach(route == .gameController ? controller : nil)
			guard isActive else { return }
			if let effects = lastEffects { triggerEffects(effects) }
			if isDualSense { waitHapticsLater() }
		}

		/// The stream started: copy the settings, start the rumble-haptics timer and look for
		/// the haptics device.
		@MainActor func streamStarted(settings: SettingsStore) {
			self.settings = settings
			lock.withLock {
				active = true
				rumbleIntensity = settings.rumbleHapticsIntensity
				hapticOverride = settings.hapticOverride
				rumbleQueue.removeAll()
			}
			gameController.streamStarted(settings: settings)
			rumbleTimer?.invalidate()
			let timer = Timer(timeInterval: Double(Feedback.rumblePacketsPerRumble * 10) / 1000, repeats: true) { [weak self] _ in
				MainActor.assumeIsolated { self?.rumbleTick() }
			}
			RunLoop.main.add(timer, forMode: .common)
			rumbleTimer = timer
			if watcher == nil {
				watcher = AudioOutputWatcher { [weak self] names in self?.audioOutputAdded(names: names) }
			}
			if isDualSense { waitHapticsLater() }
		}

		/// The stream ended: close the haptics device, stop rumble and clear the triggers.
		@MainActor func streamStopped() {
			rumbleTimer?.invalidate()
			rumbleTimer = nil
			watcher?.stop()
			watcher = nil
			disconnectHaptics()
			lock.withLock {
				active = false
				rumbleQueue.removeAll()
			}
			lastEffects = nil
			if route == .hid {
				sendRumble(left: 0, right: 0)
				sendTriggers(Self.triggersOff)
			}
			gameController.streamStopped()
			rumbleHapticsOn = false
		}

		static let triggersOff = TriggerEffects(typeLeft: 0x05, typeRight: 0x05,
			left: [UInt8](repeating: 0, count: 10), right: [UInt8](repeating: 0, count: 10))

		@MainActor var isActive: Bool { lock.withLock { active } }

		/// An audio output device appeared: try the haptics device again.
		@MainActor func audioOutputAdded(names: [String]) {
			guard isActive, !hapticAudio.isOpen, isDualSense,
				names.contains(where: { $0.contains(Feedback.dualSenseAudioNeedle) }) else { return }
			waitHaptics()
		}

		// MARK: HID output

		@MainActor private func sendRumble(left: UInt8, right: UInt8) {
			guard let hid else { return }
			send(Input.DualSenseEffect.rumble(left: left, right: right, edge: hid.isEdge, firmware: hid.firmware,
				intensity: dualSenseIntensity))
		}

		@MainActor private func sendTriggers(_ effects: TriggerEffects) {
			send(Input.DualSenseEffect.triggers(typeLeft: effects.typeLeft, left: effects.left,
				typeRight: effects.typeRight, right: effects.right, intensity: dualSenseIntensity))
		}

		/// Sends one effect. On failure: log once, close HID, and go on with GameController.
		@MainActor private func send(_ effect: [UInt8]) {
			guard let hid else { return }
			let result = hid.send(effect)
			guard result != kIOReturnSuccess else { return }
			logHIDFailure(String(format: "IOHIDDeviceSetReport failed, IOReturn 0x%08x", UInt32(bitPattern: result)))
			hid.close()
			self.hid = nil
			gameController.attach(controller)
			if let effects = lastEffects { gameController.triggerEffects(effects) }
		}

		@MainActor private func logHIDFailure(_ reason: String) {
			guard !loggedHIDFailure else { return }
			loggedHIDFailure = true
			Input.log.warning("DualSense HID: \(reason); rumble and triggers go through GameController")
		}

		// MARK: Haptics device

		@MainActor private func waitHapticsLater() {
			guard !hapticAudio.isOpen else { return }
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

		/// `StreamSession::RetryHaptics`, with the delays of the SDL sink.
		@MainActor private func retryHaptics(generation: UInt64) {
			guard generation == retryGeneration, isActive else { return }
			if connectHaptics() { return }
			guard MacFeedbackRules.mayRetryHaptics(isDualSense: isDualSense, isBluetooth: hid?.isBluetooth ?? false,
				attempt: retryAttempt) else { return }
			let delay = Feedback.retryDelaysMs[retryAttempt]
			retryAttempt += 1
			DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
				MainActor.assumeIsolated { self?.retryHaptics(generation: generation) }
			}
		}

		@MainActor private func connectHaptics() -> Bool {
			if hapticAudio.isOpen { return true }
			guard hapticAudio.open(needle: Feedback.dualSenseAudioNeedle) else {
				Input.log.warning("A DualSense is connected, but its audio device for haptics was not found")
				return false
			}
			if route == .hid { sendTriggers(Self.triggersOff) }
			return true
		}

		@MainActor private func disconnectHaptics() {
			retryGeneration &+= 1
			hapticAudio.close()
		}

		/// The rumble-haptics timer: average the queued strengths and send them as rumble.
		@MainActor private func rumbleTick() {
			var strength: UInt32 = 0
			lock.withLock {
				for _ in 0..<Feedback.rumblePacketsPerRumble where !rumbleQueue.isEmpty {
					strength += UInt32(rumbleQueue.removeFirst())
				}
			}
			strength /= UInt32(Feedback.rumblePacketsPerRumble)
			let value = UInt16(clamping: strength)
			if value > 0 || rumbleHapticsOn {
				// `Controller::SetHapticRumble`: the high byte of the 16-bit strength
				rumble(left: UInt8(value >> 8), right: UInt8(value >> 8))
			}
			rumbleHapticsOn = value > 0
		}
	}
}
