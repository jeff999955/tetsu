// The Mac side of the relay (Tetsu 1.1.0, RelayProtocol.swift): a headless PS5 session. Video
// samples and Opus packets go to the iPad as they come from lib/, with no decode on the Mac. The
// iPad's controller state goes to the PS5.

#if os(macOS)
import Foundation
import Network
import Observation
import CChiaki

extension Relay {
	/// The relay listener of the Mac app. One iPad at a time; a new iPad connection replaces the
	/// old one (the iPad reconnects after a network change).
	@Observable
	@MainActor
	public final class Server {
		public static let shared = Server()

		/// A line for Settings > General.
		public private(set) var status = "Off"

		@ObservationIgnored private var settings: SettingsStore?
		@ObservationIgnored private var listener: NWListener?
		@ObservationIgnored private var link: Link?
		@ObservationIgnored private var run: HostRun?
		@ObservationIgnored private var wakeTask: Task<Void, Never>?
		@ObservationIgnored private var activity: NSObjectProtocol?

		private init() {}

		/// `AppModel` calls this once at launch.
		public func configure(settings: SettingsStore) {
			self.settings = settings
			setEnabled(settings.relayServerEnabled)
		}

		public func setEnabled(_ enabled: Bool) {
			if enabled {
				startListening()
			} else {
				dropClient(reason: "Relay turned off")
				listener?.cancel()
				listener = nil
				status = "Off"
			}
		}

		/// The app quits.
		public func shutdown() {
			setEnabled(false)
		}

		private func startListening() {
			guard listener == nil else { return }
			do {
				let l = try NWListener(using: Relay.tcpParameters(), on: NWEndpoint.Port(rawValue: Relay.port)!)
				l.newConnectionHandler = { connection in
					CallbackBox.toMain {
						Server.shared.accept(connection)
					}
				}
				l.stateUpdateHandler = { state in
					CallbackBox.toMain {
						Server.shared.listenerState(state)
					}
				}
				l.start(queue: DispatchQueue(label: "tetsu.relay.listener"))
				listener = l
				status = "Starting on port \(Relay.port)"
			} catch {
				status = "Cannot listen on port \(Relay.port): \(error)"
				log("Cannot listen on port \(Relay.port): \(error)")
			}
		}

		private func listenerState(_ state: NWListener.State) {
			switch state {
			case .ready:
				if link == nil { status = "Waiting for the iPad on port \(Relay.port)" }
				log("Listening on port \(Relay.port)")
			case .failed(let error):
				status = "Listener failed: \(error)"
				log("Listener failed: \(error)")
				listener?.cancel()
				listener = nil
			default:
				break
			}
		}

		// MARK: The iPad connection

		private func accept(_ connection: NWConnection) {
			guard listener != nil else {
				connection.cancel()
				return
			}
			dropClient(reason: "A new iPad connection replaces the old one")
			let link = Link(connection: connection, label: "tetsu.relay.host")
			self.link = link
			link.onMessage = { [weak link] type, payload in
				// Controller state is the hot path: no hop to the main actor
				if type == .controller {
					Server.applyController(payload)
					return
				}
				CallbackBox.toMain {
					guard let link, Server.shared.link === link else { return }
					Server.shared.handle(type, payload)
				}
			}
			link.onClose = { [weak link] error in
				CallbackBox.toMain {
					guard let link, Server.shared.link === link else { return }
					Server.shared.dropClient(reason: error.map { "iPad link closed: \($0)" } ?? "iPad disconnected")
				}
			}
			link.start()
			status = "iPad connected: \(connection.endpoint)"
			log("iPad connected from \(connection.endpoint)")
		}

		/// The run that the controller path reads from the link's queue.
		nonisolated(unsafe) private static var controllerRun: HostRun?
		nonisolated private static let controllerLock = NSLock()

		nonisolated private static func applyController(_ payload: Data) {
			guard payload.count == MemoryLayout<ChiakiControllerState>.size else { return }
			controllerLock.withLock {
				guard let run = controllerRun else { return }
				var state = ChiakiControllerState()
				_ = withUnsafeMutableBytes(of: &state) { payload.copyBytes(to: $0) }
				run.setControllerState(&state)
			}
		}

		private func setControllerRun(_ run: HostRun?) {
			Server.controllerLock.withLock { Server.controllerRun = run }
		}

		private func handle(_ type: Message, _ payload: Data) {
			switch type {
			case .start:
				var r = Reader(payload)
				guard (try? r.u32()) == Relay.magic, (try? r.u32()) == Relay.version else {
					sendQuit(CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_VERSION_MISMATCH,
						"The Mac and the iPad run different Tetsu versions. Install the same version on both.")
					return
				}
				startSession()
			case .requestIDR:
				run?.requestIDR()
			case .stop:
				var r = Reader(payload)
				let sleep = ((try? r.u8()) ?? 0) != 0
				if sleep, let run { run.gotoBed() }
				stopRun()
				link?.cancel()
			case .goHome:
				run?.goHome()
			default:
				break
			}
		}

		/// Ends the PS5 session and the iPad connection.
		private func dropClient(reason: String) {
			if link != nil || run != nil {
				log(reason)
			}
			stopRun()
			link?.cancel()
			link = nil
			if listener != nil {
				status = "Waiting for the iPad on port \(Relay.port)"
			}
		}

		private func stopRun() {
			wakeTask?.cancel()
			wakeTask = nil
			setControllerRun(nil)
			if let run {
				self.run = nil
				run.teardown()
			}
			if let activity {
				ProcessInfo.processInfo.endActivity(activity)
				self.activity = nil
			}
		}

		private func sendQuit(_ reason: ChiakiQuitReason, _ message: String) {
			var w = Writer()
			w.u32(reason.rawValue)
			w.text(message)
			link?.send(.quit, w.data)
			log("Quit: \(message)")
		}

		private func sendStatus(_ text: String) {
			var w = Writer()
			w.text(text)
			link?.send(.status, w.data)
			status = text
		}

		// MARK: The PS5 session

		/// The paired PS5 to use: a discovered, awake one first, then a discovered one in rest mode,
		/// then a manual host.
		private func pickConsole() -> Hosts.Item? {
			guard let settings else { return nil }
			let items = Hosts.Model.shared(settings: settings).items.filter { $0.isRegistered && $0.entry.isPS5 }
			return items.first { $0.isDiscovered && $0.entry.state == .ready }
				?? items.first { $0.isDiscovered && $0.entry.state == .standby }
				?? items.first { $0.isManual }
				?? items.first
		}

		private func startSession() {
			guard run == nil, wakeTask == nil else { return }
			guard let settings, let item = pickConsole(), let registered = item.entry.registered else {
				sendQuit(CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN,
					"The Mac has no paired PS5. Pair the PS5 in Tetsu on the Mac first.")
				link?.cancel()
				return
			}
			if item.isDiscovered && item.entry.state == .standby {
				sendStatus("Waking the PS5")
				let model = Hosts.Model.shared(settings: settings)
				model.sendWakeup(item)
				let id = item.id
				wakeTask = Task { @MainActor [weak self] in
					for _ in 0..<45 {
						try? await Task.sleep(for: .seconds(1))
						if Task.isCancelled { return }
						if model.items.first(where: { $0.id == id })?.entry.state == .ready { break }
					}
					guard let self, !Task.isCancelled else { return }
					self.wakeTask = nil
					self.openSession(host: item.entry.address, registered: registered)
				}
				return
			}
			openSession(host: item.entry.address, registered: registered)
		}

		private func openSession(host: String, registered: RegisteredHost) {
			guard let settings, let link, !link.isClosed else { return }
			let info = StreamConnectInfo(host: host, registered: registered)
			let config = Session.Config(settings: settings, info: info)
			do {
				let run = try HostRun(info: info, config: config, link: link)
				// The iPad makes its decoder from this before the first video sample
				var w = Writer()
				w.u32(Relay.magic)
				w.u32(Relay.version)
				w.u32(config.decoderCodec.rawValue)
				w.u32(config.videoProfile.max_fps)
				link.send(.hello, w.data)
				try run.start()
				self.run = run
				setControllerRun(run)
				activity = ProcessInfo.processInfo.beginActivity(
					options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical],
					reason: "Tetsu relays the PS5 stream to the iPad")
				status = "Relaying \(registered.serverNickname) to the iPad"
				log("Session to \(host) started for the iPad (\(config.videoProfile.width)x\(config.videoProfile.height), \(config.videoProfile.max_fps) fps, \(config.videoProfile.bitrate) kbit/s)")
			} catch {
				sendQuit(CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN, "The Mac could not start the PS5 session: \(error)")
				link.cancel()
			}
		}

		/// lib/ ended the session (main actor).
		fileprivate func runEnded(_ run: HostRun, reason: ChiakiQuitReason, message: String?) {
			guard self.run === run else { return }
			sendQuit(reason, message ?? String(cString: chiaki_quit_reason_string(reason)))
			stopRun()
			link?.cancel()
		}

		fileprivate func loginPinRequested(_ run: HostRun) {
			guard self.run === run else { return }
			run.enterLoginPin()
		}

		private func log(_ text: String) {
			AppLog.app.notice("Relay: \(text, privacy: .public)")
			FileHandle.standardError.write(Data("[Tetsu] [Relay] \(text)\n".utf8))
		}
	}
}

// MARK: - One headless PS5 session

extension Relay {
	final class HostRun: @unchecked Sendable {
		let session: UnsafeMutablePointer<ChiakiSession>
		let log: ChiakiLogBridge
		let link: Link
		private let hostCString: UnsafeMutablePointer<CChar>
		private let loginPin: String
		private let lock = NSLock()
		private var initialized = false
		private var threadRunning = false
		private var allocated = true
		/// True while video is dropped because the iPad link is too slow.
		private var dropping = false

		init(info: StreamConnectInfo, config: Session.Config, link: Link) throws {
			self.link = link
			loginPin = info.initialLoginPin
			log = ChiakiLogBridge(levelMask: ChiakiLogBridge.levelMask(verbose: config.logVerbose))
			session = .allocate(capacity: 1)
			hostCString = strdup(info.host)

			var ci = ChiakiConnectInfo()
			guard info.registKey.count == MemoryLayout.size(ofValue: ci.regist_key) else {
				throw Session.StartError.invalidRegistKey
			}
			guard info.morning.count == MemoryLayout.size(ofValue: ci.morning) else {
				throw Session.StartError.invalidMorning
			}
			ci.ps5 = info.isPS5
			ci.host = UnsafePointer(hostCString)
			ci.video_profile = config.videoProfile
			ci.video_profile_auto_downgrade = true
			ci.enable_keyboard = false
			ci.enable_idr_on_fec_failure = config.enableIDROnFECFailure
			ci.enable_dualsense = config.enableDualSense
			ci.packet_loss_max = config.packetLossMax
			// The relay always forwards audio and video
			ci.audio_video_disabled = ChiakiDisableAudioVideo(rawValue: 0)
			_ = withUnsafeMutableBytes(of: &ci.regist_key) { dst in
				info.registKey.copyBytes(to: dst.bindMemory(to: UInt8.self))
			}
			_ = withUnsafeMutableBytes(of: &ci.morning) { dst in
				info.morning.copyBytes(to: dst.bindMemory(to: UInt8.self))
			}

			let err = chiaki_session_init(session, &ci, log.pointer)
			guard err == CHIAKI_ERR_SUCCESS else {
				throw Session.StartError.sessionInit(err)
			}
			initialized = true

			let user = CallbackBox.userPointer(self)
			chiaki_session_set_video_sample_cb(session, relayVideoCallback, user)
			var audio = ChiakiAudioSink()
			audio.user = user
			audio.header_cb = relayAudioHeaderCallback
			audio.frame_cb = relayAudioFrameCallback
			chiaki_session_set_audio_sink(session, &audio)
			chiaki_session_set_event_cb(session, relayEventCallback, user)
		}

		deinit {
			teardown()
		}

		func start() throws {
			let err = chiaki_session_start(session)
			guard err == CHIAKI_ERR_SUCCESS else { throw Session.StartError.sessionStart(err) }
			lock.withLock { threadRunning = true }
		}

		/// Stops and frees the session. Safe to call more than once. Main actor.
		func teardown() {
			let (wasAllocated, wasInitialized, wasRunning) = lock.withLock {
				let r = (allocated, initialized, threadRunning)
				allocated = false
				initialized = false
				threadRunning = false
				return r
			}
			guard wasAllocated else { return }
			if wasInitialized {
				chiaki_session_stop(session)
				if wasRunning { chiaki_session_join(session) }
				chiaki_session_fini(session)
			}
			session.deallocate()
			free(hostCString)
		}

		private var running: Bool { lock.withLock { threadRunning } }

		func setControllerState(_ state: inout ChiakiControllerState) {
			guard running else { return }
			chiaki_session_set_controller_state(session, &state)
		}

		func requestIDR() {
			guard running else { return }
			if chiaki_session_request_idr(session) == CHIAKI_ERR_SUCCESS,
			   let receiver = session.pointee.stream_connection.video_receiver {
				chiaki_video_receiver_set_waiting_for_idr(receiver, true)
			}
		}

		func goHome() {
			guard running else { return }
			chiaki_session_go_home(session)
		}

		func gotoBed() {
			guard running else { return }
			chiaki_session_goto_bed(session)
		}

		func enterLoginPin() {
			guard running else { return }
			let bytes = Array(loginPin.utf8)
			_ = bytes.withUnsafeBufferPointer { buf in
				chiaki_session_set_login_pin(session, buf.baseAddress, buf.count)
			}
		}

		// lib/ threads

		fileprivate func forwardVideo(_ buf: UnsafeMutablePointer<UInt8>, _ size: Int, framesLost: Int32, recovered: Bool) {
			if link.pendingBytes > Relay.maxPendingVideoBytes {
				if !lock.withLock({ let was = dropping; dropping = true; return was }) {
					FileHandle.standardError.write(Data("[Tetsu] [Relay] The iPad link is too slow: video dropped until it catches up\n".utf8))
				}
				return
			}
			if lock.withLock({ let was = dropping; dropping = false; return was }) {
				// The iPad missed frames: start again from a key frame
				requestIDR()
			}
			var w = Writer()
			w.i32(framesLost)
			w.u8(recovered ? 1 : 0)
			w.bytes(UnsafeRawBufferPointer(start: buf, count: size))
			link.send(.video, w.data)
		}
	}
}

// MARK: - lib/ callbacks of the relay host

private let relayVideoCallback: ChiakiVideoSampleCallback = { buf, size, framesLost, recovered, user in
	guard let buf, let run = CallbackBox.object(user, as: Relay.HostRun.self) else { return true }
	run.forwardVideo(buf, size, framesLost: framesLost, recovered: recovered)
	// The iPad decodes; it asks for a key frame (requestIDR) when a frame is bad
	return true
}

private let relayAudioHeaderCallback: ChiakiAudioSinkHeader = { header, user in
	guard let header, let run = CallbackBox.object(user, as: Relay.HostRun.self) else { return }
	var w = Relay.Writer()
	w.u8(header.pointee.channels)
	w.u8(header.pointee.bits)
	w.u32(header.pointee.rate)
	w.u32(header.pointee.frame_size)
	run.link.send(.audioHeader, w.data)
}

private let relayAudioFrameCallback: ChiakiAudioSinkFrame = { buf, size, user in
	guard let buf, size > 0, let run = CallbackBox.object(user, as: Relay.HostRun.self) else { return }
	run.link.send(.audioFrame, Data(bytes: buf, count: size))
}

private let relayEventCallback: ChiakiEventCallback = { event, user in
	guard let event, let run = CallbackBox.object(user, as: Relay.HostRun.self) else { return }
	switch event.pointee.type {
	case CHIAKI_EVENT_CONNECTED:
		run.link.send(.connected)
		run.requestIDR()
	case CHIAKI_EVENT_QUIT:
		let reason = event.pointee.quit.reason
		let message = event.pointee.quit.reason_str.map { String(cString: $0) }
		CallbackBox.toMain {
			Relay.Server.shared.runEnded(run, reason: reason, message: message)
		}
	case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
		CallbackBox.toMain {
			Relay.Server.shared.loginPinRequested(run)
		}
	case CHIAKI_EVENT_RUMBLE:
		var w = Relay.Writer()
		w.u8(event.pointee.rumble.left)
		w.u8(event.pointee.rumble.right)
		run.link.send(.rumble, w.data)
	case CHIAKI_EVENT_VIDEO_FEC_FAILURE:
		if !event.pointee.video_fec_failure.idr_request_sent {
			run.requestIDR()
		}
	default:
		break
	}
}
#endif
