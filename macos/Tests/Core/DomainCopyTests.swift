import Foundation
@testable import ChiakiMacCore

/// Tests of `SettingsStore.copyPreviousDomain()` (docs/distribution/README.md, CON-705, DEC-706).
///
/// They use two scratch domains only: `TestEnvironment.scratchSuite` as Tetsu's domain and
/// `TestEnvironment.scratchPreviousSuite` as ChiakiMac's domain. They never open
/// com.chiaki.ChiakiMac or com.yangchetseng.tetsu (no `SettingsStore()`, no `fromEnvironment([:])`).
enum DomainCopyTests {
	static let all: [TestCase] = [
		TestCase("domain copy: every key and value, the previous domain unchanged", copiesEverything),
		TestCase("domain copy: happens once", copiesOnce),
		TestCase("domain copy: a domain with settings is not overwritten", keepsExistingSettings),
		TestCase("domain copy: AppKit keys alone do not count as settings", ignoresAppKitKeys),
		TestCase("domain copy: unknown framework keys do not count as settings", ignoresUnknownKeys),
		TestCase("domain copy: no previous domain, nothing copied", noPreviousDomain),
		TestCase("domain copy: then the Qt import does nothing", qtImportSkipsAfterCopy),
	]

	/// A previous domain like ChiakiMac's: a registered host with Data keys, arrays, a profile,
	/// Metal settings, imported_from_qt and an AppKit window frame.
	nonisolated(unsafe) static let previous: [String: Any] = [
		"imported_from_qt": true,
		"settings.bitrate_local_ps5": 30000,
		"settings.current_profile": "",
		"settings.log_verbose": false,
		"metal_settings.upscaler": "metalfx",
		"registered_hosts.size": 1,
		"registered_hosts.1.server_nickname": "PS5-TEST",
		"registered_hosts.1.rp_key": Data([0x01, 0x02, 0x03, 0x04]),
		"registered_hosts.1.server_mac": Data(count: 6),
		"profiles.size": 1,
		"profiles.1.settings.profile_name": "Couch",
		"profile_data.Couch.settings.bitrate_local_ps5": 15000,
		"NSWindow Frame Main": "0 0 800 600 0 0 1920 1080 ",
	]

	@MainActor
	static func withScratchDomains(previous values: [String: Any]?, _ body: (SettingsStore) throws -> Void) throws {
		TestEnvironment.clearScratchSuite()
		TestEnvironment.clearScratchPreviousSuite()
		defer {
			TestEnvironment.clearScratchSuite()
			TestEnvironment.clearScratchPreviousSuite()
		}
		if let values {
			UserDefaults.standard.setPersistentDomain(values, forName: TestEnvironment.scratchPreviousSuite)
		}
		let store = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		try expect(store.dictionaryRepresentation().isEmpty, "scratch domain is not empty")
		try body(store)
	}

	static func previousDomain() -> [String: Any]? {
		UserDefaults.standard.persistentDomain(forName: TestEnvironment.scratchPreviousSuite)
	}

	@MainActor
	static func copy(_ store: SettingsStore) -> Bool {
		store.copyPreviousDomain(from: .userDefaults, domain: TestEnvironment.scratchPreviousSuite)
	}

	@MainActor
	static func copiesEverything() throws {
		try withScratchDomains(previous: previous) { store in
			try expect(!store.hasSettings)
			try expect(copy(store), "the first call copies")
			let copied = store.dictionaryRepresentation()
			try expectEqual(Set(copied.keys), Set(previous.keys))
			try expect(NSDictionary(dictionary: copied).isEqual(to: previous), "keys and values are equal")
			try expect(NSDictionary(dictionary: previousDomain() ?? [:]).isEqual(to: previous), "the previous domain is unchanged")
			// The typed getters read the copied values
			try expectEqual(store.bitrateLocalPS5, 30000)
			try expect(store.hasSettings)
		}
	}

	@MainActor
	static func copiesOnce() throws {
		try withScratchDomains(previous: previous) { store in
			try expect(copy(store))
			store.bitrateLocalPS5 = 5000
			try expect(!copy(store), "the second call copies nothing")
			try expectEqual(store.bitrateLocalPS5, 5000, "the change after the copy stays")
			try expect(NSDictionary(dictionary: previousDomain() ?? [:]).isEqual(to: previous), "the previous domain is unchanged")
		}
	}

	@MainActor
	static func keepsExistingSettings() throws {
		try withScratchDomains(previous: previous) { store in
			store.bitrateLocalPS5 = 7000
			let before = store.dictionaryRepresentation()
			try expect(!copy(store), "a domain with settings gets no copy")
			try expect(NSDictionary(dictionary: store.dictionaryRepresentation()).isEqual(to: before), "the domain is unchanged")
			try expectEqual(store.rawValue("registered_hosts.size") == nil, true, "no key of the previous domain")
			try expect(NSDictionary(dictionary: previousDomain() ?? [:]).isEqual(to: previous), "the previous domain is unchanged")
		}
	}

	@MainActor
	static func ignoresAppKitKeys() throws {
		try withScratchDomains(previous: previous) { store in
			store.setRawValue("0 0 640 400 0 0 1920 1080 ", "NSWindow Frame Main")
			store.setRawValue("/Users/test/Desktop", "NSNavLastRootDirectory")
			try expect(!store.hasSettings, "AppKit keys are not settings")
			try expect(copy(store), "a domain with only AppKit keys gets the copy")
			try expectEqual(store.bitrateLocalPS5, 30000)
			try expect(NSDictionary(dictionary: previousDomain() ?? [:]).isEqual(to: previous), "the previous domain is unchanged")
		}
		try expect(SettingsStore.isSettingsKey("settings.bitrate_local_ps5"))
		try expect(SettingsStore.isSettingsKey("metal_settings.upscaler"))
		try expect(SettingsStore.isSettingsKey("imported_from_qt"))
		try expect(!SettingsStore.isSettingsKey("NSWindow Frame Main"))
		try expect(!SettingsStore.isSettingsKey("AppleLanguages"))
		try expect(!SettingsStore.isSettingsKey("com.apple.SwiftUI.Settings.selectedTabIndex"))
	}

	@MainActor
	static func ignoresUnknownKeys() throws {
		try withScratchDomains(previous: previous) { store in
			store.setRawValue("x", "KB_SomeKey")
			store.setRawValue(1, "GCFoo")
			try expect(!store.hasSettings, "unknown keys are not settings")
			try expect(copy(store), "a domain with unknown keys only gets the copy")
			try expectEqual(store.bitrateLocalPS5, 30000)
		}
		try expect(!SettingsStore.isSettingsKey("KB_SomeKey"))
		try expect(!SettingsStore.isSettingsKey("GCFoo"))
	}

	@MainActor
	static func noPreviousDomain() throws {
		try withScratchDomains(previous: nil) { store in
			try expect(!copy(store), "nothing to copy")
			try expect(store.dictionaryRepresentation().isEmpty)
			try expect((previousDomain() ?? [:]).isEmpty, "the copy writes nothing into the previous domain")
		}
		// A previous domain with AppKit keys only has no settings to copy
		try withScratchDomains(previous: ["NSWindow Frame Main": "0 0 1 1 0 0 1 1 "]) { store in
			try expect(!copy(store))
			try expect(store.dictionaryRepresentation().isEmpty)
		}
	}

	@MainActor
	static func qtImportSkipsAfterCopy() throws {
		try withScratchDomains(previous: previous) { store in
			try expect(copy(store))
			try expect(store.importedLegacySettings, "imported_from_qt came with the copy")
			try expect(!store.importLegacySettings(from: CoreTests.fixtures), "the Qt import does nothing")
			try expect(NSDictionary(dictionary: store.dictionaryRepresentation()).isEqual(to: previous), "only the copied keys")
		}
	}
}
