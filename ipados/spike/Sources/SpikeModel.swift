// The state of ChiakiSpike.app: one session, polled once per second.
// docs/ipados/S-spike.md, step 5.

import CSpike
import Foundation
import Observation

/// Owns the C session. `spike_session_*` is thread-safe; stop blocks, so it runs off the
/// main actor.
final class SessionHandle: @unchecked Sendable {
	let pointer: OpaquePointer

	init(_ pointer: OpaquePointer) {
		self.pointer = pointer
	}
}

@MainActor
@Observable
final class SpikeModel {
	/// The session stops by itself after this many seconds.
	static let runSeconds = 60

	private(set) var status = "starting"
	private(set) var lines: [String] = []
	private(set) var running = false
	private(set) var stats = SpikeStats()
	private(set) var fps = 0.0

	private var handle: SessionHandle?
	private var poll: Task<Void, Never>?

	func log(_ line: String) {
		lines.append(line)
		if lines.count > 500 {
			lines.removeFirst(lines.count - 500)
		}
		FileHandle.standardError.write(Data("[ChiakiSpike] \(line)\n".utf8))
	}

	func start() {
		guard !running else { return }
		stats = SpikeStats()
		fps = 0
		let host: SpikeHost
		do {
			let loaded = try ProfileReader.load()
			host = loaded.host
			log("profile \(loaded.file): \(host.nickname), MAC \(host.mac.map { String(format: "%02x", $0) }.joined(separator: ":"))")
			log("address \(host.address) (\(host.addressSource))")
		} catch let error as ProfileError {
			if case .noProfile = error {
				status = "no profile"
			} else {
				status = "profile error"
			}
			log(error.description)
			return
		} catch {
			status = "profile error"
			log("\(error)")
			return
		}

		var err = [CChar](repeating: 0, count: 512)
		let pointer = host.registKey.withUnsafeBytes { rk in
			host.morning.withUnsafeBytes { mo in
				spike_session_start(host.address, host.isPS5,
					rk.bindMemory(to: UInt8.self).baseAddress, rk.count,
					mo.bindMemory(to: UInt8.self).baseAddress, mo.count,
					&err, err.count)
			}
		}
		guard let pointer else {
			status = "start failed"
			log(Self.text(err))
			return
		}
		handle = SessionHandle(pointer)
		running = true
		status = "connecting to \(host.address)"
		log("session started; it stops after \(Self.runSeconds) s")
		poll = Task { [weak self] in
			await self?.pollLoop()
		}
	}

	func stop(reason: String) {
		guard running, let handle else { return }
		running = false
		self.handle = nil
		poll?.cancel()
		poll = nil
		drainLog(handle)
		log("stopping: \(reason)")
		status = "stopping"
		Task.detached {
			spike_session_stop(handle.pointer)
			await MainActor.run { [weak self] in
				guard let self else { return }
				self.status = "stopped: \(reason); \(self.stats.frames_decoded) frames decoded"
				self.log(self.status)
			}
		}
	}

	private func pollLoop() async {
		let startTime = ContinuousClock.now
		var lastTime = startTime
		var lastFrames: UInt64 = 0
		var lastReport = -1
		while running, let handle, !Task.isCancelled {
			try? await Task.sleep(for: .seconds(1))
			guard running, !Task.isCancelled else { return }
			var s = SpikeStats()
			spike_session_get_stats(handle.pointer, &s)
			drainLog(handle)
			let now = ContinuousClock.now
			let dt = now - lastTime
			let seconds = Double(dt.components.seconds) + Double(dt.components.attoseconds) / 1e18
			fps = seconds > 0 ? Double(s.frames_decoded - lastFrames) / seconds : 0
			lastTime = now
			lastFrames = s.frames_decoded
			stats = s
			let elapsed = Int((now - startTime).components.seconds)

			if s.connected {
				status = "connected"
			}
			if s.frames_decoded > 0 && elapsed / 5 != lastReport {
				lastReport = elapsed / 5
				log(String(format: "%llu frames decoded, %.1f fps, %ux%u, %@, lost %lld",
					s.frames_decoded, fps, s.width, s.height, codecText(s), s.frames_lost))
			}
			if s.quit {
				stop(reason: "quit: \(Self.text(s.quit_text))")
				return
			}
			if elapsed >= Self.runSeconds {
				stop(reason: "\(Self.runSeconds) s passed")
				return
			}
		}
	}

	private func drainLog(_ handle: SessionHandle) {
		var buf = [CChar](repeating: 0, count: 64 * 1024 + 1)
		let n = spike_session_drain_log(handle.pointer, &buf, buf.count)
		guard n > 0 else { return }
		for line in Self.text(buf).split(separator: "\n") {
			lines.append(String(line))
		}
		if lines.count > 500 {
			lines.removeFirst(lines.count - 500)
		}
	}

	func codecText(_ s: SpikeStats) -> String {
		var text = Self.text(s.codec)
		if s.pixel_format != 0 {
			let f = s.pixel_format
			let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((f >> $0) & 0xff))) }
			text += " (\(String(chars)))"
		}
		return text
	}

	/// A NUL-terminated C buffer as a String.
	static func text(_ buf: [CChar]) -> String {
		String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
	}

	/// A fixed-size C char array as a String.
	static func text<T>(_ tuple: T) -> String {
		withUnsafeBytes(of: tuple) { raw in
			String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
		}
	}
}
