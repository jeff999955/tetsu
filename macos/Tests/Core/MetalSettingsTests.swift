// Tests of the native video settings (docs/native-video/README.md, C5 and C6):
// SettingsStore+Metal.swift. They use the scratch settings domain only.

import Foundation
import CChiakiMetalRender
@testable import ChiakiMacCore

enum MetalSettingsTests {
	static let all: [TestCase] = [
		TestCase("metal settings: defaults of every key (VD8)", defaults),
		TestCase("metal settings: metalRenderParams() defaults", renderParamsDefaults),
		TestCase("metal settings: written values reach metalRenderParams()", renderParamsValues),
		TestCase("metal settings: video pipeline values and unknown value", pipelineValues),
		TestCase("metal settings: keys belong to the current profile", profileScope),
	]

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
			try expectEqual(s.videoPipeline, .placebo)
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
			try expectEqual(SettingsStore.metalSettingKeys.count, 16)
			try expect(SettingsStore.metalSettingKeys.allSatisfy {
				$0 == "settings.video_pipeline" || $0.hasPrefix("metal_settings.")
			}, "a key without the metal_settings. prefix")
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
			try expectEqual(SettingsStore.VideoPipeline.allCases.map(\.rawValue), ["placebo", "ffmpeg-metal", "native"])
			s.videoPipeline = .native
			try expectEqual(s.rawValue("settings.video_pipeline") as? String, "native")
			try expectEqual(s.videoPipeline, .native)
			s.videoPipeline = .ffmpegMetal
			try expectEqual(s.rawValue("settings.video_pipeline") as? String, "ffmpeg-metal")
			s.setRawValue("vulkan", "settings.video_pipeline")
			try expectEqual(s.videoPipeline, .placebo)
			s.setRawValue("warp", "metal_settings.upscaler")
			try expectEqual(s.metalUpscaler, .metalfx)
		}
	}

	@MainActor
	static func profileScope() throws {
		try withScratchStore { s in
			s.currentProfile = "Couch"
			s.metalUpscaler = .lanczos
			s.videoPipeline = .native
			let keys = s.dictionaryRepresentation().keys
			try expect(keys.contains("profile_data.Couch.metal_settings.upscaler"), "keys: \(keys.sorted())")
			try expect(keys.contains("profile_data.Couch.settings.video_pipeline"), "keys: \(keys.sorted())")
			s.currentProfile = ""
			try expectEqual(s.metalUpscaler, .metalfx)
			try expectEqual(s.videoPipeline, .placebo)
		}
	}
}
