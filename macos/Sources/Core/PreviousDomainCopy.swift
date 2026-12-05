import Foundation

/// The copy of the Mac settings from the domain of ChiakiMac to the domain of Tetsu
/// (docs/distribution/README.md, CON-705 and DEC-706).
///
/// Tetsu's domain is its bundle ID, `com.yangchetseng.tetsu`. Before the rename the app was
/// ChiakiMac, with the domain `com.chiaki.ChiakiMac`. On the first start of Tetsu the copy
/// brings over the paired consoles, the profiles and the settings. The old domain stays as it
/// is: a backup, and the settings of an older build that the owner may still start.
extension SettingsStore {
	/// The settings domain of the app before the rename to Tetsu. Read only.
	public nonisolated static let previousSuiteName = "com.chiaki.ChiakiMac"

	/// The key families of the app's settings (SettingsStore and its extensions). Other keys in
	/// the domain, such as AppKit's window frames and panel folders, are not settings.
	nonisolated static let settingsKeyPrefixes = [
		"settings.", "metal_settings.", "keymap.", "registered_hosts.", "manual_hosts.", "hidden_hosts.",
		"controller_mappings.", "profiles.", "profile_data.",
	]

	/// True for a key of the app's settings; false for a key that AppKit, SwiftUI or another
	/// framework wrote.
	public nonisolated static func isSettingsKey(_ key: String) -> Bool {
		key == "imported_from_qt" || settingsKeyPrefixes.contains { key.hasPrefix($0) }
	}

	/// True if the domain holds at least one settings key. AppKit's keys do not count: the
	/// domain is also the bundle ID's domain, so AppKit writes there on every start, even
	/// with `CHIAKI_MAC_SETTINGS_SUITE` set.
	public var hasSettings: Bool {
		dictionaryRepresentation().keys.contains(where: SettingsStore.isSettingsKey)
	}

	/// Copies every key of the previous domain into this store, once (DEC-706).
	///
	/// - Copies only if this store has no settings key yet and the previous domain has one.
	///   After the copy this store has settings, so a later call copies nothing. A store with
	///   settings is never overwritten.
	/// - Only reads the previous domain (`persistentDomain(forName:)`). It never writes,
	///   deletes or changes it.
	/// - Call it before `importLegacySettings()`: the copy brings `imported_from_qt` along,
	///   so the import of the Qt app's domains then does nothing.
	///
	/// Logs only the key count, never values: the domain holds pairing keys and the PSN account ID.
	/// Returns true if it copied.
	@discardableResult
	public func copyPreviousDomain(from source: LegacySettingsSource = .userDefaults,
		domain: String = SettingsStore.previousSuiteName) -> Bool {
		guard domain != suiteName, !hasSettings else { return false }
		guard let previous = source.readDomain(domain),
			previous.keys.contains(where: SettingsStore.isSettingsKey) else { return false }
		for (key, value) in previous {
			defaults.set(value, forKey: key)
		}
		noteDirectWrites()
		AppLog.app.notice("Settings: copied \(previous.count) keys from \(domain, privacy: .public) to \(self.suiteName, privacy: .public); \(domain, privacy: .public) is unchanged")
		return true
	}
}
