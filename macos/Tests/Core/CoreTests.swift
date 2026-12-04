import Foundation
import CChiaki
import CChiakiRender
@testable import ChiakiMacCore

/// Tests of W0's Core: the settings defaults, the legacy settings import and the value encoding.
enum CoreTests {
	static let all: [TestCase] = [
		TestCase("defaults match gui/src/settings.cpp", defaultsMatchQt),
		TestCase("render params defaults match chiaki_render.h", renderParamsDefaults),
		TestCase("import: registered host with Data keys", importRegisteredHost),
		TestCase("import: .size arrays", importArrays),
		TestCase("import: profile", importProfile),
		TestCase("import: placebo values", importPlacebo),
		TestCase("import: QSettings string forms", importQSettingsStringForms),
		TestCase("import: second import changes nothing", secondImportChangesNothing),
		TestCase("import: legacy domains are only read", importOnlyReads),
		TestCase("writes keep the QSettings encoding", writesKeepQSettingsEncoding),
		TestCase("profile keys get the profile prefix", profilePrefix),
		TestCase("arrays: write and read back", arraysRoundTrip),
		TestCase("suite from CHIAKI_MAC_SETTINGS_SUITE", suiteFromEnvironment),
		TestCase("lib/ links: version and error string", libLinks),
		TestCase("key names: each captured name maps back to its key", keyNamesRoundTrip),
		TestCase("key names: each default key maps to its button", keyNamesDefaults),
		TestCase("log folder: Application Support/ChiakiMac/log", logDirectoryPath),
		TestCase("decoder list holds videotoolbox", decoderList),
	]

	// MARK: Helpers

	/// A store on the scratch domain, empty. `body` runs, then the domain is cleared.
	@MainActor
	static func withScratchStore(_ body: (SettingsStore) throws -> Void) throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let store = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		try expect(store.dictionaryRepresentation().isEmpty, "scratch domain is not empty")
		try body(store)
	}

	static var fixtures: LegacySettingsSource {
		.directory(TestEnvironment.fixturesURL)
	}

	// MARK: Defaults

	@MainActor
	static func defaultsMatchQt() throws {
		try withScratchStore { s in
			// Each value is the default argument of the getter in gui/src/settings.cpp or settings.h
			try expectEqual(s.resolutionLocalPS4, .p720)
			try expectEqual(s.resolutionLocalPS5, .p1080)
			try expectEqual(s.resolutionRemotePS5, .p720)
			try expectEqual(s.fpsLocalPS5, .fps60)
			try expectEqual(s.bitrateLocalPS5, 0)
			try expectEqual(s.codecLocalPS5, .h265)
			try expectEqual(s.codecPS4, .h264)
			try expectEqual(s.audioVolume, 128) // SDL_MIX_MAXVOLUME
			try expectEqual(s.audioBufferSize, 0)
			try expectEqual(s.decoder, "auto")
			try expectEqual(s.hideCursor, true)
			try expectEqual(s.logSanitize, true)
			try expectEqual(s.logVerbose, false)
			try expectEqual(s.disconnectAction, .ask)
			try expectEqual(s.suspendAction, .nothing)
			try expectEqual(s.rumbleHapticsIntensity, .normal)
			try expectEqual(s.windowType, .fullscreen)
			try expectEqual(s.customResolutionWidth, 1920)
			try expectEqual(s.customResolutionHeight, 1080)
			try expectEqual(s.videoPreset, .highQuality)
			try expectEqual(s.rendererBackend, .vulkan)
			try expectEqual(s.sZoomFactor, -1)
			try expectEqual(s.packetLossReportedMax, 0.05)
			try expectEqual(s.wifiDroppedNotif, 3)
			// Not Qt's default (false): task F of docs/native-video turns it on
			try expectEqual(s.iDROnFECFailureEnabled, true)
			s.setRawValue(false, "settings.idr_on_fec_failure")
			try expectEqual(s.iDROnFECFailureEnabled, false)
			s.setRawValue(nil, "settings.idr_on_fec_failure")
			try expectEqual(s.noiseSuppressLevel, 6)
			try expectEqual(s.echoSuppressLevel, 30)
			try expectEqual(s.dpadTouchIncrement, 30)
			try expectEqual(s.dpadTouchShortcut1, 9)
			try expectEqual(s.dpadTouchShortcut3, 7)
			try expectEqual(s.streamMenuShortcut4, 12)
			try expectEqual(s.hapticOverride, 1.0)
			try expectEqual(s.useZeroCopy, true)
			try expectEqual(s.directFrameMapping, true)
			try expectEqual(s.autoConnectMac, Data())
			try expectEqual(s.placeboUpscaler, .ewaLanczosSharp)
			try expectEqual(s.placeboDownscaler, .hermite)
			try expectEqual(s.placeboFrameMixer, .none)
			try expectEqual(s.placeboDeinterlaceAlgorithm, .yadif)
			try expectEqual(s.placeboDebandEnabled, true)
			try expectEqual(s.placeboDebandPreset, .none)
			try expectEqual(s.placeboDebandRadius, 16.0)
			try expectEqual(s.placeboGamutMappingFunction, .perceptual)
			try expectEqual(s.placeboGamutMappingLut3dSizeH, 256)
			try expectEqual(s.placeboToneMappingFunction, .spline)
			try expectEqual(s.placeboToneMappingMetadata, .any)
			try expectEqual(s.placeboToneMappingContrastSmoothness, 3.5)
			try expectEqual(s.placeboPeakDetectionPeakPercentile, 100.0)
			try expectEqual(s.currentProfile, "")
			try expectEqual(s.profiles, [])
			try expectEqual(s.registeredHosts, [])
			try expectEqual(s.importedLegacySettings, false)
			// Reading never writes
			try expect(s.dictionaryRepresentation().isEmpty, "a getter wrote a key")
		}
	}

	@MainActor
	static func renderParamsDefaults() throws {
		try withScratchStore { s in
			let p = s.renderParams()
			try expectEqual(p.placebo_upscaler, 9) // ewa_lanczossharp
			try expectEqual(p.placebo_downscaler, 2) // hermite
			try expectEqual(p.placebo_deinterlace_algorithm, 2) // yadif
			try expectEqual(p.placebo_gamut_mapping_function, 1) // perceptual
			try expectEqual(p.placebo_tone_mapping_function, 1) // spline
			try expectEqual(p.placebo_deband_enabled, true)
			try expectEqual(p.placebo_deband_iterations, 1)
			try expectEqual(p.placebo_sigmoid_center, 0.75)
			try expectEqual(p.placebo_gamut_mapping_lut3d_size_i, 48)
			try expectEqual(p.placebo_tone_mapping_contrast_smoothness, 3.5)
			try expectEqual(p.display_target_peak, 0)
			try expectEqual(p.video_preset, 2) // high_quality
			try expectEqual(p.direct_frame_mapping, true)
			try expectEqual(p.zoom_factor, -1)
		}
	}

	// MARK: Import

	@MainActor
	static func importRegisteredHost() throws {
		try withScratchStore { s in
			try expect(s.importLegacySettings(from: fixtures), "first import returned false")
			let hosts = s.registeredHosts
			try expectEqual(hosts.count, 1)
			let h = hosts[0]
			try expectEqual(h.serverNickname, "PS5-FIXTURE")
			try expectEqual(h.serverMac, Data([0x02, 0, 0, 0, 0, 0x01]))
			try expectEqual(h.rpRegistKey, Data(repeating: 0x11, count: 16))
			try expectEqual(h.rpKey, Data(repeating: 0x22, count: 16))
			try expectEqual(h.rpKeyType, 2)
			try expectEqual(h.target, CHIAKI_TARGET_PS5_1)
			try expect(h.isPS5)
			try expectEqual(h.consolePin, "0000")
			try expectEqual(h.apSsid, "FIXTURE-SSID")
			// Stored as Data, as QSettings writes QByteArray on macOS
			try expect(s.rawValue("registered_hosts.1.rp_key") is Data, "rp_key is not Data")
		}
	}

	@MainActor
	static func importArrays() throws {
		try withScratchStore { s in
			s.importLegacySettings(from: fixtures)
			try expectEqual(s.rawValue("registered_hosts.size") as? Int, 1)
			try expectEqual(s.manualHosts, [ManualHost(id: 0, host: "192.0.2.10", registered: true, registeredMac: Data([0x02, 0, 0, 0, 0, 0x01]))])
			try expectEqual(s.hiddenHosts, [HiddenHost(serverMac: Data([0x02, 0, 0, 0, 0, 0x02]), serverNickname: "PS4-HIDDEN")])
			try expectEqual(s.controllerMappings.count, 1)
			try expectEqual(s.controllerMappings.first?.vidpid, "0x1234:0x5678")
			try expectEqual(s.profiles, ["Couch"])
			try expectEqual(s.keyMapping, ["cross": "Space"])
		}
	}

	@MainActor
	static func importProfile() throws {
		try withScratchStore { s in
			s.importLegacySettings(from: fixtures)
			try expectEqual(s.rawValue("profile_data.Couch.settings.bitrate_local_ps5") as? Int, 15000)
			// Default profile
			try expectEqual(s.bitrateLocalPS5, 30000)
			try expectEqual(s.registeredHosts.first?.serverNickname, "PS5-FIXTURE")
			// Switch to the profile: its own values and hosts
			s.currentProfile = "Couch"
			try expectEqual(s.bitrateLocalPS5, 15000)
			try expectEqual(s.resolutionLocalPS5, .p1080)
			try expectEqual(s.psnAccountId, "ZmFrZWlkMDI=")
			try expectEqual(s.registeredHosts.count, 1)
			try expectEqual(s.registeredHosts.first?.serverNickname, "PS4-COUCH")
			try expectEqual(s.registeredHosts.first?.rpKey, Data(repeating: 0x44, count: 16))
			try expect(s.registeredHosts.first?.isPS5 == false)
			// Placebo settings are global
			try expectEqual(s.placeboUpscaler, .fsr)
			// A missing key in the profile is the default, not the default profile's value
			try expectEqual(s.fpsLocalPS5, .fps60)
			try expectEqual(s.profiles, ["Couch"])
			s.currentProfile = ""
			try expectEqual(s.bitrateLocalPS5, 30000)
			// A profile domain that is not in the profile list is not imported
			try expect(!s.dictionaryRepresentation().keys.contains { $0.hasPrefix("profile_data.Stray.") }, "stray profile imported")
		}
	}

	@MainActor
	static func importPlacebo() throws {
		try withScratchStore { s in
			s.importLegacySettings(from: fixtures)
			try expectEqual(s.rawValue("placebo_settings.deband") as? String, "no")
			try expectEqual(s.placeboDebandEnabled, false)
			try expectEqual(s.placeboUpscaler, .fsr)
			try expectEqual(s.placeboDebandThreshold, 5.5)
			try expectEqual(s.placeboDeinterlaceAlgorithm, .bwdif)
			try expectEqual(s.placeboToneMappingContrastRecovery, 0.3)
			try expectEqual(s.placeboPeakDetectionPreset, .highQuality)
			try expectEqual(s.placeboFrameMixer, .linear) // "Linear", read in lower case
			try expectEqual(s.videoPreset, .custom)
			let p = s.renderParams()
			try expectEqual(p.placebo_upscaler, 11) // fsr
			try expectEqual(p.placebo_deband_enabled, false)
			try expectEqual(p.placebo_frame_mixer, 3) // linear
			try expectEqual(p.video_preset, 5) // custom
			// The first-start seed of the old app does not run over imported values
			s.initializePlaceboDefaultsIfNeeded()
			try expectEqual(s.placeboUpscaler, .fsr)
		}
	}

	@MainActor
	static func importQSettingsStringForms() throws {
		try withScratchStore { s in
			s.importLegacySettings(from: fixtures)
			// @ByteArray(...) becomes Data
			try expectEqual(s.rawValue("settings.auto_connect_mac") as? Data, Data("ABCDEF".utf8))
			try expectEqual(s.autoConnectMac, Data("ABCDEF".utf8))
			// @@ is an escaped @
			try expectEqual(s.audioInDevice, "@Fixture Mic")
			// @Rect(...) stays a string; only the old app decodes it
			try expectEqual(s.rawValue("settings.geometry") as? String, "@Rect(10 20 800 600)")
			try expectEqual(s.sZoomFactor, 1.5)
			try expectEqual(s.codecLocalPS5, .h265HDR)
			try expectEqual(s.fpsLocalPS5, .fps30)
			try expectEqual(s.resolutionRemotePS5, .p540)
			try expectEqual(s.addSteamShortcutAsk, false)
		}
		try expectEqual(LegacyValue.byteArray(fromQtString: "@ByteArray()"), Data())
		try expectEqual(LegacyValue.byteArray(fromQtString: "plain"), nil)
	}

	@MainActor
	static func secondImportChangesNothing() throws {
		try withScratchStore { s in
			try expect(s.importLegacySettings(from: fixtures))
			try expectEqual(s.importedLegacySettings, true)
			let first = s.dictionaryRepresentation() as NSDictionary
			// Change a value after the import: a second import must not reset it
			s.bitrateLocalPS5 = 12345
			let changed = s.dictionaryRepresentation() as NSDictionary
			try expect(!s.importLegacySettings(from: fixtures), "second import returned true")
			try expect(s.dictionaryRepresentation() as NSDictionary == changed, "second import changed the domain")
			try expect(first != changed)
			try expectEqual(s.bitrateLocalPS5, 12345)
		}
	}

	@MainActor
	static func importOnlyReads() throws {
		let files = try FileManager.default.contentsOfDirectory(at: TestEnvironment.fixturesURL, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "plist" }
		let before = try files.map { try Data(contentsOf: $0) }
		var domainsRead: [String] = []
		let source = LegacySettingsSource { domain in
			domainsRead.append(domain)
			return fixtures.readDomain(domain)
		}
		try withScratchStore { s in
			s.importLegacySettings(from: source)
		}
		let after = try files.map { try Data(contentsOf: $0) }
		try expect(before == after, "a fixture file changed")
		try expectEqual(domainsRead, ["com.chiaki.Chiaki", "com.chiaki.pl_render_params", "com.chiaki.Chiaki-Couch"])
	}

	// MARK: Encoding and profiles

	@MainActor
	static func writesKeepQSettingsEncoding() throws {
		try withScratchStore { s in
			s.placeboDebandEnabled = false
			try expectEqual(s.rawValue("placebo_settings.deband") as? String, "no")
			s.resolutionLocalPS5 = .p720
			try expectEqual(s.rawValue("settings.resolution_local_ps5") as? String, "720p")
			s.fpsLocalPS5 = .fps30
			try expectEqual(s.rawValue("settings.fps_local_ps5") as? Int, 30)
			s.sZoomFactor = 1.234
			try expectEqual(s.rawValue("settings.zoom_factor") as? String, "1.23")
			s.placeboColorAdjustmentTemperature = 0.12345
			try expectEqual(s.rawValue("placebo_settings.temperature") as? String, "0.123")
			s.rumbleHapticsIntensity = .veryWeak
			try expectEqual(s.rawValue("settings.rumble_haptics_intensity") as? String, "Very weak")
			s.placeboDebandPreset = .default
			try expectEqual(s.rawValue("placebo_settings.deband_preset") as? String, "default")
			s.placeboDebandPreset = .none // "None" removes the key
			try expect(s.rawValue("placebo_settings.deband_preset") == nil)
			s.rendererBackend = .opengl
			s.codecLocalPS5 = .h265HDR
			try expectEqual(s.codecLocalPS5, .h265) // HDR needs Vulkan (settings.cpp clampCodecForBackend)
			try expectEqual(SettingsStore.typedSettingKeys.count, Set(SettingsStore.typedSettingKeys).count)
		}
	}

	@MainActor
	static func profilePrefix() throws {
		try withScratchStore { s in
			s.currentProfile = "Desk"
			s.bitrateLocalPS5 = 20000
			s.registeredHosts = [RegisteredHost(target: CHIAKI_TARGET_PS5_1, serverNickname: "DESK", serverMac: Data([2, 0, 0, 0, 0, 9]),
				rpRegistKey: Data(repeating: 0x55, count: 16), rpKey: Data(repeating: 0x66, count: 16))]
			s.placeboDebandEnabled = false
			let keys = Set(s.dictionaryRepresentation().keys)
			try expect(keys.contains("profile_data.Desk.settings.bitrate_local_ps5"))
			try expect(keys.contains("profile_data.Desk.registered_hosts.1.rp_key"))
			try expect(keys.contains("profile_data.Desk.registered_hosts.size"))
			try expect(keys.contains("placebo_settings.deband"), "placebo keys are global")
			try expect(keys.contains("profiles.1.settings.profile_name"))
			try expect(keys.contains("settings.current_profile"))
			try expect(!keys.contains("settings.bitrate_local_ps5"))
			try expectEqual(s.profiles, ["Desk"])
			s.deleteProfile("Desk")
			try expectEqual(s.currentProfile, "")
			try expectEqual(s.profiles, [])
			try expect(!s.dictionaryRepresentation().keys.contains { $0.hasPrefix("profile_data.Desk.") })
		}
	}

	@MainActor
	static func arraysRoundTrip() throws {
		try withScratchStore { s in
			let a = ManualHost(host: "192.0.2.20")
			let b = ManualHost(host: "192.0.2.21", registered: true, registeredMac: Data([2, 0, 0, 0, 0, 7]))
			try expectEqual(s.setManualHost(a), 0)
			try expectEqual(s.setManualHost(b), 1)
			try expectEqual(s.manualHosts.map(\.host), ["192.0.2.20", "192.0.2.21"])
			s.manualHosts = [s.manualHosts[1]]
			try expectEqual(s.manualHosts.map(\.id), [1])
			// The old element 2 is gone, not left behind
			try expect(s.rawValue("manual_hosts.2.host") == nil)
			try expectEqual(s.rawValue("manual_hosts.size") as? Int, 1)
			s.controllerMappings = [ControllerMapping(vidpid: "0x0001:0x0002", mapping: "fixture")]
			try expectEqual(s.controllerMappings, [ControllerMapping(vidpid: "0x0001:0x0002", mapping: "fixture")])
			s.keyMapping = ["moon": "Backspace"]
			try expectEqual(s.keyMapping, ["moon": "Backspace"])
		}
	}

	@MainActor
	static func suiteFromEnvironment() throws {
		try expectEqual(SettingsStore.suiteOverride([:]), nil)
		try expectEqual(SettingsStore.suiteOverride(["CHIAKI_MAC_SETTINGS_SUITE": ""]), nil)
		try expectEqual(SettingsStore.suiteOverride(["CHIAKI_MAC_SETTINGS_SUITE": TestEnvironment.scratchSuite]), TestEnvironment.scratchSuite)
		let store = SettingsStore.fromEnvironment(["CHIAKI_MAC_SETTINGS_SUITE": TestEnvironment.scratchSuite])
		try expectEqual(store.suiteName, TestEnvironment.scratchSuite)
		try expectEqual(SettingsStore.defaultSuiteName, "com.chiaki.ChiakiMac")
	}

	@MainActor
	static func libLinks() throws {
		try expect(!LibInfo.version.isEmpty)
		try expectEqual(LibInfo.successString, "Success")
		try expect(LibInfo.initialize())
	}

	// MARK: Shared helpers (task F2)

	/// The name that SettingsUI writes for a key must give the same key in Input's map.
	/// Modifier names ("Ctrl", "Meta", "Shift", "Alt") are not tested: Input maps only key
	/// presses and releases, not modifier changes, so the stream ignores them today.
	@MainActor
	static func keyNamesRoundTrip() throws {
		// The last button of the map: on a key that a default also uses, the later button wins
		let button = Input.ButtonExt.rightYDown
		let stored = Input.KeyMap.settingName(button)
		for (code, names) in KeyNames.specialKeys {
			guard let captured = names.first else { throw TestFailure(description: "key code \(code) has no name") }
			let map = Input.KeyMap(stored: [stored: captured])
			try expectEqual(map.button(keyCode: code, characters: nil), button, "key code \(code) (\(captured))")
			try expectEqual(map.button(forKey: captured), button, captured)
		}
		// Printable keys: the capture name of the character, read back by character
		for (code, chars): (UInt16, String) in [(0, "a"), (8, "c"), (42, "\\"), (18, "1"), (24, "="), (33, "[")] {
			guard let captured = KeyNames.name(forCharacter: Character(chars)) else { throw TestFailure(description: "no name for \(chars)") }
			let map = Input.KeyMap(stored: [stored: captured])
			try expectEqual(map.button(keyCode: code, characters: chars), button, "character \(chars)")
		}
		try expectEqual(KeyNames.name(forCharacter: " "), nil, "white space has no name")
		try expectEqual(KeyNames.name(forCharacter: "\u{1b}"), nil, "a control character has no name")
	}

	@MainActor
	static func keyNamesDefaults() throws {
		try expectEqual(KeyNames.defaultKeys.count, 26)
		try expectEqual(Set(KeyNames.defaultKeys.map(\.button)).count, 26, "one entry per button")
		let map = Input.KeyMap()
		for (button, key) in KeyNames.defaultKeys {
			try expectEqual(KeyNames.defaultKey(for: button), key)
			try expectEqual(map.keys[button], key, "button \(button)")
			try expectEqual(map.button(forKey: key), button, key)
		}
		// SettingsUI shows the same defaults
		for button in SettingsUI.KeyMap.buttons {
			try expectEqual(button.defaultKey, KeyNames.defaultKey(for: UInt32(button.value)), button.name)
			try expectEqual(button.storageName, Input.KeyMap.settingName(UInt32(button.value)), button.name)
		}
		try expectEqual(KeyNames.storageName("Right Stick Up"), "right_stick_up")
	}

	static func logDirectoryPath() throws {
		let url = SettingsStore.logDirectory
		try expect(url.path.hasSuffix("Library/Application Support/ChiakiMac/log"), url.path)
		try expect(url.hasDirectoryPath, "a folder URL")
	}

	static func decoderList() throws {
		let list = SettingsStore.availableDecoders
		try expect(list.contains("videotoolbox"), "\(list)")
		try expectEqual(list.first, "none")
		try expectEqual(list.last, "auto")
		try expect(Set(list).isSubset(of: ["none", "vulkan", "videotoolbox", "auto"]), "\(list)")
		try expectEqual(SettingsUI.Decoders.available, list, "the Video tab shows the Core list")
	}
}
