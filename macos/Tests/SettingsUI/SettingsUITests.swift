// Tests of task U: the value rules of the settings screens.

import Foundation
import SwiftUI
import CChiaki
@testable import ChiakiMacCore

enum SettingsUITests {
	static let all: [TestCase] = [
		TestCase("deband preset: only the preset key changes", debandPreset),
		TestCase("sigmoid preset: only the preset key changes", sigmoidPreset),
		TestCase("peak detection preset: only the preset key changes", peakDetectionPreset),
		TestCase("colour mapping preset: only the preset key changes", colorMappingPreset),
		TestCase("export, import into a new store: values equal", exportImportDefaultProfile),
		TestCase("export, import of a named profile", exportImportNamedProfile),
		TestCase("placebo export, import: values equal", exportImportPlacebo),
		TestCase("export and import skip keys that are no settings", exportSkipsOtherKeys),
		TestCase("profile add, switch, delete change the values", profileAddSwitchDelete),
		TestCase("profile rename moves the values", profileRename),
		TestCase("key map: set, default, reset", keyMap),
		TestCase("stream: resolution resets bitrate; slider values", streamValues),
		TestCase("display: peak and contrast modes", displayValues),
		TestCase("video pipeline: each choice writes settings.video_pipeline", videoPipelineChoices),
		TestCase("video pipeline: placebo rows only for placebo", videoPipelinePlaceboRows),
		TestCase("video pipeline: hardware decoder row hidden for native", videoPipelineDecoderRow),
		TestCase("metal screen: the controls cover every metal key", metalControlKeys),
		TestCase("metal screen: each picker and toggle writes its key", metalPickersAndToggles),
		TestCase("metal screen: each slider writes its key", metalSliders),
		TestCase("metal slider: brightness % maps to value / 100", sliderBrightness),
		TestCase("metal slider: contrast log2 maps to 2^x", sliderContrast),
		TestCase("metal slider: saturation % maps to value / 100", sliderSaturation),
		TestCase("metal slider: hue degrees map to radians", sliderHue),
		TestCase("metal slider: gamma log2 maps to 2^x", sliderGamma),
		TestCase("metal slider: temperature K maps to (K - 6500) / 3500", sliderTemperature),
		TestCase("metal slider: deband threshold as is", sliderDebandThreshold),
		TestCase("metal slider: deband radius as is", sliderDebandRadius),
		TestCase("metal slider: deband grain as is", sliderDebandGrain),
		TestCase("metal slider: deband iterations as is", sliderDebandIterations),
		TestCase("metal slider: colour sliders snap to neutral", sliderSnap),
		TestCase("metal screen: Reset to Neutral writes the neutral values", resetColorToNeutral),
		TestCase("metal screen: deband and colour rows show by rule", metalVisibility),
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

	/// All placebo keys and values except `excluded`.
	@MainActor
	static func placeboValues(_ s: SettingsStore, excluding excluded: String) -> NSDictionary {
		NSDictionary(dictionary: s.dictionaryRepresentation().filter {
			$0.key.hasPrefix("placebo_settings.") && $0.key != excluded
		})
	}

	/// Sets the preset to each value in turn. Checks the stored preset key, that no other
	/// placebo key changes (Settings::SetPlacebo*Preset writes only its key), and that the
	/// detail rows show only for Custom (the empty preset).
	@MainActor
	static func checkPreset<P: RawRepresentable & CaseIterable & Equatable>(
		_ s: SettingsStore, key: String, presets: [P],
		set: (P) -> Void, detailsVisible: () -> Bool
	) throws where P.RawValue == String {
		let before = placeboValues(s, excluding: key)
		for preset in presets {
			set(preset)
			let raw = s.rawValue(key) as? String
			if preset.rawValue.isEmpty {
				try expect(raw == nil, "\(key): Custom must remove the key")
				try expect(detailsVisible(), "\(key): details hidden for Custom")
			} else {
				try expectEqual(raw, preset.rawValue, key)
				try expect(!detailsVisible(), "\(key): details shown for \(preset.rawValue)")
			}
			try expect(placeboValues(s, excluding: key).isEqual(before), "\(key): other placebo keys changed")
		}
	}

	// MARK: Presets

	@MainActor
	static func debandPreset() throws {
		try withScratchStore { s in
			s.placeboDebandEnabled = true
			s.placeboDebandIterations = 7
			s.placeboDebandThreshold = 12.5
			s.placeboDebandRadius = 30
			s.placeboDebandGrain = 2.5
			try checkPreset(s, key: "placebo_settings.deband_preset",
				presets: [.default, .none, .default],
				set: { s.placeboDebandPreset = $0 },
				detailsVisible: { SettingsUI.PlaceboVisibility.debandDetails(s) })
			try expectEqual(s.placeboDebandIterations, 7)
			try expectEqual(s.placeboDebandRadius, 30)
			s.placeboDebandEnabled = false
			s.placeboDebandPreset = .none
			try expect(!SettingsUI.PlaceboVisibility.debandDetails(s), "details shown while debanding is off")
		}
	}

	@MainActor
	static func sigmoidPreset() throws {
		try withScratchStore { s in
			s.placeboSigmoidEnabled = true
			s.placeboSigmoidCenter = 0.6
			s.placeboSigmoidSlope = 9.5
			try checkPreset(s, key: "placebo_settings.sigmoid_preset",
				presets: [.default, .none],
				set: { s.placeboSigmoidPreset = $0 },
				detailsVisible: { SettingsUI.PlaceboVisibility.sigmoidDetails(s) })
			try expectEqual(s.placeboSigmoidCenter, 0.6)
			try expectEqual(s.placeboSigmoidSlope, 9.5)
		}
	}

	@MainActor
	static func peakDetectionPreset() throws {
		try withScratchStore { s in
			s.placeboPeakDetectionEnabled = true
			s.placeboPeakDetectionPeakSmoothingPeriod = 40
			s.placeboPeakDetectionSceneThresholdLow = 2
			s.placeboPeakDetectionSceneThresholdHigh = 5
			s.placeboPeakDetectionPeakPercentile = 99.5
			s.placeboPeakDetectionBlackCutoff = 3
			s.placeboPeakDetectionAllowDelayedPeak = true
			try checkPreset(s, key: "placebo_settings.peak_detect_preset",
				presets: [.default, .highQuality, .none],
				set: { s.placeboPeakDetectionPreset = $0 },
				detailsVisible: { SettingsUI.PlaceboVisibility.peakDetectionDetails(s) })
			try expectEqual(s.placeboPeakDetectionPeakSmoothingPeriod, 40)
			try expectEqual(s.placeboPeakDetectionAllowDelayedPeak, true)
		}
	}

	@MainActor
	static func colorMappingPreset() throws {
		try withScratchStore { s in
			s.placeboColorMappingEnabled = true
			s.placeboGamutMappingFunction = .softClip
			s.placeboToneMappingFunction = .reinhard
			s.placeboToneMappingContrastRecovery = 0.5
			try checkPreset(s, key: "placebo_settings.color_map_preset",
				presets: [.highQuality, .default, .none],
				set: { s.placeboColorMappingPreset = $0 },
				detailsVisible: { SettingsUI.PlaceboVisibility.colorMappingDetails(s) })
			try expectEqual(s.placeboGamutMappingFunction, .softClip)
			try expectEqual(s.placeboToneMappingFunction, .reinhard)
		}
	}

	// MARK: Export and import

	@MainActor
	static func fillProfile(_ s: SettingsStore) {
		s.resolutionLocalPS5 = .p720
		s.bitrateLocalPS5 = 25_000
		s.codecLocalPS5 = .h265HDR
		s.audioVolume = 64
		s.packetLossReportedMax = 0.12
		s.disconnectAction = .alwaysSleep
		s.hideCursor = false
		s.decoder = "videotoolbox"
		s.streamMenuShortcut2 = 9
		s.registeredHosts = [RegisteredHost(target: CHIAKI_TARGET_PS5_1, serverNickname: "PS5-Test",
			serverMac: Data([1, 2, 3, 4, 5, 6]), rpRegistKey: Data(repeating: 0xab, count: 16),
			rpKey: Data(repeating: 0x5c, count: 16))]
		s.manualHosts = [ManualHost(id: 0, host: "192.0.2.10")]
		s.hiddenHosts = [HiddenHost(serverMac: Data([9, 8, 7, 6, 5, 4]), serverNickname: "Hidden")]
		s.keyMapping = ["cross": "Space", "ps": "Home"]
	}

	/// The per-profile values without hw_decoder, which the export sets to "auto".
	@MainActor
	static func comparable(_ s: SettingsStore) -> NSDictionary {
		var values = SettingsUI.SettingsTransfer.currentProfileValues(s)
		values[SettingsUI.SettingsTransfer.decoderKey] = nil
		return NSDictionary(dictionary: values)
	}

	static func temporaryFile() -> URL {
		FileManager.default.temporaryDirectory.appendingPathComponent("chiaki-mac-u-\(UUID().uuidString).plist")
	}

	@MainActor
	static func exportImportDefaultProfile() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let file = temporaryFile()
		defer { try? FileManager.default.removeItem(at: file) }

		let source = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		fillProfile(source)
		let expected = comparable(source)
		try expect(expected.count > 10, "too few values to compare")
		try SettingsUI.SettingsTransfer.write(SettingsUI.SettingsTransfer.exportProfile(source), to: file)

		TestEnvironment.clearScratchSuite()
		let target = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		try expect(target.dictionaryRepresentation().isEmpty, "new store is not empty")
		target.audioVolume = 1 // a value the import must replace
		target.showStreamStats = true // a value the import must remove
		SettingsUI.SettingsTransfer.importProfile(try SettingsUI.SettingsTransfer.read(file), into: target)

		try expect(comparable(target).isEqual(expected), "imported values differ from the exported ones")
		try expectEqual(target.decoder, "auto")
		try expectEqual(target.currentProfile, "")
		try expectEqual(target.audioVolume, 64)
		try expectEqual(target.showStreamStats, false)
		try expectEqual(target.registeredHosts.first?.rpKey, Data(repeating: 0x5c, count: 16))
		try expectEqual(target.keyMapping, ["cross": "Space", "ps": "Home"])
	}

	@MainActor
	static func exportImportNamedProfile() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let file = temporaryFile()
		defer { try? FileManager.default.removeItem(at: file) }

		let source = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		source.currentProfile = "Couch"
		fillProfile(source)
		let expected = comparable(source)
		try SettingsUI.SettingsTransfer.write(SettingsUI.SettingsTransfer.exportProfile(source), to: file)

		TestEnvironment.clearScratchSuite()
		let target = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		SettingsUI.SettingsTransfer.importProfile(try SettingsUI.SettingsTransfer.read(file), into: target)
		try expectEqual(target.currentProfile, "Couch")
		try expectEqual(target.profiles, ["Couch"])
		try expect(comparable(target).isEqual(expected), "imported values differ from the exported ones")
		target.currentProfile = ""
		try expectEqual(target.audioVolume, 128) // the default profile is untouched
	}

	@MainActor
	static func exportImportPlacebo() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let file = temporaryFile()
		defer { try? FileManager.default.removeItem(at: file) }

		let source = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		source.initializePlaceboDefaultsIfNeeded()
		source.placeboUpscaler = .fsr
		source.placeboDebandThreshold = 8.5
		source.placeboToneMappingFunction = .bt2390
		let expected = NSDictionary(dictionary: SettingsUI.SettingsTransfer.exportPlacebo(source))
		try SettingsUI.SettingsTransfer.write(SettingsUI.SettingsTransfer.exportPlacebo(source), to: file)

		TestEnvironment.clearScratchSuite()
		let target = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		target.placeboSigmoidSlope = 3 // a value the import must remove
		SettingsUI.SettingsTransfer.importPlacebo(try SettingsUI.SettingsTransfer.read(file), into: target)
		try expect(NSDictionary(dictionary: SettingsUI.SettingsTransfer.exportPlacebo(target)).isEqual(expected),
			"imported placebo values differ")
		try expectEqual(target.placeboUpscaler, .fsr)
		try expectEqual(target.placeboSigmoidSlope, 6.5)
	}

	/// In the app's own domain, AppKit stores window frames and panel paths next to the
	/// settings. Export must leave them out, and import must not remove them.
	@MainActor
	static func exportSkipsOtherKeys() throws {
		try withScratchStore { s in
			s.audioVolume = 70
			s.setRawValue("0 0 800 600", "NSWindow Frame x")
			s.setRawValue("/Users/test", "NSNavLastRootDirectory")
			let exported = SettingsUI.SettingsTransfer.exportProfile(s)
			try expect(exported["NSWindow Frame x"] == nil, "window frame exported")
			try expect(exported["NSNavLastRootDirectory"] == nil, "panel path exported")
			try expectEqual(exported["settings.audio_volume"] as? Int, 70)

			var file = exported
			file["NSWindow Frame y"] = "1 1 1 1"
			file["settings.current_profile"] = "Other"
			SettingsUI.SettingsTransfer.importProfile(file, into: s)
			try expectEqual(s.rawValue("NSWindow Frame x") as? String, "0 0 800 600")
			try expect(s.rawValue("NSWindow Frame y") == nil, "foreign key imported")
			try expectEqual(s.currentProfile, "")
			try expectEqual(s.audioVolume, 70)
		}
	}

	// MARK: Profiles

	@MainActor
	static func profileAddSwitchDelete() throws {
		try withScratchStore { s in
			s.audioVolume = 100
			SettingsUI.Profiles.add("Couch", in: s)
			try expectEqual(s.currentProfile, "Couch")
			try expectEqual(s.profiles, ["Couch"])
			try expectEqual(s.audioVolume, 128) // a new profile starts with the defaults
			s.audioVolume = 50

			SettingsUI.Profiles.switchTo(SettingsUI.Profiles.defaultName, in: s)
			try expectEqual(s.currentProfile, "")
			try expectEqual(s.audioVolume, 100)
			try expectEqual(SettingsUI.Profiles.dialogChoices(s), ["default", "Couch", "create new profile"])

			SettingsUI.Profiles.switchTo("Couch", in: s)
			try expectEqual(s.audioVolume, 50)

			try expect(!SettingsUI.Profiles.isValidNewName("Couch", in: s), "duplicate name accepted")
			try expect(!SettingsUI.Profiles.isValidNewName(" ", in: s), "empty name accepted")
			try expect(!SettingsUI.Profiles.isValidNewName("default", in: s), "\"default\" accepted")

			s.deleteProfile("Couch")
			try expectEqual(s.currentProfile, "")
			try expectEqual(s.profiles, [])
			try expectEqual(s.audioVolume, 100)
			try expect(!s.dictionaryRepresentation().keys.contains { $0.hasPrefix("profile_data.Couch.") },
				"keys of the deleted profile remain")
		}
	}

	@MainActor
	static func profileRename() throws {
		try withScratchStore { s in
			SettingsUI.Profiles.add("Couch", in: s)
			s.audioVolume = 42
			s.keyMapping = ["cross": "Space"]
			SettingsUI.Profiles.add("Desk", in: s)
			SettingsUI.Profiles.switchTo("Couch", in: s)

			try expect(SettingsUI.Profiles.rename("Couch", to: "Sofa", in: s), "rename failed")
			try expectEqual(s.profiles, ["Sofa", "Desk"])
			try expectEqual(s.currentProfile, "Sofa")
			try expectEqual(s.audioVolume, 42)
			try expectEqual(s.keyMapping, ["cross": "Space"])
			try expect(!s.dictionaryRepresentation().keys.contains { $0.hasPrefix("profile_data.Couch.") },
				"keys under the old name remain")
			try expect(!SettingsUI.Profiles.rename("Sofa", to: "Desk", in: s), "rename onto an existing name")
		}
	}

	// MARK: Other value rules

	@MainActor
	static func keyMap() throws {
		try withScratchStore { s in
			let cross = SettingsUI.KeyMap.buttons[0]
			let stickUp = SettingsUI.KeyMap.buttons.first { $0.name == "Left Stick Up" }!
			try expectEqual(SettingsUI.KeyMap.buttons.count, 26)
			try expectEqual(stickUp.storageName, "left_stick_up")
			try expectEqual(SettingsUI.KeyMap.keyName(for: cross, in: s), "Return")
			SettingsUI.KeyMap.set("Space", for: cross, in: s)
			try expectEqual(s.rawValue("keymap.cross") as? String, "Space")
			try expectEqual(SettingsUI.KeyMap.keyName(for: cross, in: s), "Space")
			SettingsUI.KeyMap.reset(in: s)
			try expectEqual(s.keyMapping, [:])
			try expectEqual(KeyNames.name(forCharacter: "a"), "A")
			try expectEqual(KeyNames.name(forCharacter: "\\"), "\\")
		}
	}

	@MainActor
	static func streamValues() throws {
		try withScratchStore { s in
			s.bitrateLocalPS4 = 30_000
			SettingsUI.StreamValues.setResolution(.p1080, \.resolutionLocalPS4, \.bitrateLocalPS4, in: s)
			try expectEqual(s.resolutionLocalPS4, .p1080)
			try expectEqual(s.bitrateLocalPS4, 0)
			try expectEqual(SettingsUI.StreamValues.sliderMbps(stored: 0, resolution: .p1080), 15)
			try expectEqual(SettingsUI.StreamValues.sliderMbps(stored: 25_000, resolution: .p1080), 25)
			try expectEqual(SettingsUI.AudioValues.bufferSliderValue(stored: 0), 5)
			try expectEqual(SettingsUI.AudioValues.bufferStoredValue(slider: 3), 5760)
			try expectEqual(SettingsUI.AudioValues.packetLossPercent(0.05), 5)
			try expectEqual(SettingsUI.Decoders.available.first, "none")
			try expectEqual(SettingsUI.Decoders.available.last, "auto")
			try expectEqual(SettingsUI.Decoders.storedValue(for: "none"), "")
			try expectEqual(SettingsUI.Decoders.selection(for: ""), "none")
		}
	}

	static func displayValues() throws {
		try expectEqual(SettingsUI.DisplayValues.peakMode(0), .auto)
		try expectEqual(SettingsUI.DisplayValues.peakMode(400), .numeric)
		try expectEqual(SettingsUI.DisplayValues.peakValue(for: .numeric), 1000)
		try expectEqual(SettingsUI.DisplayValues.contrastMode(-1), .infinity)
		try expectEqual(SettingsUI.DisplayValues.contrastMode(0), .auto)
		try expectEqual(SettingsUI.DisplayValues.contrastValue(for: .infinity), -1)
		try expectEqual(SettingsUI.DisplayValues.contrastValue(for: .numeric), 1000)
		try expectEqual(SettingsUI.DisplayValues.primaries.count, 18)
		try expectEqual(SettingsUI.DisplayValues.transfers.count, 17)
	}

	// MARK: Video pipeline (task U of docs/native-video)

	@MainActor
	static func videoPipelineChoices() throws {
		try withScratchStore { s in
			let choices = SettingsUI.VideoPipelineValues.choices
			try expectEqual(choices.map(\.value), SettingsStore.VideoPipeline.allCases)
			try expectEqual(Set(choices.map(\.label)).count, choices.count)
			let binding = Bindable(s).videoPipeline
			try expectEqual(binding.wrappedValue, .placebo)
			let raw = ["ffmpeg-metal", "native", "placebo"]
			for (value, expected) in zip([SettingsStore.VideoPipeline.ffmpegMetal, .native, .placebo], raw) {
				binding.wrappedValue = value
				try expectEqual(s.rawValue("settings.video_pipeline") as? String, expected)
				try expectEqual(s.videoPipeline, value)
			}
		}
	}

	@MainActor
	static func videoPipelinePlaceboRows() throws {
		try withScratchStore { s in
			try expect(SettingsUI.VideoPipelineValues.showsPlaceboRows(s), "placebo rows hidden by default")
			s.videoPipeline = .ffmpegMetal
			try expect(!SettingsUI.VideoPipelineValues.showsPlaceboRows(s), "placebo rows shown for ffmpeg-metal")
			s.videoPipeline = .native
			try expect(!SettingsUI.VideoPipelineValues.showsPlaceboRows(s), "placebo rows shown for native")
			s.videoPipeline = .placebo
			try expect(SettingsUI.VideoPipelineValues.showsPlaceboRows(s), "placebo rows hidden for placebo")
		}
	}

	@MainActor
	static func videoPipelineDecoderRow() throws {
		try withScratchStore { s in
			try expect(SettingsUI.VideoPipelineValues.showsHardwareDecoder(s), "decoder row hidden for placebo")
			s.videoPipeline = .ffmpegMetal
			try expect(SettingsUI.VideoPipelineValues.showsHardwareDecoder(s), "decoder row hidden for ffmpeg-metal")
			s.videoPipeline = .native
			try expect(!SettingsUI.VideoPipelineValues.showsHardwareDecoder(s), "decoder row shown for native")
			// The zero-copy setting stays (task X removes it with FFmpeg)
			try expectEqual(s.useZeroCopy, true)
		}
	}

	// MARK: Metal renderer screen (task U of docs/native-video)

	@MainActor
	static func metalControlKeys() throws {
		let keys = SettingsUI.MetalValues.controlKeys
		try expectEqual(keys.count, Set(keys).count)
		try expectEqual(Set(keys), Set(SettingsStore.metalSettingKeys))
		try expectEqual(SettingsUI.MetalValues.upscalers.map(\.value), SettingsStore.MetalUpscaler.allCases)
		try expectEqual(SettingsUI.MetalValues.downscalers.map(\.value), SettingsStore.MetalDownscaler.allCases)
		try expectEqual(SettingsUI.MetalValues.debandPresets.map(\.value), SettingsStore.MetalDebandPreset.allCases)
	}

	@MainActor
	static func metalPickersAndToggles() throws {
		try withScratchStore { s in
			let b = Bindable(s)
			for choice in SettingsUI.MetalValues.upscalers.reversed() {
				b.metalUpscaler.wrappedValue = choice.value
				try expectEqual(s.rawValue("metal_settings.upscaler") as? String, choice.value.rawValue)
			}
			for choice in SettingsUI.MetalValues.downscalers.reversed() {
				b.metalDownscaler.wrappedValue = choice.value
				try expectEqual(s.rawValue("metal_settings.downscaler") as? String, choice.value.rawValue)
			}
			for choice in SettingsUI.MetalValues.debandPresets.reversed() {
				b.metalDebandPreset.wrappedValue = choice.value
				try expectEqual(s.rawValue("metal_settings.deband_preset") as? String, choice.value.rawValue)
			}
			try expectEqual(s.rawValue("metal_settings.upscaler") as? String, "metalfx")
			try expectEqual(s.rawValue("metal_settings.deband_preset") as? String, "none")
			b.metalDebandEnabled.wrappedValue = false
			try expectEqual(s.rawValue("metal_settings.deband") as? Bool, false)
			b.metalColorAdjustmentEnabled.wrappedValue = false
			try expectEqual(s.rawValue("metal_settings.color_adjustment") as? Bool, false)
			// The Metal controls leave the placebo keys alone (C6).
			try expect(!s.dictionaryRepresentation().keys.contains { $0.hasPrefix("placebo_settings.") },
				"a metal control wrote a placebo key")
		}
	}

	@MainActor
	static func metalSliders() throws {
		try withScratchStore { s in
			for spec in SettingsUI.MetalValues.debandSliders + SettingsUI.MetalValues.colorSliders {
				try expect(spec.range.lowerBound < spec.range.upperBound, "\(spec.key): empty range")
				try expect(spec.range.contains(spec.neutral), "\(spec.key): neutral outside the range")
				let binding = spec.uiBinding(s)
				binding.wrappedValue = spec.range.upperBound
				try expect(s.rawValue(spec.key) != nil, "\(spec.key): not written")
				try expectClose(binding.wrappedValue, spec.range.upperBound, "\(spec.key)")
			}
			let p = s.metalRenderParams()
			try expectEqual(p.deband_threshold, 20)
			try expectEqual(p.deband_radius, 64)
			try expectEqual(p.brightness, Float(0.25))
			try expectEqual(p.saturation, 2)
			try expectClose(Double(p.hue), .pi / 6, "hue", tolerance: 1e-6)
			try expectEqual(p.temperature, Float(0.8))
		}
	}

	static func expectClose(_ a: Double, _ b: Double, _ what: String, tolerance: Double = 1e-9) throws {
		try expect(abs(a - b) <= tolerance, "\(what): \(a) is not \(b)")
	}

	static func slider(_ key: String) throws -> SettingsUI.MetalValues.Slider {
		let all = SettingsUI.MetalValues.debandSliders + SettingsUI.MetalValues.colorSliders
		guard let spec = all.first(where: { $0.key == "metal_settings.\(key)" }) else {
			throw TestFailure(description: "no slider for \(key)")
		}
		return spec
	}

	/// The checks of one slider mapping:
	/// - each (UI, stored) pair: UI → stored → UI round trip;
	/// - the stored neutral (or default) shows as the UI neutral;
	/// - the UI neutral stores the stored neutral;
	/// - each (stored, UI) out-of-range pair shows clamped and the stored value stays.
	@MainActor
	static func checkSlider(_ key: String, storedNeutral: Double, pairs: [(ui: Double, stored: Double)],
		clamped: [(stored: Double, ui: Double)], texts: [(ui: Double, text: String)]) throws {
		let spec = try slider(key)
		try withScratchStore { s in
			let binding = spec.uiBinding(s)
			try expectClose(binding.wrappedValue, spec.neutral, "\(key): default does not show as neutral")
			try expectClose(spec.toStored(spec.neutral), storedNeutral, "\(key): neutral does not store neutral")
			for (ui, stored) in pairs {
				binding.wrappedValue = ui
				let raw = s.rawValue(spec.key)
				let value = (raw as? Double) ?? (raw as? Int).map(Double.init) ?? .nan
				try expectClose(value, stored, "\(key): UI \(ui) stored")
				try expectClose(binding.wrappedValue, ui, "\(key): stored \(stored) shows")
			}
			for (stored, ui) in clamped {
				s.setRawValue(stored, spec.key)
				try expectClose(binding.wrappedValue, ui, "\(key): stored \(stored) shows")
				try expectEqual(s.rawValue(spec.key) as? Double, stored)
			}
			for (ui, text) in texts {
				try expectEqual(spec.text(ui), text)
			}
		}
	}

	@MainActor
	static func sliderBrightness() throws {
		try checkSlider("color_adjustment_brightness", storedNeutral: 0,
			pairs: [(5, 0.05), (-25, -0.25), (25, 0.25), (0, 0)],
			clamped: [(1.0, 25), (-0.5, -25)],
			texts: [(5, "+5 %"), (-10, "\u{2212}10 %"), (0, "0 %")])
	}

	@MainActor
	static func sliderContrast() throws {
		try checkSlider("color_adjustment_contrast", storedNeutral: 1,
			pairs: [(1, 2), (-1, 0.5), (0.5, 2.0.squareRoot()), (0, 1)],
			clamped: [(100.0, 1), (0.0, -1), (0.1, -1)],
			texts: [(log2(1.25), "1.25\u{00D7}"), (0, "1.00\u{00D7}")])
	}

	@MainActor
	static func sliderSaturation() throws {
		try checkSlider("color_adjustment_saturation", storedNeutral: 1,
			pairs: [(150, 1.5), (0, 0), (200, 2), (100, 1)],
			clamped: [(100.0, 200)],
			texts: [(150, "150 %")])
	}

	@MainActor
	static func sliderHue() throws {
		try checkSlider("color_adjustment_hue", storedNeutral: 0,
			pairs: [(-10, -10 * .pi / 180), (30, .pi / 6), (-30, -.pi / 6), (0, 0)],
			// the old 0 … 2π range: 6.0 rad is −16.2°, π is outside ±30°
			clamped: [(6.0, (6.0 - 2 * .pi) * 180 / .pi), (3.14, 30)],
			texts: [(-10, "\u{2212}10\u{00B0}"), (12, "+12\u{00B0}")])
	}

	@MainActor
	static func sliderGamma() throws {
		try checkSlider("color_adjustment_gamma", storedNeutral: 1,
			pairs: [(1, 2), (-1, 0.5), (-0.5, 0.5.squareRoot()), (0, 1)],
			clamped: [(100.0, 1), (0.0, -1)],
			texts: [(1, "2.00\u{00D7}")])
	}

	@MainActor
	static func sliderTemperature() throws {
		try checkSlider("color_adjustment_temperature", storedNeutral: 0,
			pairs: [(7200, 0.2), (4500, -2000.0 / 3500), (9300, 0.8), (6500, 0)],
			clamped: [(5.286, 9300), (-1.143, 4500)],
			texts: [(7200, "7200 K")])
	}

	@MainActor
	static func sliderDebandThreshold() throws {
		try checkSlider("deband_threshold", storedNeutral: 3,
			pairs: [(7.5, 7.5), (0, 0), (20, 20)],
			clamped: [(1000.0, 20)], texts: [(7.5, "7.5")])
	}

	@MainActor
	static func sliderDebandRadius() throws {
		try checkSlider("deband_radius", storedNeutral: 16,
			pairs: [(32, 32), (0, 0), (64, 64)],
			clamped: [(1000.0, 64)], texts: [(32, "32 px")])
	}

	@MainActor
	static func sliderDebandGrain() throws {
		try checkSlider("deband_grain", storedNeutral: 4,
			pairs: [(8, 8), (0, 0), (32, 32)],
			clamped: [(1000.0, 32)], texts: [(8, "8.0")])
	}

	@MainActor
	static func sliderDebandIterations() throws {
		try checkSlider("deband_iterations", storedNeutral: 1,
			pairs: [(3, 3), (0, 0), (16, 16)],
			clamped: [], texts: [(3, "3")])
	}

	@MainActor
	static func sliderSnap() throws {
		try withScratchStore { s in
			for spec in SettingsUI.MetalValues.colorSliders {
				try expect(spec.snaps, "\(spec.key) does not snap")
				let band = 0.02 * (spec.range.upperBound - spec.range.lowerBound)
				let binding = spec.uiBinding(s)
				binding.wrappedValue = spec.neutral + band * 0.9
				try expectClose(binding.wrappedValue, spec.neutral, "\(spec.key): no snap inside the band")
				let outside = spec.neutral - band * 1.5
				binding.wrappedValue = outside
				try expectClose(binding.wrappedValue, outside, "\(spec.key): snap outside the band", tolerance: 1e-6)
			}
			for spec in SettingsUI.MetalValues.debandSliders {
				try expect(!spec.snaps, "\(spec.key) snaps")
			}
		}
	}

	@MainActor
	static func resetColorToNeutral() throws {
		try withScratchStore { s in
			for spec in SettingsUI.MetalValues.colorSliders {
				spec.uiBinding(s).wrappedValue = spec.range.upperBound
			}
			SettingsUI.MetalValues.resetColorToNeutral(s)
			try expectEqual(s.rawValue("metal_settings.color_adjustment_brightness") as? Double, 0)
			try expectEqual(s.rawValue("metal_settings.color_adjustment_contrast") as? Double, 1)
			try expectEqual(s.rawValue("metal_settings.color_adjustment_saturation") as? Double, 1)
			try expectEqual(s.rawValue("metal_settings.color_adjustment_hue") as? Double, 0)
			try expectEqual(s.rawValue("metal_settings.color_adjustment_gamma") as? Double, 1)
			try expectEqual(s.rawValue("metal_settings.color_adjustment_temperature") as? Double, 0)
			for spec in SettingsUI.MetalValues.colorSliders {
				try expectClose(spec.uiBinding(s).wrappedValue, spec.neutral, "\(spec.key) after reset")
			}
		}
	}

	@MainActor
	static func metalVisibility() throws {
		try withScratchStore { s in
			try expect(SettingsUI.MetalValues.debandDetails(s), "deband sliders hidden by default")
			try expect(SettingsUI.MetalValues.colorDetails(s), "colour sliders hidden by default")
			s.metalDebandPreset = .default
			try expect(!SettingsUI.MetalValues.debandDetails(s), "deband sliders shown for the Default preset")
			s.metalDebandPreset = .none
			s.metalDebandEnabled = false
			try expect(!SettingsUI.MetalValues.debandDetails(s), "deband sliders shown while debanding is off")
			s.metalColorAdjustmentEnabled = false
			try expect(!SettingsUI.MetalValues.colorDetails(s), "colour sliders shown while adjustment is off")

			try expect(!SettingsUI.VideoPipelineValues.showsMetalRows(s), "metal row shown for placebo")
			s.videoPipeline = .native
			try expect(SettingsUI.VideoPipelineValues.showsMetalRows(s), "metal row hidden for native")
			try expect(!SettingsUI.VideoPipelineValues.needsHardwareDecoder(s), "decoder note shown for native")
			s.videoPipeline = .ffmpegMetal
			try expect(SettingsUI.VideoPipelineValues.showsMetalRows(s), "metal row hidden for ffmpeg-metal")
			s.decoder = ""
			try expect(SettingsUI.VideoPipelineValues.needsHardwareDecoder(s), "decoder note hidden for none")
			s.decoder = "auto"
			try expect(!SettingsUI.VideoPipelineValues.needsHardwareDecoder(s), "decoder note shown for auto")
		}
	}
}
