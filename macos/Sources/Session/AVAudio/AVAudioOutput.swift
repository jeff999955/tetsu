// Task K's stub of the AVAudioEngine sound out (docs/ipados/README.md, C5). Task A
// replaces this file's body. It builds on macOS and iOS; `Backends.makeAudioOutput` uses it
// on iOS.

import Foundation

extension Session {
	/// Implements `AudioOutputBackend` with AVAudioEngine (task A). The stub logs
	/// "not implemented" and plays nothing.
	final class AVAudioOutput: AudioOutputBackend, @unchecked Sendable {
		init(bufferSize: Int, volume: Int) {}

		var isOpen: Bool { false }

		func setVolume(_ volume: Int) {}

		@discardableResult
		func open(channels: UInt32, rate: UInt32, deviceName: String) -> String? {
			AppLog.app.error("AVAudioOutput: not implemented")
			FileHandle.standardError.write(Data("[ChiakiMac] [E] AVAudioOutput: not implemented\n".utf8))
			return nil
		}

		func push(_ samples: UnsafePointer<Int16>, frames: Int, echo: (UnsafeRawBufferPointer) -> Void) {}

		func close() {}
	}
}
