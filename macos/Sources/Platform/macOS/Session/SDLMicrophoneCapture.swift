// The microphone capture device on macOS: the SDL2 part of InitMic
// (gui/src/streamsession.cpp:1102-1180).
//
// macOS only (docs/ipados/README.md, C4 and C5): the `MicrophoneCaptureBackend` of
// `Backends.makeMicrophoneCapture` on macOS. `Session.Microphone` does the rest.

import Foundation
import CChiaki

extension Session {
	/// The SDL capture device of one microphone.
	final class SDLMicrophoneCapture: MicrophoneCaptureBackend, @unchecked Sendable {
		// Guarded by `lock`
		private let lock = NSLock()
		private var device: SDL_AudioDeviceID = 0
		private var capture: (@Sendable (UnsafeRawBufferPointer) -> Void)?

		init() {}

		var isOpen: Bool { lock.withLock { device != 0 } }

		func open(rate: UInt32, channels: Int, bufferSize: Int, deviceName: String,
			capture: @escaping @Sendable (UnsafeRawBufferPointer) -> Void) -> Bool {
			close()
			lock.withLock { self.capture = capture }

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
				if name.isEmpty { return fail() }
				name = ""
				dev = Self.openDevice(nil, &spec, &obtained)
				if dev == 0 {
					AppLog.app.error("Failed to open default Microphone: \(String(cString: SDL_GetError()), privacy: .public)")
					return fail()
				}
			}
			if name.isEmpty { name = "Auto" }
			lock.withLock { device = dev }
			AppLog.app.info("Microphone '\(name, privacy: .public)' opened with \(obtained.channels) channels @ \(obtained.freq) Hz, buffer size \(obtained.size)")
			return true
		}

		private func fail() -> Bool {
			lock.withLock { capture = nil }
			return false
		}

		private static func openDevice(_ name: String?, _ spec: inout SDL_AudioSpec, _ obtained: inout SDL_AudioSpec) -> SDL_AudioDeviceID {
			if let name, !name.isEmpty {
				return name.withCString { SDL_OpenAudioDevice($0, 1, &spec, &obtained, 0) }
			}
			return SDL_OpenAudioDevice(nil, 1, &spec, &obtained, 0)
		}

		func setMuted(_ muted: Bool) {
			let dev = lock.withLock { device }
			if dev != 0 {
				SDL_PauseAudioDevice(dev, muted ? 1 : 0)
			}
		}

		func close() {
			let dev: SDL_AudioDeviceID = lock.withLock {
				let d = device
				device = 0
				return d
			}
			if dev != 0 {
				// Returns after the capture callback has finished
				SDL_CloseAudioDevice(dev)
			}
			lock.withLock { capture = nil }
		}

		/// On SDL's audio thread.
		fileprivate func deliver(_ data: UnsafeRawBufferPointer) {
			let capture = lock.withLock { self.capture }
			capture?(data)
		}
	}
}

/// The SDL capture callback (`spec.callback` of InitMic), on SDL's audio thread.
private let microphoneCaptureCallback: SDL_AudioCallback = { user, stream, len in
	guard let stream, len > 0, let mic = CallbackBox.object(user, as: Session.SDLMicrophoneCapture.self) else { return }
	mic.deliver(UnsafeRawBufferPointer(start: stream, count: Int(len)))
}
