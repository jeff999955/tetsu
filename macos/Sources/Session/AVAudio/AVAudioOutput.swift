// The sound out with AVAudioEngine (docs/ipados/TSK-605-avaudio.md, step 1; README CON-605).
// Shared by macOS and iOS: `Backends.makeAudioOutput` uses it on iOS; wave 3 uses
// it on the Mac.
//
// lib/'s opus decoder calls `push` on its own thread. `push` scales the samples by the
// volume, gives them to `echo` (the microphone's echo reference) and writes them into a
// lock-free ring (`AudioSampleRing`). The render block of an `AVAudioSourceNode` reads the
// ring on the real-time audio thread; an empty ring plays silence. Audio never goes through
// the main actor (contract CON-608).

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
			/// Render thread only (set before the engine starts): the haptic audio probe tone,
			/// every 10 s (`CHIAKI_HAPTIC_AUDIO_PROBE=1`, iOS).
			var probeTone: HapticProbeTone?
			/// Set before the engine starts (iOS): the haptic frames for channels 3 and 4.
			var hapticBus: Input.HapticAudioBus?
			/// The evidence of the haptic sound (task TSK-613 step 5). The render thread adds;
			/// the monitor takes and resets. Peaks are `Float` bit patterns.
			let hapticPeak3 = Atomic<UInt32>(0)
			let hapticPeak4 = Atomic<UInt32>(0)
			let hapticBusReads = Atomic<Int>(0)
			let hapticBusFrames = Atomic<Int>(0)
			/// Monitor lines logged in this stream.
			let hapticMonitorLines = Atomic<Int>(0)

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

			/// The monitor (not the render thread): one evidence line for the time since the
			/// last call, then the counters restart.
			func takeHapticEvidence(busWritten: Int) -> String {
				let p3 = Float(bitPattern: hapticPeak3.exchange(0, ordering: .relaxed))
				let p4 = Float(bitPattern: hapticPeak4.exchange(0, ordering: .relaxed))
				let reads = hapticBusReads.exchange(0, ordering: .relaxed)
				let frames = hapticBusFrames.exchange(0, ordering: .relaxed)
				return String(format: "Haptic sound: ch3/ch4 peak %.3f/%.3f, bus reads %d, bus frames %d, bus frames written %d",
					p3, p4, reads, frames, busWritten)
			}

			/// Render thread, iOS haptic sound only (task TSK-613). Fills `frames` frames of output
			/// channels 3 and 4: the haptic bus (or silence), plus the probe tone. The volume
			/// does not scale them. Returns true if they are not silent.
			func renderHaptics(frames: Int, ch3: UnsafeMutablePointer<Float>, ch4: UnsafeMutablePointer<Float>) -> Bool {
				var sound = false
				if let hapticBus {
					let (busSound, busFrames) = hapticBus.readCounted(ch3: ch3, ch4: ch4, frames: frames)
					sound = busSound
					hapticBusReads.add(1, ordering: .relaxed)
					hapticBusFrames.add(busFrames, ordering: .relaxed)
				} else {
					ch3.update(repeating: 0, count: frames)
					ch4.update(repeating: 0, count: frames)
				}
				if var tone = probeTone {
					if tone.add(to: ch3, ch4, frames: frames) > 0 { sound = true }
					probeTone = tone
				}
				// Peaks of what goes to channels 3 and 4 (no lock, no allocation)
				var p3: Float = 0, p4: Float = 0
				for i in 0..<frames {
					p3 = max(p3, abs(ch3[i]))
					p4 = max(p4, abs(ch4[i]))
				}
				if p3 > Float(bitPattern: hapticPeak3.load(ordering: .relaxed)) { hapticPeak3.store(p3.bitPattern, ordering: .relaxed) }
				if p4 > Float(bitPattern: hapticPeak4.load(ordering: .relaxed)) { hapticPeak4.store(p4.bitPattern, ordering: .relaxed) }
				return sound
			}
		}

		private let bufferSize: Int
		private let volume: Atomic<Int>

		// Guarded by `opLock`: every engine call (open, close, pause, start). `push` never
		// takes it, so an engine start after a route change cannot stall the opus thread.
		private let opLock = NSLock()
		private var format: AVAudioFormat?
		#if os(macOS)
		/// The device that the running engine uses: "Auto" (the default device) or a name.
		private var deviceName = "Auto"
		/// Watches the named device: if it goes away, the output moves to the default device.
		private var deviceWatch: AudioDevices.AliveWatch?
		#endif
		#if os(iOS)
		/// The running engine plays 4 channels: the haptics on channels 3 and 4 (task TSK-613).
		private var hapticSound = false
		/// The output port names when the running engine was made.
		private var enginePorts: [String] = []
		/// Logs the haptic sound evidence every 2 s, at most 10 lines per stream.
		private var hapticMonitor: (any DispatchSourceTimer)?
		#endif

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
		/// default device), or nil on failure. On macOS an empty, "Auto" or unknown name gives
		/// the default device, as SDL did. On iOS, `deviceName` is ignored ("Auto" only).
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

			self.format = format
			let stream = Stream(channels: Int(channels), bufferSize: bufferSize)
			#if os(iOS)
			if Self.hapticProbe {
				stream.probeTone = HapticProbeTone(rate: format.sampleRate)
			}
			stream.hapticBus = Input.HapticAudioBus.shared
			#endif
			guard let name = startEngineLocked(format: format, stream: stream, deviceName: deviceName) else {
				link.release(self)
				return nil
			}
			return name
		}

		/// Under `opLock`. Makes and starts an engine that plays `stream` on the device named
		/// `deviceName` (macOS) or on the default device. Returns the name used, or nil.
		private func startEngineLocked(format: AVAudioFormat, stream: Stream, deviceName: String) -> String? {
			let engine = AVAudioEngine()
			var name = "Auto"
			#if os(macOS)
			// Set the device before the first use of the output format or the mixer. Only a
			// named device is set: an engine without a set device follows the system default.
			var device: AudioDeviceID?
			let selection = AudioDevices.resolve(deviceName, input: false)
			if !selection.isDefault {
				guard Self.setDevice(selection.id, on: engine.outputNode) else {
					AppLog.app.error("Failed to open Audio Output Device '\(deviceName, privacy: .public)', using the default device")
					return startEngineLocked(format: format, stream: stream, deviceName: "")
				}
				name = selection.name
				device = selection.id
			}
			#endif

			#if os(iOS)
			// The DualSense on USB: ask for its 4 channels before the first use of the format
			let session = AVAudioSession.sharedInstance()
			let ports = session.currentRoute.outputs.map(\.portName)
			if Self.wantsQuad(ports: ports, session: session) {
				do {
					try session.setPreferredOutputNumberOfChannels(HapticSoundRoute.channels)
				} catch {
					AppLog.app.error("Haptic sound: 4 output channels refused: \(error.localizedDescription, privacy: .public)")
				}
			}
			#endif

			// Without a hardware format (no output device) `connect` raises an exception
			let hardware = engine.outputNode.outputFormat(forBus: 0)
			guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
				AppLog.app.error("AVAudioOutput: no audio output device")
				return nil
			}

			#if os(iOS)
			let quad = Self.usesQuad(ports: ports, session: session, hardware: hardware, format: format)
			Self.logRoute(session, hardware: hardware, quad: quad)
			let sourceFormat = quad ? Self.quadFormat(rate: format.sampleRate) : format
			#else
			let sourceFormat = format
			#endif
			let source = AVAudioSourceNode(format: sourceFormat) { isSilence, _, frameCount, bufferList in
				let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
				let got = stream.render(frames: Int(frameCount), into: buffers)
				#if os(iOS)
				// Channels 3 and 4: the haptics (render buffers are not cleared for us)
				if buffers.count >= HapticSoundRoute.channels, let ch3 = buffers[2].mData, let ch4 = buffers[3].mData {
					let haptics = stream.renderHaptics(frames: Int(frameCount),
						ch3: ch3.assumingMemoryBound(to: Float.self), ch4: ch4.assumingMemoryBound(to: Float.self))
					isSilence.pointee = ObjCBool(got == 0 && !haptics)
					return noErr
				}
				#endif
				isSilence.pointee = ObjCBool(got == 0)
				return noErr
			}
			engine.attach(source)
			do {
				#if os(iOS)
				if quad {
					// No mixer: the source goes straight to the output unit, so channels 3
					// and 4 stay channels 3 and 4 (the owner felt nothing through the mixer,
					// task TSK-613 step 5). The mixer applied no volume: `push` scales the sound.
					// Do not touch `mainMixerNode` here: that connects it to the output.
					try Self.connect(engine, source, to: engine.outputNode, format: sourceFormat)
					Self.setIdentityChannelMap(engine.outputNode)
				} else {
					try Self.connect(engine, source, to: engine.mainMixerNode, format: format)
				}
				#else
				try Self.connect(engine, source, to: engine.mainMixerNode, format: format)
				#endif
				engine.prepare()
				try engine.start()
			} catch {
				AppLog.app.error("AVAudioOutput: failed to start the engine: \(error.localizedDescription, privacy: .public)")
				#if os(macOS)
				if device != nil {
					AppLog.app.error("Failed to open Audio Output Device '\(deviceName, privacy: .public)', using the default device")
					return startEngineLocked(format: format, stream: stream, deviceName: "")
				}
				#endif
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
			#if os(iOS)
			hapticSound = quad
			enginePorts = ports
			if quad {
				Input.HapticAudioBus.shared.setActive(true)
				let node = engine.outputNode
				AppLog.app.info("Haptic sound: output node input \(Self.describe(node.inputFormat(forBus: 0)), privacy: .public), output \(Self.describe(node.outputFormat(forBus: 0)), privacy: .public)")
				hapticMonitor = Self.startHapticMonitor(stream: stream)
			}
			#endif
			#if os(macOS)
			self.deviceName = name
			if let device {
				deviceWatch = AudioDevices.AliveWatch(device: device) { [weak self] in
					self?.deviceLost(device)
				}
			}
			#endif
			AppLog.app.info("Audio Device '\(name, privacy: .public)' opened with \(format.channelCount) channels @ \(format.sampleRate) Hz, buffer size \(self.bufferSize), hardware \(hardware.channelCount) channels @ \(hardware.sampleRate) Hz")
			return name
		}

		/// Stops the engine. Safe to call more than once.
		func close() {
			opLock.withLock { closeLocked() }
		}

		/// Under `opLock`.
		private func closeLocked() {
			stopEngineLocked()
			format = nil
			AudioSessionLink.shared.release(self)
		}

		/// Under `opLock`. Stops and drops the engine and the stream; `push` stops writing.
		private func stopEngineLocked() {
			#if os(macOS)
			deviceWatch?.cancel()
			deviceWatch = nil
			deviceName = "Auto"
			#endif
			#if os(iOS)
			if hapticSound {
				Input.HapticAudioBus.shared.setActive(false)
			}
			hapticMonitor?.cancel()
			hapticMonitor = nil
			hapticSound = false
			#endif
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
				#if os(macOS)
				// The named device went away: the engine cannot start on it again
				if let watch = deviceWatch, !AudioDevices.isAlive(watch.device) {
					fallBackLocked(lost: watch.device)
					return
				}
				// The default device changed (for example AirPods to the speakers), or its format
				// did (AirPods in a call): the old engine starts again but plays nothing, so make
				// a new engine on the default device
				if deviceWatch == nil {
					followDefaultLocked()
					return
				}
				#endif
				#if os(iOS)
				// The DualSense came or went: make the engine again with 2 or 4 channels
				if rebuildForRouteLocked() { return }
				#endif
				guard let engine = lock.withLock({ self.engine }), !engine.isRunning else { return }
				do {
					try engine.start()
					AppLog.app.info("AVAudioOutput: engine started again")
				} catch {
					AppLog.app.error("AVAudioOutput: failed to restart the engine: \(error.localizedDescription, privacy: .public)")
				}
			}
		}

		#if os(iOS)
		/// `CHIAKI_HAPTIC_AUDIO_PROBE=1`: log the route and play the probe tone (task TSK-613).
		static let hapticProbe = ProcessInfo.processInfo.environment["CHIAKI_HAPTIC_AUDIO_PROBE"] == "1"

		/// The route is the DualSense with 4 channels: ask for them.
		static func wantsQuad(ports: [String], session: AVAudioSession) -> Bool {
			HapticSoundRoute.enabled && HapticSoundRoute.wantsHapticSound(portNames: ports,
				maximumOutputChannels: session.maximumOutputNumberOfChannels)
		}

		/// The output opens with 4 channels and plays the haptic sound.
		static func usesQuad(ports: [String], session: AVAudioSession, hardware: AVAudioFormat, format: AVAudioFormat) -> Bool {
			HapticSoundRoute.enabled && HapticSoundRoute.usesHapticSound(portNames: ports,
				maximumOutputChannels: session.maximumOutputNumberOfChannels,
				hardwareChannels: Int(hardware.channelCount), streamRate: format.sampleRate)
		}

		/// Under `opLock`, after a route or configuration change. If the output ports changed
		/// and the haptic sound must start or stop, makes a new engine for the same stream
		/// (2 or 4 channels). Returns true if it did. Same ports: nothing, so a route that
		/// refuses 4 channels does not loop.
		private func rebuildForRouteLocked() -> Bool {
			guard let format, let stream = lock.withLock({ self.stream }) else { return false }
			let session = AVAudioSession.sharedInstance()
			let ports = session.currentRoute.outputs.map(\.portName)
			let wants = Self.wantsQuad(ports: ports, session: session)
			guard wants != hapticSound, ports != enginePorts else { return false }
			let wasOn = hapticSound
			if wasOn {
				AppLog.app.warning("Haptic sound off: the route changed to [\(ports.joined(separator: ", "), privacy: .public)], the output falls back to 2 channels")
			} else {
				AppLog.app.info("Haptic sound: the route changed to [\(ports.joined(separator: ", "), privacy: .public)], trying 4 channels")
			}
			stopEngineLocked()
			if startEngineLocked(format: format, stream: stream, deviceName: "") == nil {
				AppLog.app.error("AVAudioOutput: no output after the route change, the sound stays off")
			}
			return true
		}

		/// Every 2 s, one evidence line, at most 10 per stream (task TSK-613 step 5). On a global
		/// queue, never on the render thread.
		static func startHapticMonitor(stream: Stream) -> any DispatchSourceTimer {
			let bus = Input.HapticAudioBus.shared
			let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
			let start = bus.writtenFrames
			nonisolated(unsafe) var lastWritten = start
			timer.schedule(deadline: .now() + 2, repeating: 2)
			timer.setEventHandler { [weak timer] in
				guard stream.hapticMonitorLines.add(1, ordering: .relaxed).newValue <= 10 else {
					timer?.cancel()
					return
				}
				let written = bus.writtenFrames
				AppLog.app.info("\(stream.takeHapticEvidence(busWritten: written - lastWritten), privacy: .public)")
				lastWritten = written
			}
			timer.resume()
			return timer
		}

		/// "4 ch, 48000 Hz, layout tag 0x…" for the log.
		static func describe(_ format: AVAudioFormat) -> String {
			let tag = format.channelLayout.map { String(format: "0x%08x", $0.layoutTag) } ?? "none"
			return "\(format.channelCount) ch, \(format.sampleRate) Hz, interleaved \(format.isInterleaved), layout tag \(tag)"
		}

		/// Sets the output unit's channel map to 0, 1, 2, 3 (client channel n to device channel
		/// n) and logs what the unit keeps (task TSK-613 step 5).
		static func setIdentityChannelMap(_ node: AVAudioOutputNode) {
			let (before, after) = node.withAUAudioUnit { unit -> (String, String) in
				let before = unit.channelMap?.map(\.intValue).description ?? "nil"
				unit.channelMap = (0..<HapticSoundRoute.channels).map { NSNumber(value: $0) }
				return (before, unit.channelMap?.map(\.intValue).description ?? "nil")
			}
			AppLog.app.info("Haptic sound: output channel map \(before, privacy: .public) -> \(after, privacy: .public)")
		}

		/// 4 non-interleaved float channels with a discrete layout (no up-mix).
		static func quadFormat(rate: Double) -> AVAudioFormat {
			let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(HapticSoundRoute.channels))!
			return AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
		}

		/// One line per engine start: what the route gives (task TSK-613, the owner's probe).
		static func logRoute(_ session: AVAudioSession, hardware: AVAudioFormat, quad: Bool) {
			let outputs = session.currentRoute.outputs.map { "\($0.portType.rawValue) '\($0.portName)'" }.joined(separator: ", ")
			AppLog.app.info("Audio route: out [\(outputs, privacy: .public)], outputNumberOfChannels \(session.outputNumberOfChannels), maximumOutputNumberOfChannels \(session.maximumOutputNumberOfChannels), ioBufferDuration \(Int((session.ioBufferDuration * 1000).rounded())) ms, hardware \(hardware.channelCount) channels @ \(hardware.sampleRate) Hz, outputVolume \(session.outputVolume), haptic sound \(quad ? "on (channels 3 and 4)" : "off", privacy: .public)")
			// The channels of each output port: number, name, label (task TSK-613 step 5)
			for port in session.currentRoute.outputs {
				let channels = (port.channels ?? []).map { "\($0.channelNumber) '\($0.channelName)' label \($0.channelLabel)" }
				AppLog.app.info("Audio route channels: '\(port.portName, privacy: .public)': \(channels.isEmpty ? "none listed" : channels.joined(separator: ", "), privacy: .public)")
			}
			if hapticProbe {
				AppLog.app.info("Haptic audio probe: \(quad ? "1.5 s tone every 10 s, 150 Hz, amplitude 0.5, on channels 3 and 4" : "no tone: the route has no DualSense with 4 channels at 48 kHz", privacy: .public)")
			}
		}
		#endif

		/// `connectNode` (macOS 27, throws) or, on macOS 26, `connect` (no error to catch).
		static func connect(_ engine: AVAudioEngine, _ node: AVAudioNode, to target: AVAudioNode,
			format: AVAudioFormat?) throws {
			if #available(macOS 27.0, iOS 27.0, *) {
				try engine.connectNode(node, to: target, format: format)
			} else {
				engine.connect(node, to: target, format: format)
			}
		}

		#if os(macOS)
		/// The named device went away (`AudioDevices.AliveWatch`, on a global queue).
		private func deviceLost(_ device: AudioDeviceID) {
			opLock.withLock { fallBackLocked(lost: device) }
		}

		/// Under `opLock`. Moves the output from the lost `device` to the default device with
		/// a new engine. The ring stays: `push` goes on without a gap in the session. Logs once:
		/// after this the engine has no named device to lose.
		private func fallBackLocked(lost device: AudioDeviceID) {
			guard deviceWatch?.device == device, let format, let stream = lock.withLock({ self.stream }) else { return }
			AppLog.app.error("Audio Output Device '\(self.deviceName, privacy: .public)' went away, using the default device")
			stopEngineLocked()
			if startEngineLocked(format: format, stream: stream, deviceName: "") == nil {
				AppLog.app.error("AVAudioOutput: no default device after the device went away, the sound stays off")
			}
		}

		/// Under `opLock`. Moves the output to the new default device with a new engine. The
		/// ring stays: `push` goes on without a gap in the session.
		private func followDefaultLocked() {
			guard let format, let stream = lock.withLock({ self.stream }) else { return }
			AppLog.app.info("AVAudioOutput: the default output device or its format changed, opening it again")
			stopEngineLocked()
			if startEngineLocked(format: format, stream: stream, deviceName: "") == nil {
				AppLog.app.error("AVAudioOutput: no default device after the change, the sound stays off")
			}
		}

		/// Sets the Core Audio device of `node` (the engine's output or input node). Call it
		/// before the first use of the node's format. Shared with `AVAudioMicrophoneCapture`.
		static func setDevice(_ device: AudioDeviceID, on node: AVAudioIONode) -> Bool {
			func set(_ unit: AudioUnit?) -> Bool {
				guard let unit else { return false }
				var id = device
				return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
					&id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
			}
			if #available(macOS 27.0, *) {
				return node.withAudioUnit { set($0) }
			}
			return set(node.audioUnit)
		}
		#endif
	}
}
