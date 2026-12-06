// The Core Audio output and input devices of the Mac (docs/ipados/TSK-611-mac-audio.md, step 1).
// macOS only. It replaced the SDL audio device lists (task TSK-612 removed SDL). Users: the
// Audio/Wifi settings tab, the audio backends and the DualSense haptics device watch.
//
// The names are the names that SDL2 lists on macOS, so the stored settings
// (`settings.audio_out_device`, `settings.audio_in_device`) keep their meaning: the Core Audio
// device name without trailing spaces, only devices with channels in that direction. The
// empty name (or "Auto") is the system default device.
//
// The lists update on `kAudioHardwarePropertyDevices` and on a change of the default output or
// input device. The lookup (`resolve`, `deviceID`) is nonisolated: the audio backends call it
// on their own threads.

import CoreAudio
import Foundation
import Observation
import Synchronization

/// The audio device lists for Session and SettingsUI.
@Observable
@MainActor
public final class AudioDevices {
	public static let shared = AudioDevices()

	/// The names of the output devices, in Core Audio order.
	public private(set) var outputDevices: [String] = []
	/// The names of the input devices, in Core Audio order.
	public private(set) var inputDevices: [String] = []

	/// Called after a device appeared or went away, or a default device changed (the lists
	/// are already updated).
	@ObservationIgnored public var devicesChanged: (() -> Void)?

	@ObservationIgnored private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

	private init() {
		refresh()
		listen()
	}

	/// Reads the device names again.
	public func refresh() {
		let outputs = Self.names(input: false)
		let inputs = Self.names(input: true)
		// Assign only on a change: observers (SettingsUI, the controller audio watch) wake
		// only for a real change
		if outputs != outputDevices { outputDevices = outputs }
		if inputs != inputDevices { inputDevices = inputs }
	}

	private func listen() {
		let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
			kAudioHardwarePropertyDefaultInputDevice]
		for selector in selectors {
			var address = Self.address(selector)
			let block: AudioObjectPropertyListenerBlock = { _, _ in
				MainActor.assumeIsolated {
					let devices = AudioDevices.shared
					devices.refresh()
					devices.devicesChanged?()
				}
			}
			let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
			if status == noErr {
				listeners.append((address, block))
			} else {
				AppLog.app.error("Audio devices: failed to watch the device list (\(status))")
			}
		}
	}

	// MARK: Lookup (any thread)

	/// The result of `resolve`: the device and the name to show ("Auto" for the default).
	public struct Selection: Sendable, Equatable {
		/// The device. `kAudioObjectUnknown` if there is no default device.
		public let id: AudioDeviceID
		/// The name that was asked for, or "Auto" for the default device.
		public let name: String
		/// True if `id` is the default device (empty, "Auto" or unknown name).
		public var isDefault: Bool { name == "Auto" }
	}

	/// Unknown names that were logged already (one log line per name).
	nonisolated private static let loggedUnknown = Mutex<Set<String>>([])

	/// The device named `name` (an output device, or an input device if `input`). An empty
	/// name or "Auto" gives the default device. An unknown name gives the default device and
	/// logs one line (once per name).
	nonisolated public static func resolve(_ name: String, input: Bool) -> Selection {
		if !name.isEmpty, name != "Auto" {
			if let id = device(named: name, input: input) {
				return Selection(id: id, name: name)
			}
			let first = loggedUnknown.withLock { $0.insert(name).inserted }
			if first {
				AppLog.app.error("Audio \(input ? "input" : "output", privacy: .public) device '\(name, privacy: .public)' not found, using the default device")
			}
		}
		return Selection(id: defaultDevice(input: input) ?? AudioDeviceID(kAudioObjectUnknown), name: "Auto")
	}

	/// `resolve(name, input:).id`.
	nonisolated public static func deviceID(named name: String, input: Bool) -> AudioDeviceID {
		resolve(name, input: input).id
	}

	/// The device named exactly `name` in that direction, or nil.
	nonisolated static func device(named name: String, input: Bool) -> AudioDeviceID? {
		allDevices().first { hasChannels($0, input: input) && deviceName($0) == name }
	}

	/// The system default output (or input) device, or nil if there is none.
	nonisolated static func defaultDevice(input: Bool) -> AudioDeviceID? {
		var address = address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
		var id = AudioDeviceID(kAudioObjectUnknown)
		var size = UInt32(MemoryLayout<AudioDeviceID>.size)
		let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
		guard status == noErr, id != kAudioObjectUnknown else { return nil }
		return id
	}

	/// True while the device `id` is connected and alive.
	nonisolated static func isAlive(_ id: AudioDeviceID) -> Bool {
		var address = address(kAudioDevicePropertyDeviceIsAlive)
		var alive: UInt32 = 0
		var size = UInt32(MemoryLayout<UInt32>.size)
		guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &alive) == noErr else { return false }
		return alive != 0 && allDevices().contains(id)
	}

	/// The names of the devices with channels in that direction, as SDL2 lists them.
	nonisolated static func names(input: Bool) -> [String] {
		allDevices().filter { hasChannels($0, input: input) }.compactMap(deviceName)
	}

	// MARK: Core Audio

	nonisolated fileprivate static func address(_ selector: AudioObjectPropertySelector,
		scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
		AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
	}

	nonisolated private static func allDevices() -> [AudioDeviceID] {
		let system = AudioObjectID(kAudioObjectSystemObject)
		var address = address(kAudioHardwarePropertyDevices)
		var size: UInt32 = 0
		guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
		var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
		guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
		return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
	}

	/// True if the device has at least one channel in that direction (as SDL2's
	/// `build_device_list`: the stream configuration's channel count).
	nonisolated private static func hasChannels(_ id: AudioDeviceID, input: Bool) -> Bool {
		var address = address(kAudioDevicePropertyStreamConfiguration,
			scope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
		var size: UInt32 = 0
		guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
			size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return false }
		let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
		defer { raw.deallocate() }
		guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
		let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
		return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
	}

	/// The device name without trailing spaces (SDL2 trims them).
	nonisolated private static func deviceName(_ id: AudioDeviceID) -> String? {
		var address = address(kAudioObjectPropertyName)
		var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
		var name: Unmanaged<CFString>?
		let status = withUnsafeMutablePointer(to: &name) {
			AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
		}
		guard status == noErr, let name else { return nil }
		var text = name.takeRetainedValue() as String
		while text.hasSuffix(" ") { text.removeLast() }
		return text.isEmpty ? nil : text
	}
}

extension AudioDevices {
	/// Watches one device of a running audio engine and calls `onLost` once, on a global
	/// queue, when the device goes away (unplugged, turned off). The listener block itself
	/// never blocks: `cancel` can run under the caller's lock without a deadlock.
	final class AliveWatch: @unchecked Sendable {
		let device: AudioDeviceID

		private final class Once: Sendable {
			let done = Atomic<Bool>(false)
		}

		private let queue = DispatchQueue(label: "com.yangchetseng.tetsu.audio-device-watch")
		// Written once in `init`, then only read: `@unchecked Sendable` is safe
		private let block: AudioObjectPropertyListenerBlock
		private let registered: Bool

		init(device: AudioDeviceID, onLost: @escaping @Sendable () -> Void) {
			self.device = device
			let once = Once()
			block = { _, _ in
				guard !AudioDevices.isAlive(device), !once.done.exchange(true, ordering: .relaxed) else { return }
				DispatchQueue.global(qos: .userInitiated).async { onLost() }
			}
			var address = AudioDevices.address(kAudioDevicePropertyDeviceIsAlive)
			registered = AudioObjectAddPropertyListenerBlock(device, &address, queue, block) == noErr
			if !registered {
				AppLog.app.error("Audio devices: failed to watch device \(device)")
			}
		}

		/// Removes the listener. Call it once, before the watch is dropped.
		func cancel() {
			guard registered else { return }
			var address = AudioDevices.address(kAudioDevicePropertyDeviceIsAlive)
			// Fails if the device is gone already: nothing to remove then
			_ = AudioObjectRemovePropertyListenerBlock(device, &address, queue, block)
		}
	}
}
