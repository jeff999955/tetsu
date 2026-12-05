// The lock-free sample ring of the AVAudioEngine sound out (docs/ipados/TSK-605-avaudio.md).
// Shared by macOS and iOS.
//
// One producer (lib/'s opus decoder thread, `AVAudioOutput.push`) writes interleaved S16
// bytes. One consumer (the render block of the `AVAudioSourceNode`, a real-time thread)
// reads them. The indices are atomics: neither side takes a lock or allocates.
// `Session.ByteRing` needs a lock and allocates on read, so the render thread cannot use it.

import Foundation
import Synchronization

extension Session {
	/// A single-producer, single-consumer byte ring with preallocated storage.
	///
	/// The producer cannot drop the oldest bytes (the consumer owns the read index). When
	/// the ring is full, `write` keeps what fits and drops the rest of the new data. The
	/// consumer drops the backlog itself (`trim(above:keep:)`), as the SDL output clears its
	/// queue when it gets more than three buffers behind.
	final class AudioSampleRing: @unchecked Sendable {
		let capacity: Int
		/// Bytes in one sample frame (2 × channels). Writes, reads and trims keep whole frames.
		let frameBytes: Int
		private let storage: UnsafeMutableRawPointer
		/// Total bytes written (only the producer stores it).
		private let written = Atomic<Int>(0)
		/// Total bytes read or skipped (only the consumer stores it).
		private let consumed = Atomic<Int>(0)

		/// `capacity` is rounded down to whole frames, at least one frame.
		init(capacity: Int, frameBytes: Int) {
			let frame = max(1, frameBytes)
			self.frameBytes = frame
			self.capacity = max(frame, capacity / frame * frame)
			storage = .allocate(byteCount: self.capacity, alignment: 16)
			storage.initializeMemory(as: UInt8.self, repeating: 0, count: self.capacity)
		}

		deinit {
			storage.deallocate()
		}

		/// Bytes that the consumer can read now.
		var fill: Int {
			written.load(ordering: .acquiring) - consumed.load(ordering: .acquiring)
		}

		/// Producer. Appends whole frames of `data` while there is room. Returns the bytes
		/// written; a smaller number than `data.count` means the ring was full.
		@discardableResult
		func write(_ data: UnsafeRawBufferPointer) -> Int {
			guard let src = data.baseAddress, data.count > 0 else { return 0 }
			let w = written.load(ordering: .relaxed)
			let r = consumed.load(ordering: .acquiring)
			let free = capacity - (w - r)
			let size = min(data.count, free) / frameBytes * frameBytes
			guard size > 0 else { return 0 }
			let pos = w % capacity
			let first = min(size, capacity - pos)
			(storage + pos).copyMemory(from: src, byteCount: first)
			if size > first {
				storage.copyMemory(from: src + first, byteCount: size - first)
			}
			written.store(w + size, ordering: .releasing)
			return size
		}

		/// Consumer. Copies up to `count` bytes (whole frames) to `dst`. Returns the bytes read.
		func read(into dst: UnsafeMutableRawPointer, count: Int) -> Int {
			let r = consumed.load(ordering: .relaxed)
			let w = written.load(ordering: .acquiring)
			let size = min(count, w - r) / frameBytes * frameBytes
			guard size > 0 else { return 0 }
			let pos = r % capacity
			let first = min(size, capacity - pos)
			dst.copyMemory(from: storage + pos, byteCount: first)
			if size > first {
				(dst + first).copyMemory(from: storage, byteCount: size - first)
			}
			consumed.store(r + size, ordering: .releasing)
			return size
		}

		/// Consumer. If more than `limit` bytes wait, drops the oldest and keeps the newest
		/// `keep` bytes. Returns the bytes dropped.
		@discardableResult
		func trim(above limit: Int, keep: Int) -> Int {
			let r = consumed.load(ordering: .relaxed)
			let w = written.load(ordering: .acquiring)
			let fill = w - r
			guard fill > limit else { return 0 }
			let drop = max(0, fill - keep) / frameBytes * frameBytes
			guard drop > 0 else { return 0 }
			consumed.store(r + drop, ordering: .releasing)
			return drop
		}
	}

	/// The volume of the sound out, as `SDL_MixAudioFormat` into silence: each sample times
	/// `volume` / 128, truncated toward zero. 128 or more copies the samples. 0 or less gives
	/// silence.
	static func scaleSamples(_ src: UnsafePointer<Int16>, count: Int, volume: Int, into dst: UnsafeMutablePointer<Int16>) {
		if volume >= 128 {
			dst.update(from: src, count: count)
			return
		}
		if volume <= 0 {
			dst.update(repeating: 0, count: count)
			return
		}
		let v = Int32(volume)
		for i in 0..<count {
			dst[i] = Int16(truncatingIfNeeded: Int32(src[i]) * v / 128)
		}
	}

	/// The render step of the sound out: reads up to `frames` interleaved S16 frames from
	/// `ring` (through `scratch`, at least `frames × ring.frameBytes` bytes) and writes them
	/// as non-interleaved floats to `channels` (one pointer per channel). Missing frames are
	/// silence. Returns the frames that came from the ring. No allocation, no lock.
	static func renderFrames(from ring: AudioSampleRing, scratch: UnsafeMutableRawPointer, frames: Int,
		channels: UnsafeBufferPointer<UnsafeMutablePointer<Float>>) -> Int {
		let channelCount = channels.count
		guard channelCount > 0, frames > 0 else { return 0 }
		let got = ring.read(into: scratch, count: frames * ring.frameBytes) / ring.frameBytes
		let ringChannels = ring.frameBytes / MemoryLayout<Int16>.size
		let samples = scratch.assumingMemoryBound(to: Int16.self)
		let scale = Float(1) / 32768
		for c in 0..<channelCount {
			let out = channels[c]
			if c < ringChannels {
				for f in 0..<got {
					out[f] = Float(samples[f * ringChannels + c]) * scale
				}
			} else {
				out.update(repeating: 0, count: got)
			}
			if got < frames {
				(out + got).update(repeating: 0, count: frames - got)
			}
		}
		return got
	}
}
