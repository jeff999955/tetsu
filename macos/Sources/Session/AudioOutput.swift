// Audio out: the port of InitAudio, PushAudioFrame, the ring buffer and the drain thread
// (gui/src/streamsession.cpp:1036-1100, 1548-1770). SDL2 audio (open decision 2).
//
// The opus decoder of lib/ calls `push` on its own thread. The samples go into the ring
// buffer and the drain thread moves them to the SDL audio queue. Audio never goes through
// the main actor (contract C6). Session never inits or pumps SDL (contract C7).

import Foundation
import CChiaki

extension Session {
	/// A byte ring buffer with the overflow rule of the Qt app: on overflow the oldest bytes
	/// go; data larger than the whole buffer keeps only its newest bytes. Not thread-safe:
	/// the owner guards it with a lock.
	struct ByteRing {
		private(set) var storage: [UInt8] = []
		private(set) var readPos = 0
		private(set) var writePos = 0
		private(set) var fill = 0

		var capacity: Int { storage.count }
		var isEmpty: Bool { fill == 0 }

		init(capacity: Int = 0) {
			storage = [UInt8](repeating: 0, count: max(0, capacity))
		}

		/// Empties the buffer and keeps the capacity.
		mutating func clear() {
			readPos = 0
			writePos = 0
			fill = 0
		}

		/// Appends `data`. Returns true if old bytes (or the oldest part of `data`) were dropped.
		@discardableResult
		mutating func write(_ data: UnsafeRawBufferPointer) -> Bool {
			let cap = capacity
			guard cap > 0, data.count > 0, let base = data.baseAddress else { return false }
			var src = base
			var size = data.count
			var dropped = false
			if size >= cap {
				dropped = size > cap || fill > 0
				src += size - cap
				size = cap
				clear()
			} else if size > cap - fill {
				let drop = size - (cap - fill)
				readPos = (readPos + drop) % cap
				fill -= drop
				dropped = true
			}
			let first = min(size, cap - writePos)
			storage.withUnsafeMutableBytes { dst in
				dst.baseAddress!.advanced(by: writePos).copyMemory(from: src, byteCount: first)
				if size > first {
					dst.baseAddress!.copyMemory(from: src + first, byteCount: size - first)
				}
			}
			writePos = (writePos + size) % cap
			fill += size
			return dropped
		}

		mutating func write(_ bytes: [UInt8]) -> Bool {
			bytes.withUnsafeBytes { write($0) }
		}

		/// Takes up to `max` bytes from the front, in one contiguous piece (as the Qt drain
		/// does). Call again for the rest.
		mutating func readChunk(max: Int) -> [UInt8] {
			let cap = capacity
			guard fill > 0, max > 0 else { return [] }
			let size = Swift.min(fill, Swift.min(max, cap - readPos))
			let chunk = Array(storage[readPos..<(readPos + size)])
			readPos = (readPos + size) % cap
			fill -= size
			return chunk
		}
	}

	/// The SDL audio output of one run.
	final class AudioOutput: @unchecked Sendable {
		private let lock = NSLock()
		private let drainCondition = NSCondition()
		private let log: ChiakiLogBridge

		// Guarded by `lock`
		private var device: SDL_AudioDeviceID = 0
		private var sampleSize = 4
		private var bufferSize: Int
		private var volume: Int
		private var ring = ByteRing()
		private var overflowLogged = false

		// Guarded by `drainCondition`
		private var drainRunning = false
		private var drainRequested = false
		private var drainThread: Thread?

		init(bufferSize: Int, volume: Int, log: ChiakiLogBridge) {
			self.bufferSize = bufferSize
			self.volume = volume
			self.log = log
		}

		var isOpen: Bool { lock.withLock { device != 0 } }

		func setVolume(_ volume: Int) {
			lock.withLock { self.volume = volume }
		}

		/// `InitAudio`: opens the SDL output device for the stream's format. `deviceName` empty
		/// means the default device. Returns the name used ("Auto" for the default), or nil.
		@discardableResult
		func open(channels: UInt32, rate: UInt32, deviceName: String) -> String? {
			stopDrainThread()
			closeDevice()

			let size = lock.withLock { bufferSize }
			var spec = SDL_AudioSpec()
			spec.freq = Int32(rate)
			spec.channels = UInt8(truncatingIfNeeded: channels)
			spec.format = SDL_AudioFormat(AUDIO_S16SYS)
			let sampleSize = MemoryLayout<Int16>.size * Int(channels)
			spec.samples = UInt16(truncatingIfNeeded: size / max(1, sampleSize))

			var obtained = SDL_AudioSpec()
			var name = deviceName
			var dev = Self.openDevice(name, &spec, &obtained)
			if dev == 0 {
				Self.logError("Failed to open Audio Output Device '\(name)': \(String(cString: SDL_GetError()))")
				if name.isEmpty { return nil }
				name = ""
				dev = Self.openDevice(nil, &spec, &obtained)
				if dev == 0 {
					Self.logError("Failed to open default Audio Output Device: \(String(cString: SDL_GetError()))")
					return nil
				}
			}
			if name.isEmpty { name = "Auto" }
			if obtained.format != spec.format || obtained.channels != spec.channels || obtained.freq != spec.freq {
				AppLog.app.warning("Audio output '\(name, privacy: .public)' opened with a converted format: \(obtained.channels) channels @ \(obtained.freq) Hz (requested \(spec.channels) channels @ \(spec.freq) Hz)")
			}
			lock.withLock {
				device = dev
				self.sampleSize = sampleSize
				ring = ByteRing(capacity: size * 8)
				overflowLogged = false
			}
			SDL_PauseAudioDevice(dev, 0)
			startDrainThread()
			AppLog.app.info("Audio Device '\(name, privacy: .public)' opened with \(obtained.channels) channels @ \(obtained.freq) Hz, buffer size \(obtained.size)")
			return name
		}

		private static func openDevice(_ name: String?, _ spec: inout SDL_AudioSpec, _ obtained: inout SDL_AudioSpec) -> SDL_AudioDeviceID {
			if let name, !name.isEmpty {
				return name.withCString { SDL_OpenAudioDevice($0, 0, &spec, &obtained, 0) }
			}
			return SDL_OpenAudioDevice(nil, 0, &spec, &obtained, 0)
		}

		private static func logError(_ text: String) {
			AppLog.app.error("\(text, privacy: .public)")
		}

		/// Stops the drain thread and closes the device. Safe to call more than once.
		func close() {
			stopDrainThread()
			closeDevice()
		}

		private func closeDevice() {
			let dev: SDL_AudioDeviceID = lock.withLock {
				let d = device
				device = 0
				ring.clear()
				overflowLogged = false
				return d
			}
			if dev != 0 {
				SDL_CloseAudioDevice(dev)
			}
		}

		/// `PushAudioFrame`: on the opus decoder's thread. `frames` is the number of sample
		/// frames (one sample for each channel). `echo` gets the volume-adjusted bytes (the
		/// echo reference of the microphone).
		func push(_ samples: UnsafePointer<Int16>, frames: Int, echo: (UnsafeRawBufferPointer) -> Void) {
			let (dev, volume, sampleSize, bufferSize) = lock.withLock { (device, self.volume, self.sampleSize, self.bufferSize) }
			guard dev != 0, volume > 0 else { return }
			let byteCount = frames * sampleSize
			guard byteCount > 0 else { return }

			// If the SDL queue runs away, drop the stale backlog and resume from the latest frame.
			if Int(SDL_GetQueuedAudioSize(dev)) > 3 * bufferSize {
				AppLog.app.warning("Audio queue exceeded latency threshold, clearing queued audio")
				SDL_ClearQueuedAudio(dev)
				lock.withLock {
					ring.clear()
					overflowLogged = false
				}
			}

			var buf = [UInt8](repeating: 0, count: byteCount)
			buf.withUnsafeMutableBytes { dst in
				let src = UnsafeRawPointer(samples)
				if volume < Int(SDL_MIX_MAXVOLUME) {
					SDL_MixAudioFormat(dst.baseAddress!.assumingMemoryBound(to: UInt8.self),
						src.assumingMemoryBound(to: UInt8.self), SDL_AudioFormat(AUDIO_S16SYS), UInt32(byteCount), Int32(volume))
				} else {
					dst.baseAddress!.copyMemory(from: src, byteCount: byteCount)
				}
			}
			buf.withUnsafeBytes { echo($0) }
			queue(buf)
		}

		/// `QueueAudioOutData`.
		private func queue(_ data: [UInt8]) {
			let logOverflow: Bool = lock.withLock {
				guard ring.capacity > 0 else { return false }
				let dropped = ring.write(data)
				if dropped && !overflowLogged {
					overflowLogged = true
					return true
				}
				return false
			}
			if logOverflow {
				AppLog.app.warning("Audio output ring overflow, dropping stale queued audio")
			}
			drainCondition.lock()
			drainRequested = true
			drainCondition.signal()
			drainCondition.unlock()
		}

		/// `DrainAudioOutRingBuffer`: moves ring data to the SDL queue up to two buffer sizes.
		private func drainOnce() {
			while true {
				let (dev, bufferSize) = lock.withLock { (device, self.bufferSize) }
				guard dev != 0 else { return }
				let target = bufferSize * 2
				if Int(SDL_GetQueuedAudioSize(dev)) > 3 * bufferSize {
					AppLog.app.warning("Audio queue exceeded latency threshold, clearing queued audio")
					SDL_ClearQueuedAudio(dev)
					lock.withLock {
						ring.clear()
						overflowLogged = false
					}
				}
				let queued = Int(SDL_GetQueuedAudioSize(dev))
				if queued >= target { return }
				let chunk: [UInt8] = lock.withLock {
					if ring.isEmpty {
						overflowLogged = false
						return []
					}
					return ring.readChunk(max: target - queued)
				}
				if chunk.isEmpty { return }
				let ok = chunk.withUnsafeBytes { SDL_QueueAudio(dev, $0.baseAddress, UInt32($0.count)) }
				if ok < 0 {
					AppLog.app.error("Failed to queue audio frame: \(String(cString: SDL_GetError()), privacy: .public)")
					SDL_ClearQueuedAudio(dev)
					return
				}
			}
		}

		private var hasPendingAudio: Bool {
			lock.withLock { device != 0 && !ring.isEmpty }
		}

		// MARK: Drain thread (AudioOutDrainThreadMain)

		private func startDrainThread() {
			drainCondition.lock()
			defer { drainCondition.unlock() }
			guard !drainRunning else { return }
			drainRunning = true
			drainRequested = false
			let thread = Thread { [self] in drainThreadMain() }
			thread.name = "Chiaki Audio Out"
			thread.qualityOfService = .userInteractive
			drainThread = thread
			thread.start()
		}

		private func stopDrainThread() {
			drainCondition.lock()
			guard drainRunning else {
				drainCondition.unlock()
				return
			}
			drainRunning = false
			drainRequested = true
			let thread = drainThread
			drainThread = nil
			drainCondition.broadcast()
			drainCondition.unlock()
			// Wait for the thread to leave its loop
			while let thread, !thread.isFinished {
				usleep(500)
			}
		}

		private func drainThreadMain() {
			drainCondition.lock()
			while drainRunning {
				while drainRunning && !drainRequested {
					drainCondition.wait()
				}
				if !drainRunning { break }
				drainRequested = false
				drainCondition.unlock()

				while true {
					drainOnce()
					if !hasPendingAudio { break }
					drainCondition.lock()
					if !drainRunning {
						drainCondition.unlock()
						return
					}
					_ = drainCondition.wait(until: Date(timeIntervalSinceNow: 0.004))
					if !drainRunning {
						drainCondition.unlock()
						return
					}
					drainRequested = false
					drainCondition.unlock()
				}
				drainCondition.lock()
			}
			drainCondition.unlock()
		}
	}
}
