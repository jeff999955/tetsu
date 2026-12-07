import Foundation
@testable import ChiakiMacCore

/// Tests of task TSK-902 (OPN-610): a key changed in Settings > Keys stays after a restart.
///
/// A restart is a new `SettingsStore` on the same domain, after the start sequence of
/// `AppModel.init`: `copyPreviousDomain()`, then `importLegacySettings()` if
/// `imported_from_qt` is not set. The tests use the scratch domains only
/// (`TestEnvironment.scratchSuite` and `scratchPreviousSuite`), and a fake source for the old
/// app's domains. They never open com.chiaki.ChiakiMac or com.yangchetseng.tetsu.
/// The Keys tab is macOS only, so on iPadOS the tests are skipped.
#if os(macOS)
enum KeyMappingPersistTests {
	static let all: [TestCase] = [
		TestCase("key map restart: a changed key stays (default profile)", restartDefaultProfile),
		TestCase("key map restart: a changed key stays (named profile)", restartNamedProfile),
		TestCase("key map restart: the start sequence (copy, import) keeps a changed key", restartStartSequence),
		TestCase("key map: the Keys tab and the stream use the same key names", sameStorageNames),
	]

	@MainActor
	static func withScratchDomains(_ body: () throws -> Void) throws {
		TestEnvironment.clearScratchSuite()
		TestEnvironment.clearScratchPreviousSuite()
		defer {
			TestEnvironment.clearScratchSuite()
			TestEnvironment.clearScratchPreviousSuite()
		}
		try expect(SettingsStore(suiteName: TestEnvironment.scratchSuite).dictionaryRepresentation().isEmpty,
			"scratch domain is not empty")
		try body()
	}

	/// The start of the app (`AppModel.init` without `CHIAKI_MAC_SETTINGS_SUITE`), on the
	/// scratch domains: a new store, the copy of the previous domain, the import of the old app.
	@MainActor
	static func start(legacy: LegacySettingsSource) -> SettingsStore {
		let store = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		store.copyPreviousDomain(from: .userDefaults, domain: TestEnvironment.scratchPreviousSuite)
		if !store.importedLegacySettings {
			store.importLegacySettings(from: legacy)
		}
		return store
	}

	static let cross = SettingsUI.KeyMap.buttons[0]
	static let moon = SettingsUI.KeyMap.buttons[1]

	@MainActor
	static func restartDefaultProfile() throws {
		try withScratchDomains {
			let first = SettingsStore(suiteName: TestEnvironment.scratchSuite)
			SettingsUI.KeyMap.set("Z", for: cross, in: first)
			SettingsUI.KeyMap.set("Q", for: moon, in: first)
			try expectEqual(first.keyMapping, ["cross": "Z", "moon": "Q"])

			let second = SettingsStore(suiteName: TestEnvironment.scratchSuite)
			try expectEqual(second.keyMapping, ["cross": "Z", "moon": "Q"])
			try expectEqual(SettingsUI.KeyMap.keyName(for: cross, in: second), "Z")
			try expectEqual(SettingsUI.KeyMap.keyName(for: moon, in: second), "Q")
			try expectEqual(second.rawValue("keymap.cross") as? String, "Z")

			// A second change after the restart replaces only that key
			SettingsUI.KeyMap.set("X", for: cross, in: second)
			let third = SettingsStore(suiteName: TestEnvironment.scratchSuite)
			try expectEqual(third.keyMapping, ["cross": "X", "moon": "Q"])
		}
	}

	@MainActor
	static func restartNamedProfile() throws {
		try withScratchDomains {
			let first = SettingsStore(suiteName: TestEnvironment.scratchSuite)
			SettingsUI.KeyMap.set("Z", for: cross, in: first)
			first.currentProfile = "Couch"
			try expectEqual(first.keyMapping, [:], "a new profile has no changed keys")
			SettingsUI.KeyMap.set("Y", for: cross, in: first)
			try expectEqual(first.dictionaryRepresentation()["profile_data.Couch.keymap.cross"] as? String, "Y")

			let second = SettingsStore(suiteName: TestEnvironment.scratchSuite)
			try expectEqual(second.currentProfile, "Couch")
			try expectEqual(second.keyMapping, ["cross": "Y"])
			try expectEqual(SettingsUI.KeyMap.keyName(for: cross, in: second), "Y")
			second.currentProfile = ""
			try expectEqual(second.keyMapping, ["cross": "Z"], "the default profile keeps its own key")
		}
	}

	@MainActor
	static func restartStartSequence() throws {
		try withScratchDomains {
			// The previous domain (ChiakiMac) and the old app both hold an older key for Cross
			UserDefaults.standard.setPersistentDomain(
				["keymap.cross": "C", "imported_from_qt": true, "settings.bitrate_local_ps5": 30000], forName: TestEnvironment.scratchPreviousSuite)
			let legacy = LegacySettingsSource { name in
				name == LegacySettingsSource.mainDomain ? ["keymap/cross": "B"] : nil
			}

			// First start: the copy brings keymap.cross = C
			let first = start(legacy: legacy)
			try expectEqual(SettingsUI.KeyMap.keyName(for: cross, in: first), "C")
			SettingsUI.KeyMap.set("Z", for: cross, in: first)

			// Restarts: neither the copy nor the import overwrites the change
			for _ in 0..<2 {
				let again = start(legacy: legacy)
				try expectEqual(again.keyMapping, ["cross": "Z"])
				try expectEqual(SettingsUI.KeyMap.keyName(for: cross, in: again), "Z")
			}

			// A domain without a copy: the import runs once, then a change stays
			TestEnvironment.clearScratchSuite()
			TestEnvironment.clearScratchPreviousSuite()
			let fresh = start(legacy: legacy)
			try expectEqual(fresh.keyMapping, ["cross": "B"])
			SettingsUI.KeyMap.set("Z", for: cross, in: fresh)
			try expectEqual(start(legacy: legacy).keyMapping, ["cross": "Z"])
		}
	}

	@MainActor
	static func sameStorageNames() throws {
		for button in SettingsUI.KeyMap.buttons {
			try expectEqual(button.storageName, Input.KeyMap.settingName(UInt32(button.value)), button.name)
			try expect(!button.defaultKey.isEmpty, "\(button.name) has a default key")
		}
		// The stream reads a changed key from a new store
		try withScratchDomains {
			let first = SettingsStore(suiteName: TestEnvironment.scratchSuite)
			SettingsUI.KeyMap.set("Z", for: cross, in: first)
			let map = Input.KeyMap(stored: SettingsStore(suiteName: TestEnvironment.scratchSuite).keyMapping)
			try expectEqual(map.button(forKey: "Z"), UInt32(cross.value))
			try expectEqual(map.button(forKey: "Return"), nil, "the default key of Cross is replaced")
		}
	}
}
#else
enum KeyMappingPersistTests {
	static let all: [TestCase] = [
		TestCase("key map restart: the Keys tab is macOS only") { throw TestSkipped(reason: "the Keys tab is macOS only") },
	]
}
#endif
