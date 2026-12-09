// The iPad side of the relay (Tetsu 1.1.0, RelayProtocol.swift). It takes the place of a
// `Session.Run`: the samples come from the Mac instead of lib/'s session, and go into the same
// VideoToolbox decoder, Metal renderer and audio output as a direct stream. The controller
// state goes to the Mac.

import Foundation
import Network
import CChiaki

extension Relay {
	/// What the relay client tells the stream session (main actor).
	enum ClientEvent: Sendable {
		case connected
		case quit(StreamQuitReason)
		case rumble(left: UInt8, right: UInt8)
		case audioFormat(channels: UInt32, rate: UInt32)
	}

	final class ClientRun: @unchecked Sendable {
		let link: Link
		let log: ChiakiLogBridge
		let audio: any AudioOutputBackend
		let slot: Session.RendererSlot
		let opusDecoder: UnsafeMutablePointer<ChiakiOpusDecoder>
		/// Called on the main actor, in order.
		var onEvent: (@MainActor @Sendable (ClientEvent) -> Void)?

		private let lock = NSLock()
		private var opusSink = ChiakiAudioSink()
		private var decoder: UnsafeMutablePointer<ChiakiVtDecoder>?
		private var closed = false
		private var gotConnected = false
		private var lastIDRRequest = Date.distantPast
		private var videoBytes = 0

		init(host: String, config: Session.Config, renderer: Session.RendererSlot) {
			log = ChiakiLogBridge(levelMask: ChiakiLogBridge.levelMask(verbose: config.logVerbose))
			slot = renderer
			audio = Backends.makeAudioOutput(bufferSize: config.audioBufferSize, volume: config.audioVolume)
			opusDecoder = .allocate(capacity: 1)
			chiaki_opus_decoder_init(opusDecoder, log.pointer)
			let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: Relay.port)!,
				using: Relay.tcpParameters())
			link = Link(connection: connection, label: "tetsu.relay.client")
			let user = CallbackBox.userPointer(self)
			chiaki_opus_decoder_set_cb(opusDecoder, relayOpusSettingsCallback, relayOpusFrameCallback, user)
			chiaki_opus_decoder_get_sink(opusDecoder, &opusSink)
		}

		deinit {
			// The session calls teardown(). This is the fallback; it may run on the link's queue,
			// so it must not wait on that queue.
			guard !closed else { return }
			link.cancel()
			if let decoder {
				chiaki_vt_decoder_fini(decoder)
				decoder.deallocate()
			}
			chiaki_opus_decoder_fini(opusDecoder)
			opusDecoder.deallocate()
		}

		func start() {
			link.onReady = { [weak self] in
				var w = Writer()
				w.u32(Relay.magic)
				w.u32(Relay.version)
				self?.link.send(.start, w.data)
			}
			link.onMessage = { [weak self] type, payload in
				self?.handle(type, payload)
			}
			link.onClose = { [weak self] error in
				guard let self else { return }
				let text = error.map { "The connection to the Mac ended: \($0)" } ?? "The Mac ended the connection"
				self.post(.quit(StreamQuitReason(code: CHIAKI_QUIT_REASON_SESSION_REQUEST_CONNECTION_REFUSED, message: text)))
			}
			link.start()
		}

		/// Bytes of video since the last call (for the bitrate in the stats).
		func takeVideoBytes() -> Int {
			lock.withLock {
				let b = videoBytes
				videoBytes = 0
				return b
			}
		}

		func sendController(_ state: ChiakiControllerState) {
			var s = state
			let data = withUnsafeBytes(of: &s) { Data($0) }
			link.send(.controller, data)
		}

		func requestIDR() {
			link.send(.requestIDR)
		}

		func goHome() {
			link.send(.goHome)
		}

		func stop(sleep: Bool) {
			var w = Writer()
			w.u8(sleep ? 1 : 0)
			link.send(.stop, w.data)
		}

		/// Ends the connection and frees the decoders. Main actor. Safe to call more than once.
		func teardown() {
			let first = lock.withLock {
				let was = closed
				closed = true
				return !was
			}
			guard first else { return }
			// Let the stop message go out first, then close
			link.queue.asyncAfter(deadline: .now() + 0.2) { [link] in link.cancel() }
			audio.close()
			// The link's queue runs the decoders: free them there, after any frame in progress
			let decoderToFree = lock.withLock { () -> UnsafeMutablePointer<ChiakiVtDecoder>? in
				let d = decoder
				decoder = nil
				return d
			}
			let opus = opusDecoder
			link.queue.sync {
				if let d = decoderToFree {
					chiaki_vt_decoder_fini(d)
					d.deallocate()
				}
				chiaki_opus_decoder_fini(opus)
				opus.deallocate()
			}
		}

		private var isClosed: Bool { lock.withLock { closed } }

		private func post(_ event: ClientEvent) {
			CallbackBox.toMain { [weak self] in
				guard let self, !self.isClosed else { return }
				self.onEvent?(event)
			}
		}

		// MARK: Messages (on the link's queue)

		private func handle(_ type: Message, _ payload: Data) {
			guard !isClosed else { return }
			do {
				var r = Reader(payload)
				switch type {
				case .hello:
					guard try r.u32() == Relay.magic, try r.u32() == Relay.version else { throw ProtocolError.badHello }
					let codec = ChiakiCodec(rawValue: try r.u32())
					let fps = try r.u32()
					makeDecoder(codec: codec, fps: fps)
				case .connected:
					let first = lock.withLock {
						let was = gotConnected
						gotConnected = true
						return !was
					}
					if first { post(.connected) }
				case .video:
					let framesLost = try r.i32()
					let recovered = try r.u8() != 0
					decodeVideo(r.rest(), framesLost: framesLost, recovered: recovered)
				case .audioHeader:
					var header = ChiakiAudioHeader()
					header.channels = try r.u8()
					header.bits = try r.u8()
					header.rate = try r.u32()
					header.frame_size = try r.u32()
					opusSink.header_cb?(&header, opusSink.user)
				case .audioFrame:
					var packet = payload
					let size = packet.count
					packet.withUnsafeMutableBytes { p in
						guard let base = p.bindMemory(to: UInt8.self).baseAddress else { return }
						opusSink.frame_cb?(base, size, opusSink.user)
					}
				case .quit:
					let code = ChiakiQuitReason(rawValue: try r.u32())
					let text = r.text()
					post(.quit(StreamQuitReason(code: code, message: text.isEmpty ? nil : text)))
				case .rumble:
					let left = try r.u8()
					let right = try r.u8()
					post(.rumble(left: left, right: right))
				case .status:
					let text = r.text()
					FileHandle.standardError.write(Data("[Tetsu] [Relay] Mac: \(text)\n".utf8))
					AppLog.app.notice("Relay: Mac: \(text, privacy: .public)")
				default:
					break
				}
			} catch {
				post(.quit(StreamQuitReason(code: CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN, message: String(describing: error))))
				link.cancel()
			}
		}

		private func makeDecoder(codec: ChiakiCodec, fps: UInt32) {
			let old = lock.withLock { () -> UnsafeMutablePointer<ChiakiVtDecoder>? in
				let d = decoder
				decoder = nil
				return d
			}
			if let old {
				chiaki_vt_decoder_fini(old)
				old.deallocate()
			}
			let d = UnsafeMutablePointer<ChiakiVtDecoder>.allocate(capacity: 1)
			let err = chiaki_vt_decoder_init(d, log.pointer, codec, fps, relayVtFrameCallback, CallbackBox.userPointer(self))
			guard err == CHIAKI_ERR_SUCCESS else {
				d.deallocate()
				post(.quit(StreamQuitReason(code: CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN,
					message: "Failed to initialize the VideoToolbox decoder: \(String(cString: chiaki_error_string(err)))")))
				link.cancel()
				return
			}
			lock.withLock { decoder = d }
		}

		private func decodeVideo(_ sample: Data, framesLost: Int32, recovered: Bool) {
			guard let d = lock.withLock({ decoder }) else { return }
			let size = sample.count
			lock.withLock { videoBytes += size }
			// lib/'s contract: zero padding after each sample
			var buf = sample
			buf.append(Data(count: Int(CHIAKI_VIDEO_BUFFER_PADDING_SIZE)))
			let ok = buf.withUnsafeMutableBytes { p -> Bool in
				guard let base = p.bindMemory(to: UInt8.self).baseAddress else { return true }
				return chiaki_vt_decoder_video_sample_cb(base, size, framesLost, recovered, UnsafeMutableRawPointer(d))
			}
			if !ok {
				// A bad frame: ask the PS5 (through the Mac) for a key frame, at most once a second
				let now = Date()
				let send = lock.withLock {
					guard now.timeIntervalSince(lastIDRRequest) > 1 else { return false }
					lastIDRRequest = now
					return true
				}
				if send { requestIDR() }
			}
		}

		fileprivate func audioFormat(channels: UInt32, rate: UInt32) {
			post(.audioFormat(channels: channels, rate: rate))
		}
	}
}

private let relayVtFrameCallback: ChiakiVtFrameCallback = { frame, user in
	guard let frame else { return }
	guard let run = CallbackBox.object(user, as: Relay.ClientRun.self) else {
		chiaki_video_frame_release(frame)
		return
	}
	run.slot.present(frame)
}

private let relayOpusSettingsCallback: ChiakiOpusDecoderSettingsCallback = { channels, rate, user in
	guard let run = CallbackBox.object(user, as: Relay.ClientRun.self) else { return }
	run.audioFormat(channels: channels, rate: rate)
}

private let relayOpusFrameCallback: ChiakiOpusDecoderFrameCallback = { buf, frames, user in
	guard let buf, let run = CallbackBox.object(user, as: Relay.ClientRun.self) else { return }
	run.audio.push(buf, frames: Int(frames)) { _ in }
}
