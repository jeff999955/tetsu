// The microphone capture with AVAudioEngine (docs/ipados/TSK-605-avaudio.md, step 3; README CON-605).
// Shared by macOS and iOS: `Backends.makeMicrophoneCapture` uses it on iOS; wave 3
// uses it on the Mac.
//
// A tap on the engine's input node gets the hardware format. `S16Converter` converts it
// with `AVAudioConverter` to interleaved S16 at the requested rate and channels and cuts it
// into blocks. `Session.Microphone` does the speex and opus work on both platforms.
// The engine only runs while the microphone is not muted.

import AVFoundation
import Foundation

extension Session {
	/// Converts PCM buffers of any format to interleaved S16 at a fixed rate and channel
	/// count, and delivers the result in blocks of `blockFrames` frames. Not thread-safe:
	/// one tap thread uses it.
	final class S16Converter: @unchecked Sendable {
		let input: AVAudioFormat
		let output: AVAudioFormat
		let blockBytes: Int
		private let converter: AVAudioConverter
		private let block: UnsafeMutableRawPointer
		private var blockFill = 0

		init?(input: AVAudioFormat, rate: Double, channels: Int, blockFrames: Int) {
			guard input.sampleRate > 0, input.channelCount > 0, rate > 0, (1...2).contains(channels), blockFrames > 0,
				let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate,
					channels: AVAudioChannelCount(channels), interleaved: true),
				let converter = AVAudioConverter(from: input, to: output) else { return nil }
			// More channels in than out: mix them, do not take only the first
			converter.downmix = input.channelCount > output.channelCount
			self.input = input
			self.output = output
			self.converter = converter
			blockBytes = blockFrames * channels * MemoryLayout<Int16>.size
			block = .allocate(byteCount: blockBytes, alignment: 16)
		}

		deinit {
			block.deallocate()
		}

		/// Converts `buffer` (in the `input` format) and calls `deliver` for each full block.
		/// The rest waits for the next buffer. Returns false on a conversion error.
		@discardableResult
		func convert(_ buffer: AVAudioPCMBuffer, deliver: (UnsafeRawBufferPointer) -> Void) -> Bool {
			guard buffer.frameLength > 0 else { return true }
			let ratio = output.sampleRate / input.sampleRate
			let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
			guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return false }
			var given = false
			while true {
				out.frameLength = 0
				var error: NSError?
				// Give the buffer once, then "no data now": `.endOfStream` would reset the
				// converter and lose its resampler state between taps
				let status = converter.convert(to: out, error: &error) { _, inputStatus in
					if given {
						inputStatus.pointee = .noDataNow
						return nil
					}
					given = true
					inputStatus.pointee = .haveData
					return buffer
				}
				if status == .error {
					AppLog.app.error("Microphone: conversion failed: \(error?.localizedDescription ?? "unknown", privacy: .public)")
					return false
				}
				append(out, deliver: deliver)
				// `.haveData`: the output was full, more may wait in the converter
				if status != .haveData { return true }
			}
		}

		private func append(_ out: AVAudioPCMBuffer, deliver: (UnsafeRawBufferPointer) -> Void) {
			guard let data = out.int16ChannelData?[0] else { return }
			var src = UnsafeRawPointer(data)
			var left = Int(out.frameLength) * Int(output.channelCount) * MemoryLayout<Int16>.size
			while left > 0 {
				let n = min(left, blockBytes - blockFill)
				(block + blockFill).copyMemory(from: src, byteCount: n)
				blockFill += n
				src += n
				left -= n
				if blockFill == blockBytes {
					deliver(UnsafeRawBufferPointer(start: block, count: blockBytes))
					blockFill = 0
				}
			}
		}
	}

	/// Implements `MicrophoneCaptureBackend` with AVAudioEngine.
	final class AVAudioMicrophoneCapture: MicrophoneCaptureBackend, @unchecked Sendable {
		// Guarded by `opLock`: every engine call. The tap never takes it.
		private let opLock = NSLock()
		private var engine: AVAudioEngine?
		private var configObserver: (any NSObjectProtocol)?
		private var rate: Double = 0
		private var channels = 1
		private var blockFrames = 1
		#if os(macOS)
		/// The device that the engine uses: "Auto" (the default device) or a name.
		private var deviceName = "Auto"
		/// Watches the named device: if it goes away, the capture moves to the default device.
		private var deviceWatch: AudioDevices.AliveWatch?
		#endif

		// Guarded by `lock`: the tap path. Never held during an engine call.
		private let lock = NSLock()
		private var capture: (@Sendable (UnsafeRawBufferPointer) -> Void)?
		private var muted = true
		private var converter: S16Converter?

		init() {}

		deinit {
			close()
		}

		var isOpen: Bool { opLock.withLock { engine != nil } }

		/// True if the app may record. Does not ask: `StreamSession` asks before it opens.
		static var hasPermission: Bool {
			#if os(iOS)
			AVAudioApplication.shared.recordPermission == .granted
			#else
			AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
			#endif
		}

		/// Opens the default input (or, on macOS, the device named `deviceName`) for S16
		/// interleaved PCM: `channels` (1 or 2) at `rate` Hz, in blocks of `bufferSize / 4`
		/// frames (as the SDL capture's `spec.samples`). Starts muted: the engine runs after
		/// `setMuted(false)`. Returns false without permission or without an input device.
		/// On macOS an empty, "Auto" or unknown name gives the default device, as SDL did.
		func open(rate: UInt32, channels: Int, bufferSize: Int, deviceName: String,
			capture: @escaping @Sendable (UnsafeRawBufferPointer) -> Void) -> Bool {
			close()
			// Before any use of the input node: the input node asks for the permission
			guard Self.hasPermission else {
				AppLog.app.error("Microphone: no permission to record, the microphone stays off")
				return false
			}
			guard rate > 0, (1...2).contains(channels) else {
				AppLog.app.error("Microphone: unsupported format: \(channels) channels @ \(rate) Hz")
				return false
			}
			let link = AudioSessionLink.shared
			guard link.acquire(self, pause: { [weak self] in self?.pauseEngine() },
				resume: { [weak self] in self?.reconfigure() }) else { return false }

			return opLock.withLock {
				self.rate = Double(rate)
				self.channels = channels
				blockFrames = max(1, bufferSize / 4)
				lock.withLock {
					self.capture = capture
					muted = true
				}
				guard makeEngineLocked(deviceName: deviceName) else {
					lock.withLock { self.capture = nil }
					link.release(self)
					return false
				}
				return true
			}
		}

		/// Under `opLock`. Makes and prepares an engine with the tap on the device named
		/// `deviceName` (macOS) or on the default device. Does not start it.
		private func makeEngineLocked(deviceName: String) -> Bool {
			let engine = AVAudioEngine()
			var name = "Auto"
			#if os(macOS)
			// Set the device before the tap reads the input format. Only a named device is
			// set: an engine without a set device follows the system default.
			var device: AudioDeviceID?
			let selection = AudioDevices.resolve(deviceName, input: true)
			if !selection.isDefault {
				guard AVAudioOutput.setDevice(selection.id, on: engine.inputNode) else {
					AppLog.app.error("Failed to open Microphone '\(deviceName, privacy: .public)', using the default device")
					return makeEngineLocked(deviceName: "")
				}
				name = selection.name
				device = selection.id
			}
			#endif
			guard let hardware = installTap(on: engine) else {
				#if os(macOS)
				if device != nil {
					AppLog.app.error("Failed to open Microphone '\(deviceName, privacy: .public)', using the default device")
					return makeEngineLocked(deviceName: "")
				}
				#endif
				return false
			}
			engine.prepare()
			configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
				object: engine, queue: nil) { [weak self] _ in
				self?.reconfigure()
			}
			self.engine = engine
			#if os(macOS)
			self.deviceName = name
			if let device {
				deviceWatch = AudioDevices.AliveWatch(device: device) { [weak self] in
					self?.deviceLost(device)
				}
			}
			#endif
			AppLog.app.info("Microphone '\(name, privacy: .public)' opened with \(self.channels) channels @ \(self.rate) Hz, block \(self.blockFrames) frames, hardware \(hardware.channelCount) channels @ \(hardware.sampleRate) Hz")
			return true
		}

		/// Under `opLock`. Installs the tap with a converter for the input's current format.
		/// Returns the hardware format, or nil (after a log line) without an input device.
		private func installTap(on engine: AVAudioEngine) -> AVAudioFormat? {
			let input = engine.inputNode
			let hardware = input.outputFormat(forBus: 0)
			guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
				AppLog.app.error("Microphone: no audio input device")
				return nil
			}
			guard let converter = S16Converter(input: hardware, rate: rate, channels: channels, blockFrames: blockFrames) else {
				AppLog.app.error("Microphone: no converter from \(hardware.channelCount) channels @ \(hardware.sampleRate) Hz")
				return nil
			}
			lock.withLock { self.converter = converter }
			let tapFrames = AVAudioFrameCount(max(256, Double(blockFrames) * hardware.sampleRate / rate))
			do {
				if #available(macOS 27.0, iOS 27.0, *) {
					try input.installAudioTap(onBus: 0, bufferSize: tapFrames, format: nil) { [weak self] buffer, _ in
						self?.deliver(AVAudioPCMBuffer(copying: buffer), converter: converter)
					}
				} else {
					// macOS 26: the tap API before the throwing one. The buffer is only valid in
					// the block; `deliver` converts it there, under the lock.
					input.installTap(onBus: 0, bufferSize: tapFrames, format: nil) { [weak self] buffer, _ in
						self?.deliver(buffer, converter: converter)
					}
				}
			} catch {
				AppLog.app.error("Microphone: failed to install the tap: \(error.localizedDescription, privacy: .public)")
				lock.withLock { self.converter = nil }
				return nil
			}
			return hardware
		}

		/// On the tap thread.
		private func deliver(_ pcm: AVAudioPCMBuffer, converter: S16Converter) {
			lock.withLock {
				// `close` clears `capture` under this lock: no delivery after it returns
				guard !muted, let capture, self.converter === converter else { return }
				converter.convert(pcm) { capture($0) }
			}
		}

		/// Resumes (false) or pauses (true) the capture. The engine (and the system's
		/// microphone indicator) runs only while not muted.
		func setMuted(_ muted: Bool) {
			opLock.withLock {
				lock.withLock { self.muted = muted }
				guard let engine else { return }
				if muted {
					engine.pause()
				} else if !engine.isRunning {
					do {
						try engine.start()
					} catch {
						AppLog.app.error("Microphone: failed to start the engine: \(error.localizedDescription, privacy: .public)")
					}
				}
			}
		}

		/// Stops the engine and drops `capture`. Safe to call more than once.
		func close() {
			let wasOpen: Bool = opLock.withLock {
				lock.withLock {
					capture = nil
					converter = nil
					muted = true
				}
				return stopEngineLocked()
			}
			if wasOpen {
				AudioSessionLink.shared.release(self)
			}
		}

		/// Under `opLock`. Stops and drops the engine. Returns false if there was none.
		@discardableResult
		private func stopEngineLocked() -> Bool {
			#if os(macOS)
			deviceWatch?.cancel()
			deviceWatch = nil
			deviceName = "Auto"
			#endif
			guard let engine else { return false }
			if let configObserver {
				NotificationCenter.default.removeObserver(configObserver)
			}
			configObserver = nil
			engine.inputNode.removeTap(onBus: 0)
			engine.stop()
			self.engine = nil
			return true
		}

		/// An interruption began, or the route changes (`AudioSessionLink`).
		private func pauseEngine() {
			opLock.withLock { engine?.pause() }
		}

		/// A configuration change, the end of an interruption or a route change: the input
		/// format may be new, so install the tap again, then run the engine if not muted.
		private func reconfigure() {
			opLock.withLock {
				#if os(macOS)
				// The named device went away: the engine cannot use it again
				if let watch = deviceWatch, !AudioDevices.isAlive(watch.device) {
					fallBackLocked(lost: watch.device)
					return
				}
				#endif
				guard let engine else { return }
				engine.stop()
				engine.inputNode.removeTap(onBus: 0)
				guard installTap(on: engine) != nil else { return }
				engine.prepare()
				startIfUnmutedLocked(engine)
			}
		}

		/// Under `opLock`.
		private func startIfUnmutedLocked(_ engine: AVAudioEngine) {
			guard !lock.withLock({ muted }) else { return }
			do {
				try engine.start()
				AppLog.app.info("Microphone: engine started again")
			} catch {
				AppLog.app.error("Microphone: failed to restart the engine: \(error.localizedDescription, privacy: .public)")
			}
		}

		#if os(macOS)
		/// The named device went away (`AudioDevices.AliveWatch`, on a global queue).
		private func deviceLost(_ device: AudioDeviceID) {
			opLock.withLock { fallBackLocked(lost: device) }
		}

		/// Under `opLock`. Moves the capture from the lost `device` to the default device with
		/// a new engine; it runs if not muted. Logs once: after this the engine has no named
		/// device to lose. `capture` stays.
		private func fallBackLocked(lost device: AudioDeviceID) {
			guard deviceWatch?.device == device, engine != nil else { return }
			AppLog.app.error("Microphone '\(self.deviceName, privacy: .public)' went away, using the default device")
			stopEngineLocked()
			guard makeEngineLocked(deviceName: ""), let engine else {
				AppLog.app.error("Microphone: no default device after the device went away, the microphone stays off")
				return
			}
			startIfUnmutedLocked(engine)
		}
		#endif
	}
}
