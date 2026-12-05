// The haptic sound path on iOS (task TSK-613, docs/ipados/README.md CON-605). On USB, iPadOS routes
// the stream sound to the DualSense's 4-channel audio device. The iOS `AVAudioOutput` then
// opens 4 channels and marks this bus active. `GameControllerFeedback.haptics(_:)` (lib/
// thread) converts the PS5's haptic stream (`HapticAudioConverter`) and writes it here; the
// output's render block (audio thread) reads it into channels 3 and 4.
//
// Shared by macOS and iOS, but only the iOS output activates it: on the Mac it stays
// inactive and `MacControllerFeedback` plays the haptics through Core Audio (task TSK-610).

import Foundation
import os

extension Input {
	/// A small lock-protected ring of stereo 48 kHz haptic frames (channels 3 and 4).
	///
	/// - The writer (lib/ thread) holds the lock only to copy frames in: the conversion
	///   runs outside the lock. A full ring drops its oldest frames: the newest win.
	/// - The reader (audio thread) never waits: if the lock is busy, that render gets
	///   silence. Before it reads, it drops the backlog so that at most `latencyFrames`
	///   (10 ms) stay queued after the frames it takes.
	/// - No allocation under the lock and none on the audio thread.
	final class HapticAudioBus: @unchecked Sendable {
		/// The bus of the iOS output and the iOS feedback sink.
		static let shared = HapticAudioBus()

		/// Posted (on any thread) when `isActive` changes.
		static let activeChanged = Notification.Name("com.chiaki.HapticAudioBus.activeChanged")

		static let rate = HapticAudioConverter.outputRate
		/// 10 ms at 48 kHz: the backlog kept after one read.
		static let latencyFrames = rate / 100
		/// 100 ms: room for a network burst before the writer drops old frames.
		static let capacityFrames = rate / 10
		/// The tone of the console's rumble on channels 3 and 4.
		static let rumbleFrequency: Double = 100
		/// The amplitude of a full rumble (255), a fraction of full scale.
		static let rumbleMaxAmplitude: Float = 0.5

		private let lock = OSAllocatedUnfairLock()
		private let capacity: Int
		private let latency: Int
		// Guarded by `lock`:
		/// Stereo frames, interleaved (left = channel 3, right = channel 4).
		private let ring: UnsafeMutablePointer<Int16>
		private var head = 0
		private var count = 0
		private var active = false
		private var resetConverter = false
		private var rumbleLeft: Float = 0
		private var rumbleRight: Float = 0
		/// Counts the frames dropped by a full ring or the latency limit.
		private var dropped = 0
		/// Counts the frames written by `push` (the evidence log, task TSK-613 step 5).
		private var written = 0
		// Writer only:
		private var converter = HapticAudioConverter()
		// Reader only:
		private var rumblePhase: Double = 0

		init(capacityFrames: Int = HapticAudioBus.capacityFrames, latencyFrames: Int = HapticAudioBus.latencyFrames) {
			capacity = max(capacityFrames, 1)
			latency = max(latencyFrames, 0)
			ring = .allocate(capacity: capacity * 2)
			ring.initialize(repeating: 0, count: capacity * 2)
		}

		deinit {
			ring.deallocate()
		}

		/// True while an output plays the haptic sound.
		var isActive: Bool { lock.withLockUnchecked { active } }

		/// Frames queued (tests).
		var queuedFrames: Int { lock.withLockUnchecked { count } }

		/// Frames dropped so far by a full ring or the latency limit (tests).
		var droppedFrames: Int { lock.withLockUnchecked { dropped } }

		/// Frames written so far by `push` (tests and the evidence log).
		var writtenFrames: Int { lock.withLockUnchecked { written } }

		/// The output starts (true) or stops (false) playing the haptic sound. Clears the
		/// ring and the rumble. Posts `activeChanged` if the value changes.
		func setActive(_ value: Bool) {
			let changed: Bool = lock.withLockUnchecked {
				let changed = active != value
				active = value
				head = 0
				count = 0
				resetConverter = true
				rumbleLeft = 0
				rumbleRight = 0
				return changed
			}
			if changed {
				NotificationCenter.default.post(name: Self.activeChanged, object: self)
			}
		}

		/// Writer (lib/ thread): one haptics packet, stereo S16 at 3 kHz. `scale` is the
		/// haptic override. Drops the packet while the bus is inactive.
		func push(_ samples: UnsafeBufferPointer<Int16>, scale: Double) {
			let (isActive, reset): (Bool, Bool) = lock.withLockUnchecked {
				let r = resetConverter
				resetConverter = false
				return (active, r)
			}
			guard isActive else { return }
			if reset { converter.reset() }
			let quad = converter.convert(samples, scale: scale)
			let channels = HapticAudioConverter.outputChannels
			quad.withUnsafeBufferPointer { q in
				lock.withLockUnchecked {
					guard active else { return }
					let frames = q.count / channels
					for f in 0..<frames {
						if count == capacity {
							head = (head + 1) % capacity
							count -= 1
							dropped += 1
						}
						let at = (head + count) % capacity
						ring[2 * at] = q[f * channels + 2]
						ring[2 * at + 1] = q[f * channels + 3]
						count += 1
					}
					written += frames
				}
			}
		}

		/// The console's rumble (0...255 per motor), as a tone on channels 3 and 4.
		func setRumble(left: UInt8, right: UInt8) {
			lock.withLockUnchecked {
				guard active else { return }
				rumbleLeft = Float(left) / 255
				rumbleRight = Float(right) / 255
			}
		}

		/// Reader (audio thread): writes `frames` frames to `ch3` and `ch4` (floats). The
		/// haptic frames go first, silence after them, then the rumble tone is added. Never
		/// waits for the lock: a busy lock gives silence. Returns true if the output is not
		/// silent.
		func read(ch3: UnsafeMutablePointer<Float>, ch4: UnsafeMutablePointer<Float>, frames: Int) -> Bool {
			readCounted(ch3: ch3, ch4: ch4, frames: frames).sound
		}

		/// As `read`, and also returns the haptic frames that came from the ring.
		func readCounted(ch3: UnsafeMutablePointer<Float>, ch4: UnsafeMutablePointer<Float>, frames: Int) -> (sound: Bool, frames: Int) {
			var got = 0
			var left: Float = 0, right: Float = 0
			let locked: Bool? = lock.withLockIfAvailableUnchecked {
				guard active else { return false }
				// Keep at most `latency` frames after this read: the newest win
				if count > frames + latency {
					let drop = count - frames - latency
					head = (head + drop) % capacity
					count -= drop
					dropped += drop
				}
				got = min(frames, count)
				for i in 0..<got {
					let at = (head + i) % capacity
					ch3[i] = Float(ring[2 * at]) / 32768
					ch4[i] = Float(ring[2 * at + 1]) / 32768
				}
				head = (head + got) % capacity
				count -= got
				left = rumbleLeft
				right = rumbleRight
				return true
			}
			for i in got..<frames {
				ch3[i] = 0
				ch4[i] = 0
			}
			guard locked == true else { return (false, 0) }
			let rumble = Self.addRumble(ch3: ch3, ch4: ch4, frames: frames, left: left, right: right, phase: &rumblePhase)
			return (got > 0 || rumble, got)
		}

		/// Adds the rumble tone (pure, tested): a `rumbleFrequency` sine at 48 kHz, amplitude
		/// `level × rumbleMaxAmplitude` per channel, clamped to -1...1. Returns false (and
		/// changes nothing) if both levels are 0.
		static func addRumble(ch3: UnsafeMutablePointer<Float>, ch4: UnsafeMutablePointer<Float>, frames: Int,
			left: Float, right: Float, phase: inout Double) -> Bool {
			guard left > 0 || right > 0 else {
				phase = 0
				return false
			}
			let step = 2 * Double.pi * rumbleFrequency / Double(rate)
			let a3 = min(max(left, 0), 1) * rumbleMaxAmplitude
			let a4 = min(max(right, 0), 1) * rumbleMaxAmplitude
			for i in 0..<frames {
				let s = Float(sin(phase))
				ch3[i] = max(-1, min(1, ch3[i] + a3 * s))
				ch4[i] = max(-1, min(1, ch4[i] + a4 * s))
				phase += step
				if phase > 2 * Double.pi { phase -= 2 * Double.pi }
			}
			return true
		}
	}
}
