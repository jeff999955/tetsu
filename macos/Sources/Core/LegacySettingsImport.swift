import Foundation

/// Where `importLegacySettings()` reads the settings of the old app (`com.chiaki.Chiaki`) from.
///
/// The old app (QSettings on macOS) writes the plist domains:
/// - `com.chiaki.Chiaki`: settings, registered hosts, the profile list;
/// - `com.chiaki.pl_render_params`: the settings of the old renderer (unused, DEC-409);
/// - `com.chiaki.Chiaki-<profile>`: one domain for each profile.
public struct LegacySettingsSource {
	public static let mainDomain = "com.chiaki.Chiaki"
	public static let renderParamsDomain = "com.chiaki.pl_render_params"
	public static let profileDomainPrefix = "com.chiaki.Chiaki-"

	/// Returns the keys and values of a domain, or nil if it does not exist. Read only.
	public var readDomain: (String) -> [String: Any]?

	public init(readDomain: @escaping (String) -> [String: Any]?) {
		self.readDomain = readDomain
	}

	/// The real domains of the old app for this user. `persistentDomain(forName:)` only reads, and unlike
	/// `UserDefaults(suiteName:)` it does not mix in the global domain.
	public static var userDefaults: LegacySettingsSource {
		LegacySettingsSource { UserDefaults.standard.persistentDomain(forName: $0) }
	}

	/// Plist files `<domain>.plist` in a folder (the test fixtures).
	public static func directory(_ url: URL) -> LegacySettingsSource {
		LegacySettingsSource { domain in
			let file = url.appendingPathComponent(domain + ".plist")
			guard let data = try? Data(contentsOf: file),
				let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
			else { return nil }
			return plist
		}
	}
}

extension SettingsStore {
	/// Copies the settings of the old app (`com.chiaki.Chiaki`) into this store, once (contract CON-203).
	///
	/// - Reads the main domain, the render parameters domain and the domain of each profile in the main
	///   domain's profile list. It never writes to them.
	/// - Keeps the QSettings encoding: `/` in a key becomes `.`, arrays stay `name.N.key` plus
	///   `name.size`, byte arrays are `Data` (a `@ByteArray(...)` string is decoded).
	/// - Profile keys go under `profile_data.<name>.`.
	/// - Sets `imported_from_qt = true`. Later calls change nothing and return false.
	///
	/// Logs only counts, never values: the domains hold pairing keys and the PSN account ID.
	@discardableResult
	public func importLegacySettings(from source: LegacySettingsSource = .userDefaults) -> Bool {
		guard !importedLegacySettings else { return false }

		let main = source.readDomain(LegacySettingsSource.mainDomain) ?? [:]
		let renderParams = source.readDomain(LegacySettingsSource.renderParamsDomain) ?? [:]
		copyQtDomain(main, prefix: "")
		copyQtDomain(renderParams, prefix: "")

		var profileCount = 0
		for name in Self.qtProfileNames(main) {
			guard let domain = source.readDomain(LegacySettingsSource.profileDomainPrefix + name) else { continue }
			copyQtDomain(domain, prefix: SettingsStore.profilePrefix(name))
			profileCount += 1
		}

		importedLegacySettings = true
		AppLog.app.info("Legacy settings import: \(main.count) main keys, \(renderParams.count) render parameter keys, \(profileCount) profiles")
		return true
	}

	/// The profile names of the old app's main domain (`profiles.N.settings.profile_name`).
	nonisolated static func qtProfileNames(_ main: [String: Any]) -> [String] {
		let size = SettingsValue.int(main[qtKey("profiles/size")]) ?? 0
		guard size > 0 else { return [] }
		return (1...size).compactMap { i in
			SettingsValue.string(main[qtKey("profiles/\(i)/settings/profile_name")])
		}.filter { !$0.isEmpty }
	}

	/// The key in this store for a QSettings key: `/` becomes `.`.
	public nonisolated static func qtKey(_ key: String) -> String {
		key.replacingOccurrences(of: "/", with: ".")
	}

	private func copyQtDomain(_ domain: [String: Any], prefix: String) {
		for (key, value) in domain {
			defaults.set(LegacyValue.importValue(value), forKey: prefix + SettingsStore.qtKey(key))
		}
		noteDirectWrites()
	}
}
