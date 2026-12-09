// The stream session of task TSK-203 (contract CON-205): the Swift port of gui/src/streamsession.cpp.
//
// One `Session.StreamSession` lives for the whole app. Each `start` makes one `Session.Run`,
// which owns one `ChiakiSession` and everything that lib/ threads touch. `stop` and a quit
// tear the run down synchronously, in the order of the Qt destructor.
//
// Callbacks follow contract CON-206: the user pointer is the run (unretained), the C callback
// copies the data into a Sendable value and sends it to the main actor in order with
// `CallbackBox.toMain`. Each main-queued closure carries the run, and is ignored if that run
// has already ended.

#if os(macOS)
import AppKit
#endif
import Foundation
import Observation
import CChiaki

/// Makes the stream session. `AppModel` calls it once.
@MainActor
public func makeStreamSession(settings: SettingsStore, input: any ControllerStateSource) -> any StreamSessionControlling {
	let session = Session.StreamSession(settings: settings, input: input)
	Session.current = session
	return session
}

extension Session {
	/// The session that `makeStreamSession` made. `StreamRootView` takes no arguments and
	/// `AppNavigating` does not expose the session, so the stream view finds it here.
	@MainActor static weak var current: StreamSession?

	/// Errors of `StreamSession.start`.
	enum StartError: Error, CustomStringConvertible {
		case alreadyRunning
		case invalidRegistKey
		case invalidMorning
		case sessionInit(ChiakiErrorCode)
		case sessionStart(ChiakiErrorCode)
		case decoderInit(ChiakiErrorCode)

		var description: String {
			switch self {
			case .alreadyRunning: "Another session is already active"
			case .invalidRegistKey: "RegistKey invalid"
			case .invalidMorning: "Morning invalid"
			case .sessionInit(let e): "Chiaki Session Init failed: \(String(cString: chiaki_error_string(e)))"
			case .sessionStart(let e): "Chiaki Session Start failed: \(String(cString: chiaki_error_string(e)))"
			case .decoderInit(let e): "Failed to initialize the VideoToolbox decoder: \(String(cString: chiaki_error_string(e)))"
			}
		}
	}

	/// A lib/ event, copied out of the C union in the callback (contract CON-206).
	enum Event: Sendable {
		case connected
		case quit(StreamQuitReason)
		case loginPinRequest(incorrect: Bool)
		case rumble(left: UInt8, right: UInt8)
		case triggerEffects(TriggerEffects)
		case motionReset
		case ledColor(UInt8, UInt8, UInt8)
		case playerIndex(UInt8)
		/// `ChiakiDualSenseEffectIntensity` raw value.
		case hapticIntensity(UInt32)
		/// `ChiakiDualSenseEffectIntensity` raw value.
		case triggerIntensity(UInt32)
		case videoFecFailure(idrRequestSent: Bool)
		case other
	}

	// MARK: - The session object

	@Observable
	@MainActor
	final class StreamSession: StreamSessionControlling {
		private(set) var state: StreamState = .idle
		private(set) var stats = StreamStats()
		/// True while the console asks for the login PIN (the view shows the prompt).
		private(set) var loginPinRequested = false
		/// True if the PIN entered before was wrong.
		private(set) var loginPinIncorrect = false
		/// `CantDisplayCb`: the screen has content that Remote Play can't show.
		private(set) var cantDisplay = false
		/// The host of the running stream, for the banners (empty when idle).
		private(set) var host = ""
		/// True while the stream menu shows.
		var menuOpen = false
		/// Normal, zoom or stretch (the stream menu changes it).
		var displayMode: DisplayMode = .normal
		/// The info of the last `start`, for sleep and wake.
		private(set) var lastInfo: StreamConnectInfo?

		@ObservationIgnored let settings: SettingsStore
		/// The stream view's renderer. The view fills it; the frame callback reads it.
		@ObservationIgnored let renderer = RendererSlot()
		@ObservationIgnored let input: any ControllerStateSource
		@ObservationIgnored private(set) var run: Run?
		/// The stream through the Mac relay (iPad, Tetsu 1.1.0), instead of `run`.
		@ObservationIgnored private(set) var relay: Relay.ClientRun?
		@ObservationIgnored private var nextRunID = 1
		@ObservationIgnored private var connected = false
		/// When the first `chiaki_session_start` of this run happened (`connect_timer`).
		@ObservationIgnored private var connectStart: Date?
		@ObservationIgnored private var statsTimer: Timer?
		@ObservationIgnored private var packetLoss = PacketLossAverager()
		/// `pending_frames_lost`: the last total of the video receiver.
		@ObservationIgnored private var pendingFramesLost: Int32 = 0
		@ObservationIgnored private var lastMenuToggle = Date.distantPast
		/// Set when the Mac went to sleep during a stream (`resume_session`).
		@ObservationIgnored var resumeAfterWake = false
		#if os(macOS)
		@ObservationIgnored private var sleepWake: SleepWakeObserver?
		#endif

		var muted: Bool {
			get { mutedState }
			set { setMuted(newValue) }
		}
		private var mutedState = true

		init(settings: SettingsStore, input: any ControllerStateSource) {
			self.settings = settings
			self.input = input
			input.onStateChanged = { [weak self] state in
				self?.setControllerState(state)
			}
			#if os(macOS)
			sleepWake = SleepWakeObserver(
				willSleep: { [weak self] in self?.macWillSleep() },
				didWake: { [weak self] in self?.macDidWake() })
			#endif
		}

		var isRunning: Bool { run != nil || relay != nil }

		// MARK: start / stop

		func start(_ info: StreamConnectInfo) throws {
			guard run == nil, relay == nil else { throw StartError.alreadyRunning }
			if info.viaRelay {
				startRelay(info)
				return
			}
			let config = Config(settings: settings, info: info)
			let run = try Run(id: nextRunID, info: info, config: config, feedback: input.feedback, renderer: renderer)
			nextRunID += 1
			run.owner = self
			self.run = run
			lastInfo = info
			host = info.host
			displayMode = info.zoom ? .zoom : (info.stretch ? .stretch : .normal)
			connected = false
			loginPinRequested = false
			loginPinIncorrect = false
			cantDisplay = false
			mutedState = true
			allowUnmute = false
			stats = StreamStats()
			packetLoss = PacketLossAverager()
			pendingFramesLost = 0
			menuOpen = false
			state = .connecting
			connectStart = Date()
			do {
				try run.start()
			} catch {
				teardown()
				state = .idle
				throw error
			}
			startStatsTimer()
			// AppModel also calls this after start; the wake path needs it here.
			input.setStreaming(true, isPS5: info.isPS5)
		}

		func stop(sleep: Bool) {
			if let relay {
				relay.stop(sleep: sleep)
				teardownRelay()
				state = .quit(StreamQuitReason(code: CHIAKI_QUIT_REASON_STOPPED))
				return
			}
			guard let run else { return }
			if sleep {
				chiaki_session_goto_bed(run.session)
			}
			teardown()
			state = .quit(StreamQuitReason(code: CHIAKI_QUIT_REASON_STOPPED))
		}

		func goHome() {
			if let relay {
				relay.goHome()
				return
			}
			guard let run else { return }
			chiaki_session_go_home(run.session)
		}

		func enterLoginPin(_ pin: String) {
			loginPinRequested = false
			guard let run else { return }
			let bytes = Array(pin.utf8)
			_ = bytes.withUnsafeBufferPointer { buf in
				chiaki_session_set_login_pin(run.session, buf.baseAddress, buf.count)
			}
		}

		/// True after the audio format is known: the mic may unmute (`allow_unmute`).
		@ObservationIgnored private(set) var allowUnmute = false

		/// `InitAudio` (streamsession.cpp:1036), on the main actor.
		func initAudio(run: Run, channels: UInt32, rate: UInt32) {
			run.audio.open(channels: channels, rate: rate, deviceName: run.config.audioOutDevice)
			allowUnmute = true
			if run.config.startMicUnmuted, mutedState {
				setMuted(false)
			}
		}

		/// `SetAudioVolume`: 0 to 128 (SDL_MIX_MAXVOLUME).
		func setAudioVolume(_ volume: Int) {
			run?.audio.setVolume(volume)
			relay?.audio.setVolume(volume)
		}

		/// Opens or closes the stream menu (`menuController.toggle`, with its 200 ms debounce).
		func toggleMenu() {
			let now = Date()
			guard now.timeIntervalSince(lastMenuToggle) >= 0.2 else { return }
			lastMenuToggle = now
			menuOpen.toggle()
		}

		/// The packet-loss timer of the Qt constructor (streamsession.cpp:373-397), plus the
		/// measured bitrate and the renderer stats. Every 200 ms on the main actor.
		private func startStatsTimer() {
			statsTimer?.invalidate()
			let timer = Timer(timeInterval: PacketLossAverager.interval, repeats: true) { [weak self] _ in
				MainActor.assumeIsolated { self?.updateStats() }
			}
			RunLoop.main.add(timer, forMode: .common)
			statsTimer = timer
		}

		private func updateStats() {
			if let relay {
				var s = stats
				s.bitrateMbps = Double(relay.takeVideoBytes()) * 8 / PacketLossAverager.interval / 1_000_000
				let r = renderer.stats()
				s.framesDropped = Int(r.frames_dropped)
				s.renderFps = r.render_fps
				s.presentLatencyMs = r.present_latency_ms
				s.decodeToPresentMs = r.decode_to_present_ms
				if s != stats { stats = s }
				return
			}
			guard let run, run.threadRunning else { return }
			var s = stats
			let conn = run.session.pointee.stream_connection
			s.packetLoss = packetLoss.add(conn.congestion_control.packet_loss)
			s.bitrateMbps = conn.measured_bitrate
			if let receiver = conn.video_receiver {
				let total = chiaki_video_receiver_get_frames_lost_total(receiver)
				if total > pendingFramesLost {
					s.framesLost += Int(total - pendingFramesLost)
				}
				pendingFramesLost = total
			}
			let r = renderer.stats()
			s.framesDropped = Int(r.frames_dropped)
			s.renderFps = r.render_fps
			s.presentLatencyMs = r.present_latency_ms
			s.decodeToPresentMs = r.decode_to_present_ms
			if s != stats { stats = s }
		}

		/// `CantDisplayMessage` (streamsession.cpp:2086).
		func setCantDisplay(_ value: Bool) {
			cantDisplay = value
		}

		/// `RequestIDR` (streamsession.cpp:2102): asks the console for a key frame.
		@discardableResult
		func requestIDR() -> Bool {
			if let relay {
				relay.requestIDR()
				return true
			}
			guard let run, run.threadRunning else { return false }
			return run.requestIDR()
		}

		func setControllerState(_ state: ChiakiControllerState) {
			if let relay {
				relay.sendController(state)
				return
			}
			guard let run, run.threadRunning else { return }
			var state = state
			chiaki_session_set_controller_state(run.session, &state)
		}

		// MARK: The Mac relay (Tetsu 1.1.0)

		/// Streams through the Mac at `info.host`: the Mac holds the PS5 session and its pairing.
		private func startRelay(_ info: StreamConnectInfo) {
			let config = Config(settings: settings, info: info)
			let relay = Relay.ClientRun(host: info.host, config: config, renderer: renderer)
			self.relay = relay
			relay.onEvent = { [weak self, weak relay] event in
				guard let self, let relay, self.relay === relay else { return }
				self.handleRelay(event, relay: relay)
			}
			lastInfo = info
			host = info.host
			displayMode = info.zoom ? .zoom : (info.stretch ? .stretch : .normal)
			connected = false
			loginPinRequested = false
			loginPinIncorrect = false
			cantDisplay = false
			mutedState = true
			allowUnmute = false
			stats = StreamStats()
			menuOpen = false
			state = .connecting
			connectStart = Date()
			AppLog.app.notice("Relay: connecting to the Mac at \(info.host, privacy: .private) port \(Relay.port)")
			relay.start()
			startStatsTimer()
			input.setStreaming(true, isPS5: true)
		}

		private func handleRelay(_ event: Relay.ClientEvent, relay: Relay.ClientRun) {
			switch event {
			case .connected:
				connectStart = nil
				connected = true
				state = .streaming
			case .quit(let reason):
				teardownRelay()
				state = .quit(reason)
				if reason.isError {
					Session.QuitAlert.show(reason)
				}
			case .rumble(let left, let right):
				input.feedback.rumble(left: left, right: right)
			case .audioFormat(let channels, let rate):
				relay.audio.open(channels: channels, rate: rate, deviceName: settings.audioOutDevice)
			}
		}

		private func teardownRelay() {
			guard let relay else { return }
			self.relay = nil
			statsTimer?.invalidate()
			statsTimer = nil
			menuOpen = false
			connected = false
			connectStart = nil
			relay.teardown()
			input.feedback.rumble(left: 0, right: 0)
			input.setStreaming(false, isPS5: false)
		}

		/// Ends the run in the order of the Qt destructor (streamsession.cpp:403-497). Safe to
		/// call when no run exists.
		private func teardown() {
			guard let run else { return }
			self.run = nil
			statsTimer?.invalidate()
			statsTimer = nil
			menuOpen = false
			connected = false
			connectStart = nil
			loginPinRequested = false
			cantDisplay = false
			run.teardown()
			// The Qt destructor clears the trigger effects and the rumble (streamsession.cpp:442-452)
			let clear = [UInt8](repeating: 0, count: 10)
			input.feedback.triggerEffects(TriggerEffects(typeLeft: 0x05, typeRight: 0x05, left: clear, right: clear))
			input.feedback.rumble(left: 0, right: 0)
			input.setStreaming(false, isPS5: false)
		}

		/// `ToggleMute` (streamsession.cpp:524), with the permission request of
		/// macMicPermission.m (`AVCaptureDevice.requestAccess(for: .audio)`).
		private func setMuted(_ newValue: Bool) {
			guard newValue != mutedState, let run, allowUnmute, let mic = run.mic else { return }
			if !run.micConnected {
				switch MicPermission.current {
				case .authorized:
					break
				case .notDetermined:
					MicPermission.request { [weak self] granted in
						guard let self, self.run === run else { return }
						if granted {
							self.setMuted(newValue)
						} else {
							AppLog.app.error("You have denied mic access. Please manually enable mic access in your System Preferences.")
						}
					}
					return
				case .denied:
					AppLog.app.error("You have denied mic access. Please manually enable mic access in your System Preferences.")
					return
				case .restricted:
					AppLog.app.error("Access to the microphone is restricted. Please change your parental controls to allow enabling mic access if desired.")
					return
				}
				guard mic.open() else {
					AppLog.app.error("Microphone initialization failed, leaving microphone muted")
					return
				}
				chiaki_session_connect_microphone(run.session)
				run.micConnected = true
			}
			// As Qt: pass the state before the toggle
			chiaki_session_toggle_microphone(run.session, mutedState)
			mutedState = newValue
			mic.setMuted(newValue)
		}

		// MARK: events (main actor, in order)

		/// Runs `body` on the main actor if `run` is still the current run.
		nonisolated static func post(_ run: Run, _ body: @escaping @MainActor @Sendable (StreamSession) -> Void) {
			CallbackBox.toMain {
				guard let owner = run.owner, owner.run === run else { return }
				body(owner)
			}
		}

		func handle(_ event: Event, from run: Run) {
			switch event {
			case .connected:
				connectStart = nil
				connected = true
				state = .streaming
			case .quit(let reason):
				let elapsed = connectStart.map { Date().timeIntervalSince($0) } ?? .infinity
				if Session.RetryPolicy.shouldRetry(connected: connected, reason: reason.code, elapsed: elapsed) {
					AppLog.app.notice("Session quit early (\(reason.description, privacy: .public)), retrying")
					run.joinThread()
					DispatchQueue.main.asyncAfter(deadline: .now() + Session.RetryPolicy.retryDelay) { [weak self] in
						MainActor.assumeIsolated {
							guard let self, self.run === run else { return }
							do {
								try run.start()
							} catch {
								self.teardown()
								self.state = .quit(StreamQuitReason(code: CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN,
									message: String(describing: error)))
							}
						}
					}
					return
				}
				teardown()
				state = .quit(reason)
				if reason.isError {
					Session.QuitAlert.show(reason)
				}
			case .loginPinRequest(let incorrect):
				if let info = lastInfo, !info.initialLoginPin.isEmpty, !incorrect {
					enterLoginPin(info.initialLoginPin)
				} else {
					loginPinIncorrect = incorrect
					loginPinRequested = true
				}
			case .rumble(let left, let right):
				guard let m = run.rumbleMultiplier else { return }
				input.feedback.rumble(left: UInt8(Double(left) * m), right: UInt8(Double(right) * m))
			case .triggerEffects(let effects):
				guard run.triggerEffectsEnabled else { return }
				input.feedback.triggerEffects(effects)
			case .hapticIntensity(let raw):
				run.setHapticIntensity(raw)
			case .triggerIntensity(let raw):
				run.setTriggerIntensity(raw)
			case .motionReset, .ledColor, .playerIndex:
				// ControllerFeedbackSink has no method for these (contract CON-205). Dropped.
				break
			case .videoFecFailure, .other:
				break
			}
		}
	}

	// MARK: - Packet-loss average (streamsession.cpp:373-397)

	/// The average of the recent packet-loss samples, as the Qt timer computes it: before
	/// each new sample, the oldest goes if more than 10 are kept. So the window holds up to
	/// 11 samples, exactly as in Qt.
	struct PacketLossAverager {
		static let interval: TimeInterval = 0.2
		static let maxKeptBeforeAppend = 10

		private(set) var history: [Double] = []
		private(set) var average: Double = 0

		/// Adds a sample and returns the new average.
		mutating func add(_ sample: Double) -> Double {
			if history.count > Self.maxKeptBeforeAppend {
				history.removeFirst()
			}
			history.append(sample)
			var sum = 0.0
			for v in history {
				sum += v / Double(history.count)
			}
			average = sum
			return sum
		}
	}

	// MARK: - Quick retry (streamsession.cpp:1941-1945)

	enum RetryPolicy {
		/// SESSION_RETRY_SECONDS.
		static let retrySeconds: TimeInterval = 20
		/// The pause before the next try. Qt passed SESSION_RETRY_SECONDS / 3 (6) to a
		/// millisecond timer, so it retried every 6 ms while the PS5 answered "Remote is
		/// already in use" (357 tries in the owner's test). 1 s gives the PS5 time to free it.
		static let retryDelay: TimeInterval = 1

		/// Start again after an error quit that came before the first connect, within 20 s of
		/// the first start. Not when the PS5 shows its user screen (TSK-901): a retry cannot
		/// help until the user selects a user on the PS5.
		static func shouldRetry(connected: Bool, reason: ChiakiQuitReason, elapsed: TimeInterval) -> Bool {
			!connected && chiaki_quit_reason_is_error(reason) && elapsed < retrySeconds
				&& reason != CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY
		}
	}
}

// MARK: - C callbacks

/// `EventCb`: copies the event and sends it to the main actor in order.
private let sessionEventCallback: ChiakiEventCallback = { event, user in
	guard let event, let run = CallbackBox.object(user, as: Session.Run.self) else { return }
	let copied: Session.Event
	switch event.pointee.type {
	case CHIAKI_EVENT_CONNECTED:
		copied = .connected
	case CHIAKI_EVENT_QUIT:
		let quit = event.pointee.quit
		copied = .quit(StreamQuitReason(code: quit.reason, message: quit.reason_str.map { String(cString: $0) }))
	case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
		copied = .loginPinRequest(incorrect: event.pointee.login_pin_request.pin_incorrect)
	case CHIAKI_EVENT_RUMBLE:
		copied = .rumble(left: event.pointee.rumble.left, right: event.pointee.rumble.right)
	case CHIAKI_EVENT_TRIGGER_EFFECTS:
		copied = .triggerEffects(TriggerEffects(event.pointee.trigger_effects))
	case CHIAKI_EVENT_MOTION_RESET:
		copied = .motionReset
	case CHIAKI_EVENT_LED_COLOR:
		let led = event.pointee.led_state
		copied = .ledColor(led.0, led.1, led.2)
	case CHIAKI_EVENT_PLAYER_INDEX:
		copied = .playerIndex(event.pointee.player_index)
	case CHIAKI_EVENT_HAPTIC_INTENSITY:
		copied = .hapticIntensity(event.pointee.intensity.rawValue)
	case CHIAKI_EVENT_TRIGGER_INTENSITY:
		copied = .triggerIntensity(event.pointee.intensity.rawValue)
	case CHIAKI_EVENT_VIDEO_FEC_FAILURE:
		let fec = event.pointee.video_fec_failure
		// RequestIDR runs on this thread, as in Qt (streamsession.cpp:1985).
		run.handleFecFailure(idrRequestSent: fec.idr_request_sent)
		copied = .videoFecFailure(idrRequestSent: fec.idr_request_sent)
	default:
		copied = .other
	}
	Session.StreamSession.post(run) { owner in
		owner.handle(copied, from: run)
	}
}

/// `HapticsFrameCb`: interleaved stereo S16 samples straight to the feedback sink, on the
/// lib/ thread (contract CON-206 exception).
private let sessionHapticsCallback: ChiakiAudioSinkFrame = { buf, size, user in
	guard let buf, size > 0, let run = CallbackBox.object(user, as: Session.Run.self) else { return }
	guard size % (2 * MemoryLayout<Int16>.size) == 0 else { return }
	guard run.hapticsEnabled else { return }
	UnsafeRawPointer(buf).withMemoryRebound(to: Int16.self, capacity: size / 2) { samples in
		run.feedback.haptics(UnsafeBufferPointer(start: samples, count: size / 2))
	}
}

/// `AudioSettingsCb`: the stream's audio format is known. The device opens on the main
/// actor; the lib/ thread never waits for it (no deadlock with `stop`).
private let sessionAudioSettingsCallback: ChiakiOpusDecoderSettingsCallback = { channels, rate, user in
	guard let run = CallbackBox.object(user, as: Session.Run.self) else { return }
	Session.StreamSession.post(run) { owner in
		owner.initAudio(run: run, channels: channels, rate: rate)
	}
}

/// `AudioFrameCb`: decoded PCM straight to the audio output, on the lib/ thread
/// (contract CON-206 exception).
private let sessionAudioFrameCallback: ChiakiOpusDecoderFrameCallback = { buf, frames, user in
	guard let buf, let run = CallbackBox.object(user, as: Session.Run.self) else { return }
	run.audio.push(buf, frames: frames) { echo in
		run.echoReference(echo)
	}
}

extension Session {
	// MARK: - One run of a session

	/// Owns one `ChiakiSession` and everything lib/ threads touch (contract CON-206: final,
	/// `@unchecked Sendable`, the mutable state behind `lock`).
	final class Run: @unchecked Sendable {
		let id: Int
		let session: UnsafeMutablePointer<ChiakiSession>
		let log: ChiakiLogBridge
		let config: Config
		let feedback: ControllerFeedbackSink
		/// Read and written on the main actor only.
		weak var owner: StreamSession?

		/// The decoder. Set in `init` before the session starts, cleared after the join.
		private(set) var video: VideoDecoder?
		/// The microphone and the opus encoder. Set in `init` after the session init.
		private(set) var mic: Microphone?
		/// True after `chiaki_session_connect_microphone` (main actor only).
		var micConnected = false
		/// The sound out (`Backends.makeAudioOutput`). Opened on the main actor when the
		/// stream's format is known.
		let audio: any AudioOutputBackend
		/// The opus decoder of lib/ (audio from the console).
		let opusDecoder: UnsafeMutablePointer<ChiakiOpusDecoder>

		private let lock = NSLock()
		private let hostCString: UnsafeMutablePointer<CChar>
		/// True between a successful `chiaki_session_init` and `teardown`.
		private var sessionInitialized = false
		/// True until `teardown` freed the memory.
		private var allocated = true
		private var _threadRunning = false
		/// `ps5_rumble_intensity` < 0 means off; else the multiplier of `rumble_multiplier`.
		private var _rumbleMultiplier: Double? = 1.0
		private var _triggerEffectsEnabled = true

		init(id: Int, info: StreamConnectInfo, config: Config, feedback: ControllerFeedbackSink, renderer: RendererSlot) throws {
			self.id = id
			self.config = config
			self.feedback = feedback
			log = ChiakiLogBridge(levelMask: ChiakiLogBridge.levelMask(verbose: config.logVerbose))
			session = .allocate(capacity: 1)
			hostCString = strdup(info.host)
			audio = Backends.makeAudioOutput(bufferSize: config.audioBufferSize, volume: config.audioVolume)
			opusDecoder = .allocate(capacity: 1)
			chiaki_opus_decoder_init(opusDecoder, log.pointer)
			// From here on, a throw runs deinit, which frees what exists.

			var ci = ChiakiConnectInfo()
			guard info.registKey.count == MemoryLayout.size(ofValue: ci.regist_key) else {
				throw StartError.invalidRegistKey
			}
			guard info.morning.count == MemoryLayout.size(ofValue: ci.morning) else {
				throw StartError.invalidMorning
			}
			ci.ps5 = info.isPS5
			ci.host = UnsafePointer(hostCString)
			ci.video_profile = config.videoProfile
			ci.video_profile_auto_downgrade = true
			ci.enable_keyboard = false
			ci.enable_idr_on_fec_failure = config.enableIDROnFECFailure
			ci.enable_dualsense = config.enableDualSense
			ci.packet_loss_max = config.packetLossMax
			ci.audio_video_disabled = ChiakiDisableAudioVideo(rawValue: UInt32(truncatingIfNeeded: config.audioVideoDisabled))
			_ = withUnsafeMutableBytes(of: &ci.regist_key) { dst in
				info.registKey.copyBytes(to: dst.bindMemory(to: UInt8.self))
			}
			_ = withUnsafeMutableBytes(of: &ci.morning) { dst in
				info.morning.copyBytes(to: dst.bindMemory(to: UInt8.self))
			}

			let user = CallbackBox.userPointer(self)
			// The decoder comes first, as in the Qt constructor (streamsession.cpp:198).
			let video = try VideoDecoder(config: config, log: log, slot: renderer, user: user)
			self.video = video
			// One line per stream with the pipeline. os.Logger lines do not reach the
			// terminal, so the line also goes to stderr.
			let pipelineLine = Session.videoPipelineLogLine
			AppLog.app.notice("\(pipelineLine, privacy: .public)")
			FileHandle.standardError.write(Data("[Tetsu] [I] \(pipelineLine)\n".utf8))

			let err = chiaki_session_init(session, &ci, log.pointer)
			guard err == CHIAKI_ERR_SUCCESS else {
				throw StartError.sessionInit(err)
			}
			sessionInitialized = true
			mic = Microphone(config: config, session: session, log: log)

			var displaySink = ChiakiCtrlDisplaySink()
			displaySink.user = user
			displaySink.cantdisplay_cb = Session.cantDisplayCallback
			chiaki_session_ctrl_set_display_sink(session, &displaySink)
			if config.enableDualSense {
				var sink = ChiakiAudioSink()
				sink.user = user
				sink.frame_cb = sessionHapticsCallback
				chiaki_session_set_haptics_sink(session, &sink)
			}
			// The VideoToolbox decoder (docs/native-video/README.md, CON-402)
			chiaki_session_set_video_sample_cb(session, video.sampleCallback, video.sampleUser)
			chiaki_opus_decoder_set_cb(opusDecoder, sessionAudioSettingsCallback, sessionAudioFrameCallback, user)
			var audioSink = ChiakiAudioSink()
			chiaki_opus_decoder_get_sink(opusDecoder, &audioSink)
			chiaki_session_set_audio_sink(session, &audioSink)
			chiaki_session_set_event_cb(session, sessionEventCallback, user)
		}

		deinit {
			// teardown() was not called (or init threw): still free lib/ resources
			teardown()
		}

		var threadRunning: Bool { lock.withLock { _threadRunning } }
		var rumbleMultiplier: Double? { lock.withLock { _rumbleMultiplier } }
		var triggerEffectsEnabled: Bool { lock.withLock { _triggerEffectsEnabled } }
		/// Qt drops haptics while the rumble intensity is off.
		var hapticsEnabled: Bool { lock.withLock { _rumbleMultiplier != nil } }

		/// `chiaki_session_start`.
		func start() throws {
			let err = chiaki_session_start(session)
			guard err == CHIAKI_ERR_SUCCESS else { throw StartError.sessionStart(err) }
			lock.withLock { _threadRunning = true }
		}

		/// `chiaki_session_join` if the session thread runs.
		func joinThread() {
			let running = lock.withLock {
				let r = _threadRunning
				_threadRunning = false
				return r
			}
			if running {
				chiaki_session_join(session)
			}
		}

		/// Stops the session and frees everything, in the order of the Qt destructor
		/// (streamsession.cpp:403-497). Safe to call more than once.
		func teardown() {
			guard allocated else { return }
			allocated = false
			mic?.close()
			audio.close()
			if sessionInitialized {
				sessionInitialized = false
				chiaki_session_stop(session)
				joinThread()
				chiaki_session_fini(session)
			}
			mic?.fini()
			mic = nil
			chiaki_opus_decoder_fini(opusDecoder)
			opusDecoder.deallocate()
			video?.fini()
			video = nil
			session.deallocate()
			free(hostCString)
		}

		/// The volume-adjusted output audio, for the microphone's echo cancellation.
		func echoReference(_ bytes: UnsafeRawBufferPointer) {
			mic?.pushEchoReference(bytes)
		}

		/// CHIAKI_EVENT_HAPTIC_INTENSITY (streamsession.cpp:2017).
		func setHapticIntensity(_ raw: UInt32) {
			let m: Double? = switch raw {
			case 0: nil   // Off
			case 1: 1.0   // Strong
			case 3: 0.33  // Weak
			case 2: 0.5   // Medium
			default: 1.0
			}
			lock.withLock { _rumbleMultiplier = m }
		}

		/// CHIAKI_EVENT_TRIGGER_INTENSITY (streamsession.cpp:2045).
		func setTriggerIntensity(_ raw: UInt32) {
			lock.withLock { _triggerEffectsEnabled = raw != 0 }
		}

		/// CHIAKI_EVENT_VIDEO_FEC_FAILURE, on the lib/ thread.
		func handleFecFailure(idrRequestSent: Bool) {
			if idrRequestSent {
				AppLog.app.warning("Video FEC failure, waiting for requested IDR")
			} else {
				AppLog.app.warning("Video FEC failure, retrying IDR request after send failure")
				requestIDR()
			}
		}

		/// `RequestIDR` (streamsession.cpp:2102).
		@discardableResult
		func requestIDR() -> Bool {
			let err = chiaki_session_request_idr(session)
			if err == CHIAKI_ERR_SUCCESS {
				if let receiver = session.pointee.stream_connection.video_receiver {
					chiaki_video_receiver_set_waiting_for_idr(receiver, true)
				}
				return true
			}
			AppLog.app.warning("StreamSession failed to request IDR frame: \(String(cString: chiaki_error_string(err)), privacy: .public)")
			return false
		}
	}
}
