import Foundation
import CChiaki

// The value types of SettingsStore. Enum cases are in the order of the C++ enums in
// gui/include/settings.h; the raw values are the strings that gui/src/settings.cpp stores.

extension SettingsStore {
	public enum Resolution: String, CaseIterable, Sendable {
		case p360 = "360p", p540 = "540p", p720 = "720p", p1080 = "1080p"

		public var chiakiPreset: ChiakiVideoResolutionPreset {
			switch self {
			case .p360: CHIAKI_VIDEO_RESOLUTION_PRESET_360p
			case .p540: CHIAKI_VIDEO_RESOLUTION_PRESET_540p
			case .p720: CHIAKI_VIDEO_RESOLUTION_PRESET_720p
			case .p1080: CHIAKI_VIDEO_RESOLUTION_PRESET_1080p
			}
		}
	}

	/// Stored as the int 30 or 60.
	public enum FPS: Int, CaseIterable, Sendable {
		case fps30 = 30, fps60 = 60

		public var chiakiPreset: ChiakiVideoFPSPreset {
			self == .fps30 ? CHIAKI_VIDEO_FPS_PRESET_30 : CHIAKI_VIDEO_FPS_PRESET_60
		}
	}

	public enum Codec: String, CaseIterable, Sendable {
		case h264 = "h264", h265 = "h265", h265HDR = "h265_hdr"

		public var chiakiCodec: ChiakiCodec {
			switch self {
			case .h264: CHIAKI_CODEC_H264
			case .h265: CHIAKI_CODEC_H265
			case .h265HDR: CHIAKI_CODEC_H265_HDR
			}
		}
	}

	public enum RumbleHapticsIntensity: String, CaseIterable, Sendable {
		case off = "Off", veryWeak = "Very weak", weak = "Weak", normal = "Normal", strong = "Strong", veryStrong = "Very Strong"
	}

	public enum DisconnectAction: String, CaseIterable, Sendable {
		case alwaysNothing = "nothing", alwaysSleep = "sleep", ask = "ask"
	}

	public enum SuspendAction: String, CaseIterable, Sendable {
		case nothing = "nothing", sleep = "sleep"
	}

	public enum WindowType: String, CaseIterable, Sendable {
		case selectedResolution = "Selected Resolution", customResolution = "Custom Resolution"
		case adjustableResolution = "Adjust Manually", fullscreen = "Fullscreen", zoom = "Zoom", stretch = "Stretch"
	}
}

// MARK: - Hosts and mappings as stored by host.cpp

/// A host that the user typed in (`manual_hosts.N.*`).
public struct ManualHost: Sendable, Equatable, Identifiable {
	/// -1 for a new host; `SettingsStore.setManualHost` gives it the next free ID.
	public var id: Int
	public var host: String
	public var registered: Bool
	/// 6 bytes: the MAC of the registered host it belongs to.
	public var registeredMac: Data

	public init(id: Int = -1, host: String, registered: Bool = false, registeredMac: Data = Data(count: 6)) {
		self.id = id
		self.host = host
		self.registered = registered
		self.registeredMac = registeredMac
	}

	init?(settingsFields f: [String: Any]) {
		let id = SettingsValue.int(f["id"]) ?? -1
		guard id >= 0 else { return nil } // settings.cpp LoadManualHosts skips these
		self.id = id
		host = SettingsValue.string(f["host"]) ?? ""
		registered = SettingsValue.bool(f["registered"]) ?? false
		registeredMac = SettingsValue.data(f["registered_mac"]) ?? Data(count: 6)
	}

	var settingsFields: [String: Any] {
		["id": id, "host": host, "registered": registered, "registered_mac": registeredMac]
	}
}

/// A discovered host that the user hid (`hidden_hosts.N.*`).
public struct HiddenHost: Sendable, Equatable {
	/// 6 bytes.
	public var serverMac: Data
	public var serverNickname: String

	public init(serverMac: Data, serverNickname: String) {
		self.serverMac = serverMac
		self.serverNickname = serverNickname
	}

	init?(settingsFields f: [String: Any]) {
		serverMac = SettingsValue.data(f["server_mac"]) ?? Data()
		serverNickname = SettingsValue.string(f["server_nickname"]) ?? ""
	}

	var settingsFields: [String: Any] {
		["server_mac": serverMac, "server_nickname": serverNickname]
	}
}

/// An SDL game controller mapping for one controller model (`controller_mappings.N.*`).
public struct ControllerMapping: Sendable, Equatable {
	/// "0xVVVV:0xPPPP" (vendor and product ID in hex).
	public var vidpid: String
	/// The SDL mapping string.
	public var mapping: String

	public init(vidpid: String, mapping: String) {
		self.vidpid = vidpid
		self.mapping = mapping
	}

	init?(settingsFields f: [String: Any]) {
		vidpid = SettingsValue.string(f["vidpid"]) ?? ""
		mapping = SettingsValue.string(f["controller_mapping"]) ?? ""
	}

	var settingsFields: [String: Any] {
		["vidpid": vidpid, "controller_mapping": mapping]
	}
}

extension RegisteredHost {
	init?(settingsFields f: [String: Any]) {
		self.init(
			target: ChiakiTarget(rawValue: UInt32(truncatingIfNeeded: SettingsValue.int(f["target"]) ?? 0)),
			apSsid: SettingsValue.string(f["ap_ssid"]) ?? "",
			apBssid: SettingsValue.string(f["ap_bssid"]) ?? "",
			apKey: SettingsValue.string(f["ap_key"]) ?? "",
			apName: SettingsValue.string(f["ap_name"]) ?? "",
			serverNickname: SettingsValue.string(f["server_nickname"]) ?? "",
			serverMac: SettingsValue.data(f["server_mac"]) ?? Data(),
			rpRegistKey: SettingsValue.data(f["rp_regist_key"]) ?? Data(),
			rpKeyType: UInt32(truncatingIfNeeded: SettingsValue.int(f["rp_key_type"]) ?? 0),
			rpKey: SettingsValue.data(f["rp_key"]) ?? Data(),
			consolePin: SettingsValue.string(f["console_pin"]) ?? "")
	}

	var settingsFields: [String: Any] {
		[
			"target": Int(target.rawValue),
			"ap_ssid": apSsid,
			"ap_bssid": apBssid,
			"ap_key": apKey,
			"ap_name": apName,
			"server_nickname": serverNickname,
			"server_mac": serverMac,
			"rp_regist_key": rpRegistKey,
			"rp_key_type": Int(rpKeyType),
			"rp_key": rpKey,
			"console_pin": consolePin,
		]
	}
}

extension SettingsStore {
	/// Adds or replaces a manual host. A host with id -1 gets the next free ID
	/// (settings.cpp `SetManualHost`). Returns the ID.
	@discardableResult
	public func setManualHost(_ host: ManualHost) -> Int {
		var hosts = manualHosts
		var host = host
		if host.id < 0 {
			host.id = (hosts.map(\.id).max() ?? -1) + 1
		}
		if let i = hosts.firstIndex(where: { $0.id == host.id }) {
			hosts[i] = host
		} else {
			hosts.append(host)
		}
		manualHosts = hosts
		return host.id
	}

	/// Adds or replaces a registered host, matched by its MAC (settings.cpp `AddRegisteredHost`).
	public func addRegisteredHost(_ host: RegisteredHost) {
		var hosts = registeredHosts
		if let i = hosts.firstIndex(where: { $0.serverMac == host.serverMac }) {
			hosts[i] = host
		} else {
			hosts.append(host)
		}
		registeredHosts = hosts
	}
}
