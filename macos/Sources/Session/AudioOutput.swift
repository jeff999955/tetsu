// The audio ring buffer of the sound out and the microphone (gui/src/streamsession.cpp).
//
// The sound out itself is an `AudioOutputBackend` (Core/Contracts.swift), made by
// `Backends.makeAudioOutput`: `Session.SDLAudioOutput` on macOS
// (Platform/macOS/Session/SDLAudioOutput.swift), `Session.AVAudioOutput` on iOS.

import Foundation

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
}
