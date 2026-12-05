// The DualSense haptics as sound (task WI, decision D7): the PS5's haptic stream (stereo
// S16 at 3 kHz) goes to channels 3 and 4 of the DualSense's USB audio device through Core
// Audio. It replaces the SDL audio device and SDL_AudioStream of ControllerFeedback.swift
// (streamsession.cpp ConnectHaptics and PushHapticsFrame).
//
// macOS only (docs/ipados/README.md, C4).

import AudioToolbox
import CoreAudio
import Foundation
import os

extension Input {
	// MARK: - Remix and resample (pure, tested)

	/// Stereo 3 kHz haptics to 4-channel 48 kHz: channels 1 and 2 silent, channels 3 and 4
	/// the left and right haptics times the haptic override. Linear interpolation between
	/// input frames; it keeps the last frame for the next packet.
	struct HapticAudioConverter {
		static let inputRate = 3000
		static let outputRate = 48000
		static let ratio = outputRate / inputRate
		static let outputChannels = 4

		private var previous: (Int32, Int32) = (0, 0)

		/// `samples`: interleaved stereo. `scale`: the haptic override (1 = unchanged).
		/// Returns interleaved 4-channel samples, `ratio` frames per input frame.
		mutating func convert(_ samples: UnsafeBufferPointer<Int16>, scale: Double) -> [Int16] {
			let frames = samples.count / 2
			var out = [Int16](repeating: 0, count: frames * Self.ratio * Self.outputChannels)
			let scaled = !(scale > 0.99 && scale < 1.01)
			var o = 0
			for i in 0..<frames {
				var l = Int32(samples[2 * i]), r = Int32(samples[2 * i + 1])
				if scaled {
					l = Int32(clamping: Int64((Double(l) * scale).rounded(.towardZero)))
					r = Int32(clamping: Int64((Double(r) * scale).rounded(.towardZero)))
				}
				let (pl, pr) = previous
				for k in 1...Self.ratio {
					out[o + 2] = Int16(clamping: pl + (l - pl) * Int32(k) / Int32(Self.ratio))
					out[o + 3] = Int16(clamping: pr + (r - pr) * Int32(k) / Int32(Self.ratio))
					o += Self.outputChannels
				}
				previous = (l, r)
			}
			return out
		}

		mutating func reset() {
			previous = (0, 0)
		}
	}

	/// The samples waiting for the audio device. As SDL's queue in `PushHapticsFrame`: if
	/// more than `limit` samples wait, the old ones are dropped before the new ones go in,
	/// so the newest haptics win after a network stall.
	struct HapticAudioQueue {
		/// 60 ms of 4-channel 48 kHz (SDL: haptics_buffer_size * 4 * 2 * 6 bytes).
		static let defaultLimit = 2880 * HapticAudioConverter.outputChannels

		let limit: Int
		private var samples: [Int16] = []
		private var head = 0

		init(limit: Int = defaultLimit) {
			self.limit = limit
		}

		var count: Int { samples.count - head }

		mutating func push(_ new: [Int16]) {
			if count > limit {
				clear()
			}
			if head > 0 && head >= samples.count / 2 {
				samples.removeFirst(head)
				head = 0
			}
			samples.append(contentsOf: new)
		}

		/// Copies up to `out.count` samples into `out`, the rest of `out` silent. Returns the
		/// number of samples copied.
		mutating func pop(into out: UnsafeMutableBufferPointer<Int16>) -> Int {
			let n = min(out.count, count)
			for i in 0..<n { out[i] = samples[head + i] }
			for i in n..<out.count { out[i] = 0 }
			head += n
			if head == samples.count {
				samples.removeAll(keepingCapacity: true)
				head = 0
			}
			return n
		}

		mutating func clear() {
			samples.removeAll(keepingCapacity: true)
			head = 0
		}
	}

	// MARK: - Device list

	/// A Core Audio output device.
	struct AudioOutputInfo: Equatable {
		var id: AudioObjectID
		var name: String
		var channels: Int
	}

	enum HapticAudioDevices {
		/// The haptics device: a name that contains `needle`, with 4 or more channels first.
		static func pick(_ devices: [AudioOutputInfo], needle: String) -> AudioOutputInfo? {
			let named = devices.filter { $0.name.contains(needle) }
			return named.first { $0.channels >= HapticAudioConverter.outputChannels } ?? named.first
		}

		/// All output devices (devices with at least one output channel).
		static func outputs() -> [AudioOutputInfo] {
			var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
				mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
			var size: UInt32 = 0
			let system = AudioObjectID(kAudioObjectSystemObject)
			guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
			var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
			guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
			return ids.compactMap { id in
				let channels = outputChannels(id)
				return channels > 0 ? AudioOutputInfo(id: id, name: name(id), channels: channels) : nil
			}
		}

		static func name(_ device: AudioObjectID) -> String {
			var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
				mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
			var value: Unmanaged<CFString>?
			var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
			guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, let value else { return "" }
			return value.takeRetainedValue() as String
		}

		static func outputChannels(_ device: AudioObjectID) -> Int {
			var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
				mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
			var size: UInt32 = 0
			guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
			let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
			defer { raw.deallocate() }
			guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
			let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
			return list.reduce(0) { $0 + Int($1.mNumberChannels) }
		}
	}

	/// Calls `onAdded` on the main queue with the names of output devices that appear. A
	/// DualSense's audio device can appear well after the controller.
	@MainActor
	final class AudioOutputWatcher {
		private var known: [String]
		private let onAdded: @MainActor ([String]) -> Void
		private var block: AudioObjectPropertyListenerBlock?
		private var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
			mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

		init(onAdded: @escaping @MainActor ([String]) -> Void) {
			self.onAdded = onAdded
			known = HapticAudioDevices.outputs().map(\.name)
			let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
				MainActor.assumeIsolated { self?.devicesChanged() }
			}
			self.block = block
			AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
		}

		func stop() {
			guard let block else { return }
			AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
			self.block = nil
		}

		private func devicesChanged() {
			let current = HapticAudioDevices.outputs().map(\.name)
			let added = current.filter { !known.contains($0) }
			known = current
			if !added.isEmpty { onAdded(added) }
		}
	}

	// MARK: - Output

	/// The haptics audio device: an AUHAL output unit on one Core Audio device, fed with
	/// 4-channel S16 at 48 kHz (AUHAL converts if the device runs at another rate).
	/// `push` runs on a lib/ thread, the render callback on the audio thread; `state`
	/// guards the queue and the converter. `open` and `close` run on the main actor.
	final class HapticAudioOutput: @unchecked Sendable {
		private struct State {
			var queue = HapticAudioQueue()
			var converter = HapticAudioConverter()
			var isOpen = false
		}

		private let state = OSAllocatedUnfairLock(initialState: State())
		@MainActor private var unit: AudioUnit?
		@MainActor private(set) var deviceName: String?

		init() {}

		var isOpen: Bool { state.withLockUnchecked { $0.isOpen } }

		/// Opens the first output device whose name contains `needle`. Returns false if none
		/// opens.
		@MainActor
		func open(needle: String) -> Bool {
			if unit != nil { return true }
			guard let device = HapticAudioDevices.pick(HapticAudioDevices.outputs(), needle: needle) else { return false }
			if device.channels < HapticAudioConverter.outputChannels {
				Input.log.warning("Haptics audio device '\(device.name)' has \(device.channels) channels; configure it as quadraphonic in Audio MIDI Setup")
			}
			var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
				componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple,
				componentFlags: 0, componentFlagsMask: 0)
			guard let component = AudioComponentFindNext(nil, &description) else { return false }
			var newUnit: AudioUnit?
			guard AudioComponentInstanceNew(component, &newUnit) == noErr, let au = newUnit else { return false }
			var ok = true
			func check(_ status: OSStatus, _ what: String) {
				if ok && status != noErr {
					Input.log.error("Haptics audio device '\(device.name)': \(what) failed (\(status))")
					ok = false
				}
			}
			var deviceID = device.id
			check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
				&deviceID, UInt32(MemoryLayout<AudioObjectID>.size)), "set device")
			var format = AudioStreamBasicDescription(mSampleRate: Double(HapticAudioConverter.outputRate),
				mFormatID: kAudioFormatLinearPCM,
				mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
				mBytesPerPacket: UInt32(2 * HapticAudioConverter.outputChannels), mFramesPerPacket: 1,
				mBytesPerFrame: UInt32(2 * HapticAudioConverter.outputChannels),
				mChannelsPerFrame: UInt32(HapticAudioConverter.outputChannels), mBitsPerChannel: 16, mReserved: 0)
			check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0,
				&format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)), "set format")
			var callback = AURenderCallbackStruct(inputProc: hapticAudioRender,
				inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
			check(AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
				&callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "set callback")
			check(AudioUnitInitialize(au), "initialize")
			state.withLockUnchecked {
				$0.queue.clear()
				$0.converter.reset()
				$0.isOpen = ok
			}
			check(AudioOutputUnitStart(au), "start")
			guard ok else {
				state.withLockUnchecked { $0.isOpen = false }
				AudioUnitUninitialize(au)
				AudioComponentInstanceDispose(au)
				return false
			}
			unit = au
			deviceName = device.name
			Input.log.info("Haptics audio device '\(device.name)' opened with \(device.channels) channels @ \(HapticAudioConverter.outputRate) Hz")
			return true
		}

		@MainActor
		func close() {
			guard let au = unit else { return }
			AudioOutputUnitStop(au)
			AudioUnitUninitialize(au)
			AudioComponentInstanceDispose(au)
			unit = nil
			deviceName = nil
			state.withLockUnchecked {
				$0.isOpen = false
				$0.queue.clear()
			}
		}

		/// One haptics packet (interleaved stereo S16 at 3 kHz). Thread-safe; drops it if the
		/// device is not open.
		func push(_ samples: UnsafeBufferPointer<Int16>, scale: Double) {
			state.withLockUnchecked {
				guard $0.isOpen else { return }
				let quad = $0.converter.convert(samples, scale: scale)
				$0.queue.push(quad)
			}
		}

		fileprivate func render(frames: Int, buffers: UnsafeMutablePointer<AudioBufferList>?) {
			guard let buffers else { return }
			let list = UnsafeMutableAudioBufferListPointer(buffers)
			guard let buffer = list.first, let data = buffer.mData else { return }
			let count = min(frames * HapticAudioConverter.outputChannels, Int(buffer.mDataByteSize) / 2)
			let out = UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Int16.self), count: count)
			state.withLockUnchecked { _ = $0.queue.pop(into: out) }
		}
	}
}

/// The render callback of `HapticAudioOutput`, on the audio thread. A file-level function:
/// a closure written inside the main-actor `open` would be main-actor isolated, and Swift
/// traps when the audio thread calls it.
private func hapticAudioRender(_ refCon: UnsafeMutableRawPointer, _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
	_ time: UnsafePointer<AudioTimeStamp>, _ bus: UInt32, _ frames: UInt32,
	_ buffers: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
	let output = Unmanaged<Input.HapticAudioOutput>.fromOpaque(refCon).takeUnretainedValue()
	output.render(frames: Int(frames), buffers: buffers)
	return noErr
}
