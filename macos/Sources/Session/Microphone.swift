// The microphone: the port of InitMic, QueueMicData, DrainMicRingBuffer, ProcessMicFrame and
// ReadMic (gui/src/streamsession.cpp:1102-1426). SDL2 capture, speexdsp noise and echo
// suppression, and the opus encoder of lib/.
//
// SDL calls the capture callback on its audio thread. The data goes into a ring buffer and a
// private serial queue encodes it. Audio never goes through the main actor (contract C6).

import AVFoundation
import Foundation
import CChiaki

extension Session {
	/// MICROPHONE_SAMPLES: one opus frame, 10 ms at 48 kHz.
	static let microphoneSamples = 480
	/// ECHO_QUEUE_MAX.
	static let echoQueueMax = 40

	/// Mixes stereo S16 to mono (the average of both channels).
	static func stereoToMono(_ stereo: UnsafeBufferPointer<Int16>) -> [Int16] {
		let frames = stereo.count / 2
		var mono = [Int16](repeating: 0, count: frames)
		for i in 0..<frames {
			mono[i] = Int16((Int32(stereo[2 * i]) + Int32(stereo[2 * i + 1])) / 2)
		}
		return mono
	}

	/// Copies each mono sample to both stereo channels.
	static func monoToStereo(_ mono: UnsafeBufferPointer<Int16>) -> [Int16] {
		var stereo = [Int16](repeating: 0, count: mono.count * 2)
		for i in 0..<mono.count {
			stereo[2 * i] = mono[i]
			stereo[2 * i + 1] = mono[i]
		}
		return stereo
	}

	/// Microphone permission (`macMicPermission.m`).
	enum MicPermission {
		case authorized, denied, restricted, notDetermined

		static var current: MicPermission {
			switch AVCaptureDevice.authorizationStatus(for: .audio) {
			case .authorized: .authorized
			case .denied: .denied
			case .restricted: .restricted
			default: .notDetermined
			}
		}

		/// Asks the user. `done` runs on the main actor.
		static func request(_ done: @escaping @MainActor @Sendable (Bool) -> Void) {
			AVCaptureDevice.requestAccess(for: .audio) { granted in
				CallbackBox.toMain { done(granted) }
			}
		}
	}

	/// The microphone of one run. It owns the opus encoder and the speex states.
	final class Microphone: @unchecked Sendable {
		let encoder: UnsafeMutablePointer<ChiakiOpusEncoder>
		private let speechProcessing: Bool
		private let deviceName: String
		private let bufferSize: Int
		private var echoState: OpaquePointer?
		private var preprocessState: OpaquePointer?
		private let encodeQueue = DispatchQueue(label: "chiaki.mic.encode", qos: .userInteractive)

		// Guarded by `lock`
		private let lock = NSLock()
		private var device: SDL_AudioDeviceID = 0
		private var active = false
		private var muted = true
		private var ring = ByteRing()
		private var drainQueued = false
		private var overflowLogged = false
		private var echoQueue: [[Int16]] = []
		private var frameBytes = 0

		// Only on `encodeQueue`
		private var micBuf: [Int16] = []
		private var micBufFill = 0

		/// Sets the encoder header for `session` (streamsession.cpp:319-321) and the speex
		/// states (`:219-235`).
		init(config: Config, session: UnsafeMutablePointer<ChiakiSession>, log: ChiakiLogBridge) {
			speechProcessing = config.speechProcessing
			deviceName = config.audioInDevice
			bufferSize = config.audioBufferSize
			encoder = .allocate(capacity: 1)
			chiaki_opus_encoder_init(encoder, log.pointer)
			var header = ChiakiAudioHeader()
			chiaki_audio_header_set(&header, 2, 16, UInt32(Session.microphoneSamples * 100), UInt32(Session.microphoneSamples))
			chiaki_opus_encoder_header(&header, encoder, session)

			if speechProcessing {
				let n = Int32(Session.microphoneSamples)
				echoState = speex_echo_state_init(n, n * 10)
				preprocessState = speex_preprocess_state_init(n, n * 100)
				var noise = Int32(-config.noiseSuppressLevel)
				var echo = Int32(-config.echoSuppressLevel)
				speex_preprocess_ctl(preprocessState, SPEEX_PREPROCESS_SET_ECHO_STATE, UnsafeMutableRawPointer(echoState))
				speex_preprocess_ctl(preprocessState, SPEEX_PREPROCESS_SET_NOISE_SUPPRESS, &noise)
				speex_preprocess_ctl(preprocessState, SPEEX_PREPROCESS_GET_NOISE_SUPPRESS, &noise)
				AppLog.app.info("Noise suppress level is \(noise) dB")
				speex_preprocess_ctl(preprocessState, SPEEX_PREPROCESS_SET_ECHO_SUPPRESS, &echo)
				speex_preprocess_ctl(preprocessState, SPEEX_PREPROCESS_GET_ECHO_SUPPRESS, &echo)
				AppLog.app.info("Echo suppress level is \(echo) dB")
			}
		}

		/// The mic sample rate (`opus_encoder.audio_header.rate`).
		var rate: UInt32 { encoder.pointee.audio_header.rate }
		var isOpen: Bool { lock.withLock { device != 0 } }

		/// Call after the session is joined.
		func fini() {
			close()
			encodeQueue.sync {}
			chiaki_opus_encoder_fini(encoder)
			encoder.deallocate()
			if let echoState { speex_echo_state_destroy(echoState) }
			if let preprocessState { speex_preprocess_state_destroy(preprocessState) }
			echoState = nil
			preprocessState = nil
		}

		/// `InitMic`: opens the capture device. Mono with speech processing (mixed to stereo
		/// after speex), else stereo. Returns false on failure.
		func open() -> Bool {
			close()
			let channels = speechProcessing ? 1 : 2
			let bytes = channels * Session.microphoneSamples * MemoryLayout<Int16>.size
			encodeQueue.sync {
				micBuf = [Int16](repeating: 0, count: channels * Session.microphoneSamples)
				micBufFill = 0
			}
			lock.withLock {
				frameBytes = bytes
				ring = ByteRing(capacity: bytes * 8)
				drainQueued = false
				overflowLogged = false
				echoQueue.removeAll()
			}

			var spec = SDL_AudioSpec()
			spec.freq = Int32(rate)
			spec.channels = UInt8(channels)
			spec.format = SDL_AudioFormat(AUDIO_S16SYS)
			spec.samples = UInt16(truncatingIfNeeded: bufferSize / 4)
			spec.callback = microphoneCaptureCallback
			spec.userdata = CallbackBox.userPointer(self)

			var obtained = SDL_AudioSpec()
			var name = deviceName
			var dev = Self.openDevice(name, &spec, &obtained)
			if dev == 0 {
				AppLog.app.error("Failed to open Microphone '\(name, privacy: .public)': \(String(cString: SDL_GetError()), privacy: .public)")
				if name.isEmpty { return false }
				name = ""
				dev = Self.openDevice(nil, &spec, &obtained)
				if dev == 0 {
					AppLog.app.error("Failed to open default Microphone: \(String(cString: SDL_GetError()), privacy: .public)")
					return false
				}
			}
			if name.isEmpty { name = "Auto" }
			lock.withLock {
				device = dev
				active = true
			}
			AppLog.app.info("Microphone '\(name, privacy: .public)' opened with \(obtained.channels) channels @ \(obtained.freq) Hz, buffer size \(obtained.size)")
			return true
		}

		private static func openDevice(_ name: String?, _ spec: inout SDL_AudioSpec, _ obtained: inout SDL_AudioSpec) -> SDL_AudioDeviceID {
			if let name, !name.isEmpty {
				return name.withCString { SDL_OpenAudioDevice($0, 1, &spec, &obtained, 0) }
			}
			return SDL_OpenAudioDevice(nil, 1, &spec, &obtained, 0)
		}

		/// Pauses the capture while muted.
		func setMuted(_ muted: Bool) {
			let dev: SDL_AudioDeviceID = lock.withLock {
				self.muted = muted
				return device
			}
			if dev != 0 {
				SDL_PauseAudioDevice(dev, muted ? 1 : 0)
			}
		}

		/// Closes the device (`mic_active = false`). Safe to call more than once.
		func close() {
			let dev: SDL_AudioDeviceID = lock.withLock {
				active = false
				let d = device
				device = 0
				ring.clear()
				echoQueue.removeAll()
				return d
			}
			if dev != 0 {
				SDL_CloseAudioDevice(dev)
			}
		}

		/// The echo reference from the audio output (`PushAudioFrame`, speex part): stereo
		/// bytes of one output frame, mixed to mono and queued.
		func pushEchoReference(_ bytes: UnsafeRawBufferPointer) {
			guard speechProcessing else { return }
			let expected: Int? = lock.withLock { (active && !muted) ? frameBytes * 2 : nil }
			guard let expected else { return }
			guard bytes.count == expected else {
				AppLog.app.warning("Skipping echo reference frame with unexpected size \(bytes.count), expected \(expected)")
				return
			}
			let mono = Session.stereoToMono(bytes.bindMemory(to: Int16.self))
			lock.withLock {
				if echoQueue.count >= Session.echoQueueMax {
					echoQueue.removeFirst()
				}
				echoQueue.append(mono)
			}
		}

		/// `QueueMicData`: on SDL's audio thread.
		fileprivate func queueCaptured(_ data: UnsafeRawBufferPointer) {
			var scheduleDrain = false
			var logOverflow = false
			lock.withLock {
				guard active, ring.capacity > 0, data.count > 0 else { return }
				if ring.write(data), !overflowLogged {
					overflowLogged = true
					logOverflow = true
				}
				if !drainQueued {
					drainQueued = true
					scheduleDrain = true
				}
			}
			if logOverflow {
				AppLog.app.warning("Mic ring buffer overflow, dropping stale captured audio")
			}
			if scheduleDrain {
				encodeQueue.async { [self] in drain() }
			}
		}

		/// `DrainMicRingBuffer`: on `encodeQueue`.
		private func drain() {
			while true {
				let chunk: [UInt8]? = lock.withLock {
					guard active else {
						drainQueued = false
						ring.clear()
						overflowLogged = false
						return nil
					}
					if ring.isEmpty {
						drainQueued = false
						overflowLogged = false
						return nil
					}
					return ring.readChunk(max: ring.capacity)
				}
				guard let chunk else { return }
				chunk.withUnsafeBytes { readMic($0) }
			}
		}

		/// `ReadMic`: cuts the data into opus frames. On `encodeQueue`.
		private func readMic(_ data: UnsafeRawBufferPointer) {
			guard lock.withLock({ active && !muted }) else { return }
			let frameBytes = micBuf.count * MemoryLayout<Int16>.size
			var offset = 0
			while offset < data.count {
				let space = frameBytes - micBufFill
				let n = min(space, data.count - offset)
				micBuf.withUnsafeMutableBytes { dst in
					dst.baseAddress!.advanced(by: micBufFill).copyMemory(from: data.baseAddress!.advanced(by: offset), byteCount: n)
				}
				micBufFill += n
				offset += n
				if micBufFill == frameBytes {
					micBufFill = 0
					if !processFrame() { return }
				}
			}
		}

		/// `ProcessMicFrame`: speex and opus for one frame in `micBuf`. On `encodeQueue`.
		private func processFrame() -> Bool {
			guard speechProcessing, let preprocessState else {
				micBuf.withUnsafeMutableBufferPointer { chiaki_opus_encoder_frame($0.baseAddress, encoder) }
				return true
			}
			let echo: [Int16]? = lock.withLock { echoQueue.isEmpty ? nil : echoQueue.removeFirst() }
			var cleaned = micBuf
			if let echo, echo.count == micBuf.count, let echoState {
				var out = [Int16](repeating: 0, count: micBuf.count)
				micBuf.withUnsafeBufferPointer { rec in
					echo.withUnsafeBufferPointer { play in
						out.withUnsafeMutableBufferPointer { o in
							speex_echo_cancellation(echoState, rec.baseAddress, play.baseAddress, o.baseAddress)
						}
					}
				}
				cleaned = out
			}
			_ = cleaned.withUnsafeMutableBufferPointer { speex_preprocess_run(preprocessState, $0.baseAddress) }
			var stereo = cleaned.withUnsafeBufferPointer { Session.monoToStereo($0) }
			stereo.withUnsafeMutableBufferPointer { chiaki_opus_encoder_frame($0.baseAddress, encoder) }
			return true
		}
	}
}

/// The SDL capture callback (`spec.callback` of InitMic), on SDL's audio thread.
private let microphoneCaptureCallback: SDL_AudioCallback = { user, stream, len in
	guard let stream, len > 0, let mic = CallbackBox.object(user, as: Session.Microphone.self) else { return }
	mic.queueCaptured(UnsafeRawBufferPointer(start: stream, count: Int(len)))
}
