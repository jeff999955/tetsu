// Tests of the native video settings (docs/native-video/README.md, CON-405 and CON-406):
// SettingsStore+Metal.swift. They use the scratch settings domain only.

import Foundation
import CChiakiMetalRender
@testable import ChiakiMacCore

enum MetalSettingsTests {
	static let all: [TestCase] = [
		TestCase("metal settings: defaults of every key (DEC-408)", defaults),
		TestCase("metal settings: metalRenderParams() defaults", renderParamsDefaults),
		TestCase("metal settings: written values reach metalRenderParams()", renderParamsValues),
		TestCase("metal settings: old pipeline key unused; unknown values", pipelineValues),
		TestCase("metal settings: keys belong to the current profile", profileScope),
		TestCase("metal settings: VideoToolbox super resolution upscaler round trip", superResolutionValue),
	]
	// Task TSK-501 does not own the test runner (Tests/Runner/main.swift): the super resolution
	// renderer tests (Tests/Stream/SuperResolutionTests.swift) run with this area.
	+ SuperResolutionTests.all

	@MainActor
	static func withScratchStore(_ body: (SettingsStore) throws -> Void) throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let store = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		try expect(store.dictionaryRepresentation().isEmpty, "scratch domain is not empty")
		try body(store)
	}

	@MainActor
	static func defaults() throws {
		try withScratchStore { s in
			try expectEqual(s.metalUpscaler, .metalfx)
			try expectEqual(s.metalDownscaler, .lanczos)
			try expectEqual(s.metalDebandEnabled, true)
			try expectEqual(s.metalDebandPreset, .none)
			try expectEqual(s.metalDebandIterations, 1)
			try expectEqual(s.metalDebandThreshold, 3.0)
			try expectEqual(s.metalDebandRadius, 16.0)
			try expectEqual(s.metalDebandGrain, 4.0)
			try expectEqual(s.metalColorAdjustmentEnabled, true)
			try expectEqual(s.metalBrightness, 0.0)
			try expectEqual(s.metalContrast, 1.0)
			try expectEqual(s.metalSaturation, 1.0)
			try expectEqual(s.metalHue, 0.0)
			try expectEqual(s.metalGamma, 1.0)
			try expectEqual(s.metalTemperature, 0.0)
			try expect(s.dictionaryRepresentation().isEmpty, "a getter wrote a key")
			try expectEqual(SettingsStore.metalSettingKeys.count, 15)
			try expect(SettingsStore.metalSettingKeys.allSatisfy { $0.hasPrefix("metal_settings.") },
				"a key without the metal_settings. prefix")
		}
	}

	@MainActor
	static func renderParamsDefaults() throws {
		try withScratchStore { s in
			let p = s.metalRenderParams()
			try expectEqual(p.upscaler, Int32(CHIAKI_MTL_UPSCALER_METALFX.rawValue))
			try expectEqual(p.downscaler, Int32(CHIAKI_MTL_DOWNSCALER_LANCZOS.rawValue))
			try expectEqual(p.deband_enabled, true)
			try expectEqual(p.deband_preset, Int32(CHIAKI_MTL_DEBAND_PRESET_NONE.rawValue))
			try expectEqual(p.deband_iterations, 1)
			try expectEqual(p.deband_threshold, 3.0)
			try expectEqual(p.deband_radius, 16.0)
			try expectEqual(p.deband_grain, 4.0)
			try expectEqual(p.color_adjustment_enabled, true)
			try expectEqual(p.brightness, 0.0)
			try expectEqual(p.contrast, 1.0)
			try expectEqual(p.saturation, 1.0)
			try expectEqual(p.hue, 0.0)
			try expectEqual(p.gamma, 1.0)
			try expectEqual(p.temperature, 0.0)
			try expectEqual(p.vsync_enabled, false)
			try expectEqual(p.zoom_factor, -1.0)
		}
	}

	@MainActor
	static func renderParamsValues() throws {
		try withScratchStore { s in
			s.metalUpscaler = .bilinear
			s.metalDownscaler = .bilinear
			s.metalDebandEnabled = false
			s.metalDebandPreset = .default
			s.metalDebandIterations = 3
			s.metalDebandThreshold = 5.5
			s.metalDebandRadius = 8.0
			s.metalDebandGrain = 2.0
			s.metalColorAdjustmentEnabled = false
			s.metalBrightness = 0.25
			s.metalContrast = 1.5
			s.metalSaturation = 0.5
			s.metalHue = 0.125
			s.metalGamma = 2.0
			s.metalTemperature = -0.5
			s.vSyncEnabled = true
			s.sZoomFactor = 1.25
			let p = s.metalRenderParams()
			try expectEqual(p.upscaler, Int32(CHIAKI_MTL_UPSCALER_BILINEAR.rawValue))
			try expectEqual(p.downscaler, Int32(CHIAKI_MTL_DOWNSCALER_BILINEAR.rawValue))
			try expectEqual(p.deband_enabled, false)
			try expectEqual(p.deband_preset, Int32(CHIAKI_MTL_DEBAND_PRESET_DEFAULT.rawValue))
			try expectEqual(p.deband_iterations, 3)
			try expectEqual(p.deband_threshold, 5.5)
			try expectEqual(p.deband_radius, 8.0)
			try expectEqual(p.deband_grain, 2.0)
			try expectEqual(p.color_adjustment_enabled, false)
			try expectEqual(p.brightness, 0.25)
			try expectEqual(p.contrast, 1.5)
			try expectEqual(p.saturation, 0.5)
			try expectEqual(p.hue, 0.125)
			try expectEqual(p.gamma, 2.0)
			try expectEqual(p.temperature, -0.5)
			try expectEqual(p.vsync_enabled, true)
			try expectEqual(p.zoom_factor, 1.25)
			// The stored encoding: enum strings
			try expectEqual(s.rawValue("metal_settings.upscaler") as? String, "bilinear")
			try expectEqual(s.rawValue("metal_settings.deband_preset") as? String, "default")
		}
	}

	@MainActor
	static func pipelineValues() throws {
		try withScratchStore { s in
			// An old stored pipeline value stays in the domain (DEC-409) and changes nothing
			s.setRawValue("old-value", "settings.video_pipeline")
			try expectEqual(Session.videoPipelineLogLine, "Video pipeline: native")
			try expectEqual(s.rawValue("settings.video_pipeline") as? String, "old-value")
			s.setRawValue("warp", "metal_settings.upscaler")
			try expectEqual(s.metalUpscaler, .metalfx)
		}
	}

	@MainActor
	static func profileScope() throws {
		try withScratchStore { s in
			s.currentProfile = "Couch"
			s.metalUpscaler = .lanczos
			let keys = s.dictionaryRepresentation().keys
			try expect(keys.contains("profile_data.Couch.metal_settings.upscaler"), "keys: \(keys.sorted())")
			s.currentProfile = ""
			try expectEqual(s.metalUpscaler, .metalfx)
		}
	}

	/// The upscaler `vt_super_resolution` (docs/super-resolution/): stored as that string, read
	/// back, and given to the renderer as CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION (3). An
	/// unknown stored value still gives MetalFX.
	@MainActor
	static func superResolutionValue() throws {
		try withScratchStore { s in
			try expectEqual(CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION.rawValue, 3)
			s.metalUpscaler = .vtSuperResolution
			try expectEqual(s.rawValue("metal_settings.upscaler") as? String, "vt_super_resolution")
			try expectEqual(s.metalUpscaler, .vtSuperResolution)
			try expectEqual(s.metalRenderParams().upscaler, Int32(CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION.rawValue))
			s.setRawValue("vt_super_resolution", "metal_settings.upscaler")
			try expectEqual(s.metalUpscaler, .vtSuperResolution)
			s.setRawValue("super_resolution", "metal_settings.upscaler")
			try expectEqual(s.metalUpscaler, .metalfx)
			try expectEqual(s.metalRenderParams().upscaler, Int32(CHIAKI_MTL_UPSCALER_METALFX.rawValue))
		}
	}
}
