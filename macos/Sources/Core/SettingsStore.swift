import Foundation
import Observation
import CChiaki
import CChiakiRender

/// The settings of the app (contract C3). The only code that reads or writes `UserDefaults`.
///
/// - The domain is `com.chiaki.ChiakiMac`. `SettingsStore(suiteName:)` takes another one, and
///   `fromEnvironment()` reads `CHIAKI_MAC_SETTINGS_SUITE`.
/// - Keys keep the Qt names in the dot form that QSettings writes on macOS
///   (`settings.bitrate_local_ps5`, `registered_hosts.1.rp_key`, `placebo_settings.deband`).
/// - Values keep the QSettings encoding, so `importLegacySettings()` is a plain copy.
/// - Profiles: with a `currentProfile`, the per-profile keys get the prefix
///   `profile_data.<name>.`. The profile list (`profiles.N.…`), `settings.current_profile`, the
///   placebo settings and `imported_from_qt` are global.
@Observable
@MainActor
public final class SettingsStore {
	/// The app's own settings domain (open decision 4).
	public nonisolated static let defaultSuiteName = "com.chiaki.ChiakiMac"
	/// If set, the app uses this domain instead of `defaultSuiteName`.
	public nonisolated static let suiteEnvironmentVariable = "CHIAKI_MAC_SETTINGS_SUITE"

	/// The domain this store reads and writes.
	public let suiteName: String

	@ObservationIgnored let defaults: UserDefaults

	/// Bumped on every write. Every getter reads it, so SwiftUI views update on a change.
	private var revision = 0

	public init(suiteName: String = SettingsStore.defaultSuiteName) {
		self.suiteName = suiteName
		if suiteName == Bundle.main.bundleIdentifier {
			// UserDefaults rejects the app's own bundle ID as a suite name; that domain is .standard
			defaults = .standard
		} else {
			defaults = UserDefaults(suiteName: suiteName) ?? .standard
		}
	}

	/// The store for the app: `CHIAKI_MAC_SETTINGS_SUITE` if it is set, else `defaultSuiteName`.
	public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> SettingsStore {
		SettingsStore(suiteName: suiteOverride(environment) ?? defaultSuiteName)
	}

	/// The value of `CHIAKI_MAC_SETTINGS_SUITE`, if it is set and not empty.
	public nonisolated static func suiteOverride(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
		guard let suite = environment[suiteEnvironmentVariable], !suite.isEmpty else { return nil }
		return suite
	}

	// MARK: Folders

	/// The folder of the session log files: `~/Library/Application Support/ChiakiMac/log`.
	///
	/// The old app (`com.chiaki.Chiaki`) uses `<AppDataLocation>/log` (sessionlog.cpp `GetLogBaseDir`). This is the
	/// same layout under the app's own name. It is computed, not stored, and does not make
	/// the folder.
	public nonisolated static var logDirectory: URL {
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
			?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
		return base.appendingPathComponent("ChiakiMac", isDirectory: true)
			.appendingPathComponent("log", isDirectory: true)
	}

	// MARK: Decoders

	/// The hardware decoder choices (`QmlSettings::availableDecoders`): "none", the FFmpeg
	/// hardware device types that the old app allows on macOS (vulkan, videotoolbox) in
	/// FFmpeg's order, then "auto". SettingsUI shows them. Session chooses the decoder from them.
	public nonisolated static let availableDecoders: [String] = {
		let allowed: Set<String> = ["vulkan", "videotoolbox"]
		var out = ["none"]
		var type = AV_HWDEVICE_TYPE_NONE
		while true {
			type = av_hwdevice_iterate_types(type)
			if type == AV_HWDEVICE_TYPE_NONE { break }
			if let cName = av_hwdevice_get_type_name(type) {
				let name = String(cString: cName)
				if allowed.contains(name) { out.append(name) }
			}
		}
		out.append("auto")
		return out
	}()

	// MARK: Keys and scopes

	/// The prefix of the per-profile keys of a profile.
	public nonisolated static func profilePrefix(_ profile: String) -> String {
		"profile_data.\(profile)."
	}

	/// True for keys that every profile shares (they never get the profile prefix).
	nonisolated static func isGlobalKey(_ key: String) -> Bool {
		key == "settings.current_profile"
			|| key == "imported_from_qt"
			|| key.hasPrefix("profiles.")
			|| key.hasPrefix("placebo_settings.")
			|| key.hasPrefix("profile_data.")
	}

	/// The stored key for `key` in the current profile.
	func scopedKey(_ key: String) -> String {
		if SettingsStore.isGlobalKey(key) { return key }
		let profile = storedCurrentProfile
		return profile.isEmpty ? key : SettingsStore.profilePrefix(profile) + key
	}

	private var storedCurrentProfile: String {
		defaults.string(forKey: "settings.current_profile") ?? ""
	}

	// MARK: Raw access (used by the typed properties)

	/// The stored value of `key` in the current profile, as it is in the plist.
	public func rawValue(_ key: String) -> Any? {
		_ = revision
		return defaults.object(forKey: scopedKey(key))
	}

	/// Sets or removes (nil) the value of `key` in the current profile.
	public func setRawValue(_ value: Any?, _ key: String) {
		let k = scopedKey(key)
		if let value {
			defaults.set(value, forKey: k)
		} else {
			defaults.removeObject(forKey: k)
		}
		revision &+= 1
	}

	/// Tells observers that keys changed through `defaults` directly.
	func noteDirectWrites() {
		revision &+= 1
	}

	/// All stored keys and values of the domain (no profile filter).
	public func dictionaryRepresentation() -> [String: Any] {
		_ = revision
		return defaults.persistentDomain(forName: suiteName) ?? [:]
	}

	func readBool(_ key: String, default def: Bool) -> Bool {
		SettingsValue.bool(rawValue(key)) ?? def
	}

	func readInt(_ key: String, default def: Int) -> Int {
		SettingsValue.int(rawValue(key)) ?? def
	}

	func readDouble(_ key: String, default def: Double) -> Double {
		SettingsValue.double(rawValue(key)) ?? def
	}

	func readString(_ key: String, default def: String) -> String {
		SettingsValue.string(rawValue(key)) ?? def
	}

	func readData(_ key: String) -> Data? {
		SettingsValue.data(rawValue(key))
	}

	/// Qt placebo booleans: "yes" is true, anything else false.
	func readYesNo(_ key: String, default def: Bool) -> Bool {
		guard let s = SettingsValue.string(rawValue(key)) else { return def }
		return s.lowercased() == "yes"
	}

	/// An unknown string gives the default, as `QMap::key(value, default)` does in settings.cpp.
	func readEnum<T: RawRepresentable>(_ key: String, default def: T, lowercased: Bool = false) -> T where T.RawValue == String {
		guard var s = SettingsValue.string(rawValue(key)) else { return def }
		if lowercased { s = s.lowercased() }
		return T(rawValue: s) ?? def
	}

	func readEnum<T: RawRepresentable>(_ key: String, default def: T) -> T where T.RawValue == Int {
		guard let i = SettingsValue.int(rawValue(key)) else { return def }
		return T(rawValue: i) ?? def
	}

	func write(_ value: Bool, _ key: String) { setRawValue(value, key) }
	func write(_ value: Int, _ key: String) { setRawValue(value, key) }
	func write(_ value: Double, _ key: String) { setRawValue(value, key) }
	func write(_ value: String, _ key: String) { setRawValue(value, key) }
	func write(_ value: Data, _ key: String) { setRawValue(value, key) }

	/// Writes a float as a string with fixed decimals, as settings.cpp does (`QString("%1").arg(v, 0, 'f', n)`).
	func writeFixed(_ value: Double, decimals: Int, _ key: String) {
		setRawValue(String(format: "%.\(decimals)f", value), key)
	}

	func writeYesNo(_ value: Bool, _ key: String) {
		setRawValue(value ? "yes" : "no", key)
	}

	/// An empty raw value (the "None" preset) removes the key, as settings.cpp does.
	func writeEnum<T: RawRepresentable>(_ value: T, _ key: String) where T.RawValue == String {
		setRawValue(value.rawValue.isEmpty ? nil : value.rawValue, key)
	}

	func writeEnum<T: RawRepresentable>(_ value: T, _ key: String) where T.RawValue == Int {
		setRawValue(value.rawValue, key)
	}

	// MARK: Import state

	/// True after `importLegacySettings()` ran once.
	public var importedLegacySettings: Bool {
		get { readBool("imported_from_qt", default: false) }
		set { write(newValue, "imported_from_qt") }
	}

	// MARK: Profiles

	/// The active profile. Empty is the default profile (keys without prefix).
	/// Setting a new name adds it to `profiles`, as `Settings::SetCurrentProfile` does.
	public var currentProfile: String {
		get {
			_ = revision
			return storedCurrentProfile
		}
		set {
			if !newValue.isEmpty && !profiles.contains(newValue) {
				profiles.append(newValue)
			}
			setRawValue(newValue, "settings.current_profile")
		}
	}

	/// The profile names (`profiles.N.settings.profile_name`).
	public var profiles: [String] {
		get {
			readArray("profiles") { $0["settings.profile_name"].flatMap(SettingsValue.string) }
		}
		set {
			writeArray("profiles", newValue.map { ["settings.profile_name": $0] })
		}
	}

	/// Removes a profile and all its keys. Switches to the default profile if it was active.
	public func deleteProfile(_ name: String) {
		guard !name.isEmpty else { return }
		let prefix = SettingsStore.profilePrefix(name)
		for key in (defaults.persistentDomain(forName: suiteName) ?? [:]).keys where key.hasPrefix(prefix) {
			defaults.removeObject(forKey: key)
		}
		profiles.removeAll { $0 == name }
		if storedCurrentProfile == name {
			setRawValue("", "settings.current_profile")
		}
		revision &+= 1
	}

	// MARK: Arrays (QSettings beginReadArray / beginWriteArray)

	/// Reads `name.N.<field>` for N in 1...`name.size`. Elements that `make` rejects are skipped.
	func readArray<T>(_ name: String, _ make: ([String: Any]) -> T?) -> [T] {
		let size = SettingsValue.int(rawValue("\(name).size")) ?? 0
		guard size > 0 else { return [] }
		var result: [T] = []
		for i in 1...size {
			let prefix = "\(name).\(i)."
			var fields: [String: Any] = [:]
			for (key, value) in arrayElementFields(prefix) {
				fields[key] = value
			}
			if let element = make(fields) {
				result.append(element)
			}
		}
		return result
	}

	private func arrayElementFields(_ prefix: String) -> [(String, Any)] {
		let scopedPrefix = scopedKey(prefix)
		return (defaults.persistentDomain(forName: suiteName) ?? [:]).compactMap { key, value in
			guard key.hasPrefix(scopedPrefix) else { return nil }
			return (String(key.dropFirst(scopedPrefix.count)), value)
		}
	}

	/// Replaces the whole array: removes the old elements, writes the new ones and `name.size`.
	func writeArray(_ name: String, _ elements: [[String: Any]]) {
		let scopedPrefix = scopedKey("\(name).")
		for key in (defaults.persistentDomain(forName: suiteName) ?? [:]).keys where key.hasPrefix(scopedPrefix) {
			defaults.removeObject(forKey: key)
		}
		for (i, fields) in elements.enumerated() {
			for (field, value) in fields {
				defaults.set(value, forKey: scopedKey("\(name).\(i + 1).\(field)"))
			}
		}
		defaults.set(elements.count, forKey: scopedKey("\(name).size"))
		revision &+= 1
	}

	// MARK: Hosts and controller mappings (per profile)

	/// `registered_hosts.N.*` (host.cpp `RegisteredHost::SaveToSettings`).
	public var registeredHosts: [RegisteredHost] {
		get { readArray("registered_hosts", RegisteredHost.init(settingsFields:)) }
		set { writeArray("registered_hosts", newValue.map(\.settingsFields)) }
	}

	/// `manual_hosts.N.*` (host.cpp `ManualHost::SaveToSettings`).
	public var manualHosts: [ManualHost] {
		get { readArray("manual_hosts", ManualHost.init(settingsFields:)) }
		set { writeArray("manual_hosts", newValue.map(\.settingsFields)) }
	}

	/// `hidden_hosts.N.*` (host.cpp `HiddenHost::SaveToSettings`).
	public var hiddenHosts: [HiddenHost] {
		get { readArray("hidden_hosts", HiddenHost.init(settingsFields:)) }
		set { writeArray("hidden_hosts", newValue.map(\.settingsFields)) }
	}

	/// `controller_mappings.N.vidpid` and `.controller_mapping` (SDL mapping strings).
	public var controllerMappings: [ControllerMapping] {
		get { readArray("controller_mappings", ControllerMapping.init(settingsFields:)) }
		set { writeArray("controller_mappings", newValue.map(\.settingsFields)) }
	}

	/// The keyboard map: `keymap.<button_name>` = a QKeySequence string, for example
	/// `keymap.cross` = "Return". Only the changed buttons are stored (settings.cpp
	/// `GetControllerMapping` has the defaults).
	public var keyMapping: [String: String] {
		get {
			_ = revision
			let prefix = scopedKey("keymap.")
			var result: [String: String] = [:]
			for (key, value) in defaults.persistentDomain(forName: suiteName) ?? [:] where key.hasPrefix(prefix) {
				if let s = SettingsValue.string(value) {
					result[String(key.dropFirst(prefix.count))] = s
				}
			}
			return result
		}
		set {
			let prefix = scopedKey("keymap.")
			for key in (defaults.persistentDomain(forName: suiteName) ?? [:]).keys where key.hasPrefix(prefix) {
				defaults.removeObject(forKey: key)
			}
			for (button, sequence) in newValue {
				defaults.set(sequence, forKey: prefix + button)
			}
			revision &+= 1
		}
	}

	// MARK: First start

	/// Writes the placebo values that the old app (`com.chiaki.Chiaki`) writes on its first start
	/// (settings.cpp `InitializePlaceboSettings`), if `placebo_settings.version` is missing.
	/// The app calls it after `importLegacySettings()`, so a fresh install renders like a fresh install of the old app.
	public func initializePlaceboDefaultsIfNeeded() {
		guard rawValue("placebo_settings.version") == nil else { return }
		let seed: [(String, Any)] = [
			("version", "0"),
			("upscaler", "ewa_lanczos"),
			("deinterlace", "no"),
			("deinterlace_preset", "default"),
			("deinterlace_algo", "yadif"),
			("deinterlace_skip_spatial", "no"),
			("deband", "yes"),
			("peak_detect_preset", "high_quality"),
			("color_map_preset", "high_quality"),
			("contrast_recovery", 0.3),
			("peak_percentile", 99.995),
		]
		for (key, value) in seed {
			defaults.set(value, forKey: "placebo_settings." + key)
		}
		revision &+= 1
	}
}

// MARK: - Value decoding

/// Reads plist values as Qt would convert them: a number may be stored as a string and the
/// other way round. Byte arrays are `Data`, or the string form `@ByteArray(...)`.
public enum SettingsValue {
	public static func bool(_ v: Any?) -> Bool? {
		switch v {
		case let b as Bool: return b
		case let n as NSNumber: return n.boolValue
		case let s as String:
			switch s.lowercased() {
			case "true", "1", "yes": return true
			case "false", "0", "no", "": return false
			default: return nil
			}
		default: return nil
		}
	}

	public static func int(_ v: Any?) -> Int? {
		switch v {
		case let n as NSNumber: return n.intValue
		case let s as String:
			let t = s.trimmingCharacters(in: .whitespaces)
			if let i = Int(t) { return i }
			if let d = Double(t) { return Int(d) }
			return nil
		default: return nil
		}
	}

	public static func double(_ v: Any?) -> Double? {
		switch v {
		case let n as NSNumber: return n.doubleValue
		case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
		default: return nil
		}
	}

	public static func string(_ v: Any?) -> String? {
		switch v {
		case let s as String: return s
		case let n as NSNumber: return n.stringValue
		default: return nil
		}
	}

	public static func data(_ v: Any?) -> Data? {
		switch v {
		case let d as Data: return d
		case let s as String: return LegacyValue.byteArray(fromQtString: s)
		default: return nil
		}
	}
}

/// The `@`-prefixed string forms that QSettings uses for values that have no native type
/// (qsettings.cpp `variantToString`): `@ByteArray(...)`, `@Variant(...)`, `@Rect(...)`, and
/// `@@` for a string that starts with `@`.
public enum LegacyValue {
	/// The bytes of `@ByteArray(...)` (Latin-1, as QSettings writes them), or nil.
	public static func byteArray(fromQtString s: String) -> Data? {
		guard s.hasPrefix("@ByteArray("), s.hasSuffix(")") else { return nil }
		let inner = s.dropFirst("@ByteArray(".count).dropLast()
		return String(inner).data(using: .isoLatin1)
	}

	/// The value to store for a plist value of a domain of the old app:
	/// - `@ByteArray(...)` becomes `Data`;
	/// - `@@text` becomes `@text`;
	/// - other `@Type(...)` strings (`@Variant`, `@Rect`, `@Size`, `@Point`) stay as they are;
	///   only the old app can decode them, and the macOS app does not use them.
	public static func importValue(_ value: Any) -> Any {
		switch value {
		case let s as String:
			if let data = byteArray(fromQtString: s) { return data }
			if s.hasPrefix("@@") { return String(s.dropFirst()) }
			return s
		case let array as [Any]:
			return array.map(importValue)
		case let dict as [String: Any]:
			return dict.mapValues(importValue)
		default:
			return value
		}
	}
}

// MARK: - Enum index for the renderer and QML-style ints

extension CaseIterable where Self: Equatable {
	/// The position of the value in `allCases`, which is the index of the C++ enum value in
	/// gui/include/settings.h (the int that QmlSettings gives QML).
	public var index: Int32 {
		Int32(Self.allCases.firstIndex(of: self).map { Self.allCases.distance(from: Self.allCases.startIndex, to: $0) } ?? 0)
	}
}
