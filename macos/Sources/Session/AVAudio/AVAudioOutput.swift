// The sound out with AVAudioEngine (docs/ipados/A-avaudio.md, step 1; README C5).
// Shared by macOS and iOS: `Backends.makeAudioOutput` uses it on iOS; wave 3 (task W) uses
// it on the Mac.
//
// lib/'s opus decoder calls `push` on its own thread. `push` scales the samples by the
// volume, gives them to `echo` (the microphone's echo reference) and writes them into a
// lock-free ring (`AudioSampleRing`). The render block of an `AVAudioSourceNode` reads the
// ring on the real-time audio thread; an empty ring plays silence. Audio never goes through
// the main actor (contract C8).

import AVFoundation
import Foundation
import Synchronization
#if os(macOS)
import AudioToolbox
import CoreAudio
#endif

extension Session {
	/// Implements `AudioOutputBackend` with AVAudioEngine.
	final class AVAudioOutput: AudioOutputBackend, @unchecked Sendable {
		/// The state of one `open`: the ring and the buffers of both threads.
		final class Stream: @unchecked Sendable {
			let ring: AudioSampleRing
			let channels: Int
			/// The render block drops the backlog above `latencyLimit` bytes down to
			/// `latencyKeep` (the SDL output clears its queue above three buffers).
			let latencyLimit: Int
			let latencyKeep: Int
			/// Render thread only: S16 frames read from the ring, `maxRenderFrames` of them.
			let renderScratch: UnsafeMutableRawPointer
			let maxRenderFrames = 4096
			/// Render thread only: one pointer per output channel.
			let channelPointers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
			/// Counts the backlog drops of the render thread; `push` logs them.
			let trimEvents = Atomic<Int>(0)

			// Producer (opus thread) only
			var pushBuffer: UnsafeMutablePointer<Int16>
			var pushCapacity: Int
			var loggedTrimEvents = 0
			var overflowLogged = false

			init(channels: Int, bufferSize: Int) {
				self.channels = channels
				let frameBytes = channels * MemoryLayout<Int16>.size
				let size = max(bufferSize, frameBytes)
				ring = AudioSampleRing(capacity: size * 8, frameBytes: frameBytes)
				latencyLimit = size * 3
				latencyKeep = size
				renderScratch = .allocate(byteCount: maxRenderFrames * frameBytes, alignment: 16)
				channelPointers = .allocate(capacity: channels)
				pushCapacity = 4096 * channels
				pushBuffer = .allocate(capacity: pushCapacity)
			}

			deinit {
				renderScratch.deallocate()
				channelPointers.deallocate()
				pushBuffer.deallocate()
			}

			/// Producer. Scales `frames` frames into `pushBuffer` and returns its bytes.
			func scale(_ samples: UnsafePointer<Int16>, frames: Int, volume: Int) -> UnsafeRawBufferPointer {
				let count = frames * channels
				if count > pushCapacity {
					pushBuffer.deallocate()
					pushCapacity = count
					pushBuffer = .allocate(capacity: count)
				}
				Session.scaleSamples(samples, count: count, volume: volume, into: pushBuffer)
				return UnsafeRawBufferPointer(start: pushBuffer, count: count * MemoryLayout<Int16>.size)
			}

			/// Producer: `AVAudioOutput.push`. Scales the samples, gives the scaled bytes to
			/// `echo` and writes the same bytes into the ring.
			func push(_ samples: UnsafePointer<Int16>, frames: Int, volume: Int, echo: (UnsafeRawBufferPointer) -> Void) {
				// As the SDL output: no sound and no echo reference at volume 0
				guard frames > 0, volume > 0 else { return }
				let bytes = scale(samples, frames: frames, volume: volume)
				echo(bytes)
				let written = ring.write(bytes)
				if written < bytes.count {
					if !overflowLogged {
						overflowLogged = true
						AppLog.app.warning("Audio output ring overflow, dropping new audio")
					}
				} else {
					overflowLogged = false
				}
				let trims = trimEvents.load(ordering: .relaxed)
				if trims != loggedTrimEvents {
					loggedTrimEvents = trims
					AppLog.app.warning("Audio queue exceeded latency threshold, clearing queued audio")
				}
			}

			/// Render thread. Fills `frames` frames of every buffer of `buffers` (one
			/// non-interleaved float buffer per channel) from the ring. Returns the frames that
			/// came from the ring.
			func render(frames: Int, into buffers: UnsafeMutableAudioBufferListPointer) -> Int {
				if ring.trim(above: latencyLimit, keep: latencyKeep) > 0 {
					trimEvents.add(1, ordering: .relaxed)
				}
				let count = min(buffers.count, channels)
				var done = 0
				var got = 0
				while done < frames {
					let n = min(maxRenderFrames, frames - done)
					for c in 0..<count {
						channelPointers[c] = buffers[c].mData!.assumingMemoryBound(to: Float.self) + done
					}
					got += Session.renderFrames(from: ring, scratch: renderScratch, frames: n,
						channels: UnsafeBufferPointer(start: channelPointers, count: count))
					done += n
				}
				return got
			}
		}

		private let bufferSize: Int
		private let volume: Atomic<Int>

		// Guarded by `opLock`: every engine call (open, close, pause, start). `push` never
		// takes it, so an engine start after a route change cannot stall the opus thread.
		private let opLock = NSLock()

		// Guarded by `lock`: only the references. Never held during an engine call.
		private let lock = NSLock()
		private var engine: AVAudioEngine?
		private var stream: Stream?
		private var configObserver: (any NSObjectProtocol)?

		/// `bufferSize` is the audio buffer setting in bytes; `volume` is 0 to 128.
		init(bufferSize: Int, volume: Int) {
			self.bufferSize = bufferSize > 0 ? bufferSize : Session.defaultAudioBufferSize
			self.volume = Atomic(volume)
		}

		deinit {
			close()
		}

		var isOpen: Bool { lock.withLock { engine != nil } }

		func setVolume(_ volume: Int) {
			self.volume.store(volume, ordering: .relaxed)
		}

		/// The current stream (tests).
		var currentStream: Stream? { lock.withLock { stream } }

		/// Opens the default output (or, on macOS, the device named `deviceName`) for
		/// `channels` channels of S16 at `rate` Hz. Returns the name used ("Auto" for the
		/// default device), or nil on failure. On iOS, `deviceName` is ignored ("Auto" only).
		@discardableResult
		func open(channels: UInt32, rate: UInt32, deviceName: String) -> String? {
			opLock.withLock {
				closeLocked()
				return openLocked(channels: channels, rate: rate, deviceName: deviceName)
			}
		}

		/// Under `opLock`.
		private func openLocked(channels: UInt32, rate: UInt32, deviceName: String) -> String? {
			guard (1...8).contains(channels), rate > 0,
				let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: AVAudioChannelCount(channels)) else {
				AppLog.app.error("AVAudioOutput: unsupported format: \(channels) channels @ \(rate) Hz")
				return nil
			}
			// iOS: the play-and-record session, active while the stream runs
			let link = AudioSessionLink.shared
			guard link.acquire(self, pause: { [weak self] in self?.pauseEngine() },
				resume: { [weak self] in self?.resumeEngine() }) else { return nil }

			let engine = AVAudioEngine()
			var name = "Auto"
			#if os(macOS)
			if !deviceName.isEmpty, deviceName != "Auto" {
				if Self.selectDevice(named: deviceName, input: false, on: engine.outputNode) {
					name = deviceName
				} else {
					AppLog.app.error("Failed to open Audio Output Device '\(deviceName, privacy: .public)', using the default device")
				}
			}
			#endif

			// Without a hardware format (no output device) `connect` raises an exception
			let hardware = engine.outputNode.outputFormat(forBus: 0)
			guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
				AppLog.app.error("AVAudioOutput: no audio output device")
				link.release(self)
				return nil
			}

			let stream = Stream(channels: Int(channels), bufferSize: bufferSize)
			let source = AVAudioSourceNode(format: format) { isSilence, _, frameCount, bufferList in
				let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
				let got = stream.render(frames: Int(frameCount), into: buffers)
				isSilence.pointee = ObjCBool(got == 0)
				return noErr
			}
			engine.attach(source)
			do {
				try engine.connectNode(source, to: engine.mainMixerNode, format: format)
				engine.prepare()
				try engine.start()
			} catch {
				AppLog.app.error("AVAudioOutput: failed to start the engine: \(error.localizedDescription, privacy: .public)")
				link.release(self)
				return nil
			}

			// A route change or a new default device stops the engine: start it again
			let observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
				object: engine, queue: nil) { [weak self] _ in
				self?.restartAfterConfigurationChange()
			}
			lock.withLock {
				self.engine = engine
				self.stream = stream
				configObserver = observer
			}
			AppLog.app.info("Audio Device '\(name, privacy: .public)' opened with \(channels) channels @ \(rate) Hz, buffer size \(self.bufferSize), hardware \(hardware.channelCount) channels @ \(hardware.sampleRate) Hz")
			return name
		}

		/// Stops the engine. Safe to call more than once.
		func close() {
			opLock.withLock { closeLocked() }
		}

		/// Under `opLock`.
		private func closeLocked() {
			let (engine, observer): (AVAudioEngine?, (any NSObjectProtocol)?) = lock.withLock {
				let e = self.engine
				let o = configObserver
				self.engine = nil
				stream = nil
				configObserver = nil
				return (e, o)
			}
			if let observer {
				NotificationCenter.default.removeObserver(observer)
			}
			engine?.stop()
			AudioSessionLink.shared.release(self)
		}

		/// On the opus decoder's thread. Never blocks on the audio thread: the ring is
		/// lock-free and the lock only guards the open state.
		func push(_ samples: UnsafePointer<Int16>, frames: Int, echo: (UnsafeRawBufferPointer) -> Void) {
			guard let stream = lock.withLock({ self.stream }) else { return }
			stream.push(samples, frames: frames, volume: volume.load(ordering: .relaxed), echo: echo)
		}

		/// An interruption began, or the route changes (`AudioSessionLink`).
		private func pauseEngine() {
			opLock.withLock {
				lock.withLock { engine }?.pause()
			}
		}

		/// An interruption ended, or the route changed (`AudioSessionLink`).
		private func resumeEngine() {
			restartAfterConfigurationChange()
		}

		/// `AVAudioEngineConfigurationChange`, on any thread.
		private func restartAfterConfigurationChange() {
			opLock.withLock {
				guard let engine = lock.withLock({ self.engine }), !engine.isRunning else { return }
				do {
					try engine.start()
					AppLog.app.info("AVAudioOutput: engine started again")
				} catch {
					AppLog.app.error("AVAudioOutput: failed to restart the engine: \(error.localizedDescription, privacy: .public)")
				}
			}
		}

		#if os(macOS)
		/// Sets the device of `node` (the engine's output or input node) to the Core Audio
		/// device named `name`. Shared with `AVAudioMicrophoneCapture`.
		static func selectDevice(named name: String, input: Bool, on node: AVAudioIONode) -> Bool {
			guard let device = deviceID(named: name, input: input) else { return false }
			return node.withAudioUnit { unit -> Bool in
				guard let unit else { return false }
				var id = device
				return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
					&id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
			}
		}

		/// The Core Audio output (or input) device with the name `name` (the name that SDL
		/// lists).
		static func deviceID(named name: String, input: Bool) -> AudioDeviceID? {
			let system = AudioObjectID(kAudioObjectSystemObject)
			var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
				mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
			var size: UInt32 = 0
			guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return nil }
			var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
			guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
			for id in ids where hasStreams(id, input: input) && deviceName(id) == name {
				return id
			}
			return nil
		}

		private static func hasStreams(_ id: AudioDeviceID, input: Bool) -> Bool {
			var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
				mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
				mElement: kAudioObjectPropertyElementMain)
			var size: UInt32 = 0
			return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
		}

		private static func deviceName(_ id: AudioDeviceID) -> String? {
			var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
				mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
			var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
			var name: Unmanaged<CFString>?
			let status = withUnsafeMutablePointer(to: &name) {
				AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
			}
			guard status == noErr, let name else { return nil }
			return name.takeRetainedValue() as String
		}
		#endif
	}
}
