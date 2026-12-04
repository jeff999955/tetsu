// Task K's stub of the AVAudioEngine microphone capture (docs/ipados/README.md, C5). Task A
// replaces this file's body. It builds on macOS and iOS; `Backends.makeMicrophoneCapture`
// uses it on iOS.

import Foundation

extension Session {
	/// Implements `MicrophoneCaptureBackend` with AVAudioEngine and AVAudioSession (task A).
	/// The stub logs "not implemented" and captures nothing.
	final class AVAudioMicrophoneCapture: MicrophoneCaptureBackend, @unchecked Sendable {
		init() {}

		var isOpen: Bool { false }

		func open(rate: UInt32, channels: Int, bufferSize: Int, deviceName: String,
			capture: @escaping @Sendable (UnsafeRawBufferPointer) -> Void) -> Bool {
			AppLog.app.error("AVAudioMicrophoneCapture: not implemented")
			FileHandle.standardError.write(Data("[ChiakiMac] [E] AVAudioMicrophoneCapture: not implemented\n".utf8))
			return false
		}

		func setMuted(_ muted: Bool) {}

		func close() {}
	}
}
