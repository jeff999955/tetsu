// The Mac relay of Tetsu 1.1.0: the Mac holds the PS5 session (its own pairing) and forwards the
// encoded stream to the iPad without decoding it. The iPad decodes, shows and plays it, and sends
// its controller state back. One TCP connection on port 9310, for example over Tailscale.
//
// Frame on the wire: type (1 byte), payload length (4 bytes, big-endian), payload.

import Foundation
import Network

public enum Relay {
	/// The TCP port of the relay on the Mac.
	public static let port: UInt16 = 9310
	/// "TETS"
	static let magic: UInt32 = 0x5445_5453
	static let version: UInt32 = 1
	/// The largest payload the receiver accepts (a big IDR frame is well under this).
	static let maxPayload = 16 * 1024 * 1024
	/// The send queue size at which the Mac stops forwarding video until the queue drains.
	static let maxPendingVideoBytes = 6 * 1024 * 1024

	enum Message: UInt8, Sendable {
		// Mac to iPad
		/// magic, version, codec, max fps (UInt32 each)
		case hello = 1
		case connected = 2
		/// frames lost (Int32), frame recovered (UInt8), sample
		case video = 3
		/// channels (UInt8), bits (UInt8), rate (UInt32), frame size (UInt32)
		case audioHeader = 4
		/// one Opus packet
		case audioFrame = 5
		/// quit reason (UInt32), message (UTF-8)
		case quit = 6
		/// left (UInt8), right (UInt8)
		case rumble = 7
		/// a status text for the log (UTF-8)
		case status = 8

		// iPad to Mac
		/// magic, version (UInt32 each)
		case start = 101
		/// the raw `ChiakiControllerState` (both ends are arm64 builds of the same lib/)
		case controller = 102
		case requestIDR = 103
		/// sleep (UInt8)
		case stop = 104
		case goHome = 105
	}

	enum ProtocolError: Error, CustomStringConvertible {
		case badFrame
		case badHello
		var description: String {
			switch self {
			case .badFrame: "The relay sent a bad frame"
			case .badHello: "The Mac runs a different Tetsu relay version"
			}
		}
	}

	/// TCP without Nagle, with keepalive: a lost VPN link ends the stream within seconds.
	static func tcpParameters() -> NWParameters {
		let tcp = NWProtocolTCP.Options()
		tcp.noDelay = true
		tcp.enableKeepalive = true
		tcp.keepaliveIdle = 5
		tcp.keepaliveInterval = 2
		tcp.keepaliveCount = 3
		tcp.connectionTimeout = 10
		return NWParameters(tls: nil, tcp: tcp)
	}
}

// MARK: - Payload bytes

extension Relay {
	struct Writer {
		private(set) var data = Data()
		mutating func u8(_ v: UInt8) { data.append(v) }
		mutating func u32(_ v: UInt32) {
			let be = v.bigEndian
			withUnsafeBytes(of: be) { data.append(contentsOf: $0) }
		}
		mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
		mutating func bytes(_ d: Data) { data.append(d) }
		mutating func bytes(_ p: UnsafeRawBufferPointer) { data.append(contentsOf: p) }
		mutating func text(_ s: String) { data.append(Data(s.utf8)) }
	}

	struct Reader {
		private let bytes: [UInt8]
		private(set) var offset = 0
		init(_ data: Data) { bytes = [UInt8](data) }
		var remaining: Int { bytes.count - offset }
		mutating func u8() throws -> UInt8 {
			guard remaining >= 1 else { throw ProtocolError.badFrame }
			defer { offset += 1 }
			return bytes[offset]
		}
		mutating func u32() throws -> UInt32 {
			guard remaining >= 4 else { throw ProtocolError.badFrame }
			defer { offset += 4 }
			return UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
				| UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
		}
		mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }
		mutating func rest() -> Data {
			defer { offset = bytes.count }
			return Data(bytes[offset...])
		}
		mutating func text() -> String { String(decoding: rest(), as: UTF8.self) }
	}
}

// MARK: - One framed TCP connection

extension Relay {
	/// A framed message connection over one `NWConnection`. All handlers run on `queue`.
	/// Set the handlers before `start`.
	final class Link: @unchecked Sendable {
		let connection: NWConnection
		let queue: DispatchQueue
		var onReady: (@Sendable () -> Void)?
		var onMessage: (@Sendable (Message, Data) -> Void)?
		/// Once, when the connection fails, ends or is cancelled.
		var onClose: (@Sendable (Error?) -> Void)?

		private let lock = NSLock()
		private var pending = 0
		private var closed = false

		init(connection: NWConnection, label: String) {
			self.connection = connection
			queue = DispatchQueue(label: label, qos: .userInteractive)
		}

		/// Bytes given to `send` that the network has not taken yet.
		var pendingBytes: Int { lock.withLock { pending } }
		var isClosed: Bool { lock.withLock { closed } }

		func start() {
			connection.stateUpdateHandler = { [weak self] state in
				guard let self else { return }
				switch state {
				case .ready: self.onReady?()
				case .failed(let error): self.finish(error)
				case .cancelled: self.finish(nil)
				case .waiting(let error):
					// No route (VPN down, wrong address): fail now, do not wait for a better path
					self.finish(error)
				default: break
				}
			}
			connection.start(queue: queue)
			receiveHeader()
		}

		func cancel() {
			connection.cancel()
		}

		func send(_ type: Message, _ payload: Data = Data()) {
			guard !isClosed else { return }
			var w = Writer()
			w.u8(type.rawValue)
			w.u32(UInt32(payload.count))
			w.bytes(payload)
			let frame = w.data
			let size = frame.count
			lock.withLock { pending += size }
			connection.send(content: frame, completion: .contentProcessed { [weak self] error in
				guard let self else { return }
				self.lock.withLock { self.pending -= size }
				if let error { self.finish(error) }
			})
		}

		private func finish(_ error: Error?) {
			let first = lock.withLock {
				let was = closed
				closed = true
				return !was
			}
			guard first else { return }
			connection.cancel()
			onClose?(error)
		}

		private func receiveHeader() {
			connection.receive(minimumIncompleteLength: 5, maximumLength: 5) { [weak self] data, _, isComplete, error in
				guard let self else { return }
				if let error { self.finish(error); return }
				guard let data, data.count == 5 else {
					self.finish(isComplete ? nil : ProtocolError.badFrame)
					return
				}
				var r = Reader(data)
				let rawType = (try? r.u8()) ?? 0
				let length = Int((try? r.u32()) ?? 0)
				guard length <= Relay.maxPayload else { self.finish(ProtocolError.badFrame); return }
				if length == 0 {
					self.deliver(rawType, Data())
					self.receiveHeader()
				} else {
					self.receiveBody(rawType, length)
				}
			}
		}

		private func receiveBody(_ rawType: UInt8, _ length: Int) {
			connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, isComplete, error in
				guard let self else { return }
				if let error { self.finish(error); return }
				guard let data, data.count == length else {
					self.finish(isComplete ? nil : ProtocolError.badFrame)
					return
				}
				self.deliver(rawType, data)
				self.receiveHeader()
			}
		}

		private func deliver(_ rawType: UInt8, _ payload: Data) {
			guard !isClosed, let type = Message(rawValue: rawType) else { return }
			onMessage?(type, payload)
		}
	}
}
