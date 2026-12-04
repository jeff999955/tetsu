// Settings of the native video path (docs/native-video/README.md, C5 and C6).
//
// - `videoPipeline` (key `settings.video_pipeline`) chooses the video path. Session reads it
//   (macos/Sources/Session/VideoPath.swift); `CHIAKI_MAC_VIDEO_PIPELINE` overrides it there.
// - The Metal renderer settings are the ones that VD8 keeps. Their keys have the prefix
//   `metal_settings.` and belong to the current profile. The app writes them, Qt never did,
//   so the values use plain plist types: strings for the enums, Bool, Int and Double.
// - vsync and the zoom factor are not new settings: the Metal path reads the existing
//   `vSyncEnabled` (`settings.vsync`) and `sZoomFactor` (`settings.zoom_factor`).
// - The placebo keys stay untouched (task X decides in wave 3).

import Foundation
import CChiakiMetalRender

extension SettingsStore {
	// MARK: Types

	/// The video path (C5).
	public enum VideoPipeline: String, CaseIterable, Sendable {
		/// FFmpeg + libplacebo (Vulkan, MoltenVK). The default until CHECKLIST passes.
		case placebo
		/// FFmpeg + the frame adapter + the Metal renderer.
		case ffmpegMetal = "ffmpeg-metal"
		/// The VideoToolbox decoder + the Metal renderer.
		case native
	}

	/// `ChiakiMtlUpscaler`, in the order of the C enum.
	public enum MetalUpscaler: String, CaseIterable, Sendable {
		case metalfx, lanczos, bilinear

		public var cValue: Int32 {
			switch self {
			case .metalfx: Int32(CHIAKI_MTL_UPSCALER_METALFX.rawValue)
			case .lanczos: Int32(CHIAKI_MTL_UPSCALER_LANCZOS.rawValue)
			case .bilinear: Int32(CHIAKI_MTL_UPSCALER_BILINEAR.rawValue)
			}
		}
	}

	/// `ChiakiMtlDownscaler`, in the order of the C enum.
	public enum MetalDownscaler: String, CaseIterable, Sendable {
		case lanczos, bilinear

		public var cValue: Int32 {
			switch self {
			case .lanczos: Int32(CHIAKI_MTL_DOWNSCALER_LANCZOS.rawValue)
			case .bilinear: Int32(CHIAKI_MTL_DOWNSCALER_BILINEAR.rawValue)
			}
		}
	}

	/// `ChiakiMtlDebandPreset`: none uses the four deband values, default uses libplacebo's.
	public enum MetalDebandPreset: String, CaseIterable, Sendable {
		case none, `default`

		public var cValue: Int32 {
			switch self {
			case .none: Int32(CHIAKI_MTL_DEBAND_PRESET_NONE.rawValue)
			case .default: Int32(CHIAKI_MTL_DEBAND_PRESET_DEFAULT.rawValue)
			}
		}
	}

	// MARK: Keys

	/// Every key of this file, without the profile prefix (for tests).
	public nonisolated static let metalSettingKeys: [String] = [
		"settings.video_pipeline",
		"metal_settings.upscaler",
		"metal_settings.downscaler",
		"metal_settings.deband",
		"metal_settings.deband_preset",
		"metal_settings.deband_iterations",
		"metal_settings.deband_threshold",
		"metal_settings.deband_radius",
		"metal_settings.deband_grain",
		"metal_settings.color_adjustment",
		"metal_settings.color_adjustment_brightness",
		"metal_settings.color_adjustment_contrast",
		"metal_settings.color_adjustment_saturation",
		"metal_settings.color_adjustment_hue",
		"metal_settings.color_adjustment_gamma",
		"metal_settings.color_adjustment_temperature",
	]

	// MARK: Path switch (C5)

	/// The stored video path. An unknown value gives `.placebo`.
	public var videoPipeline: VideoPipeline {
		get { readEnum("settings.video_pipeline", default: VideoPipeline.placebo) }
		set { writeEnum(newValue, "settings.video_pipeline") }
	}

	// MARK: Scalers

	public var metalUpscaler: MetalUpscaler {
		get { readEnum("metal_settings.upscaler", default: MetalUpscaler.metalfx) }
		set { writeEnum(newValue, "metal_settings.upscaler") }
	}

	public var metalDownscaler: MetalDownscaler {
		get { readEnum("metal_settings.downscaler", default: MetalDownscaler.lanczos) }
		set { writeEnum(newValue, "metal_settings.downscaler") }
	}

	// MARK: Deband

	public var metalDebandEnabled: Bool {
		get { readBool("metal_settings.deband", default: true) }
		set { write(newValue, "metal_settings.deband") }
	}

	public var metalDebandPreset: MetalDebandPreset {
		get { readEnum("metal_settings.deband_preset", default: MetalDebandPreset.none) }
		set { writeEnum(newValue, "metal_settings.deband_preset") }
	}

	public var metalDebandIterations: Int {
		get { readInt("metal_settings.deband_iterations", default: 1) }
		set { write(newValue, "metal_settings.deband_iterations") }
	}

	public var metalDebandThreshold: Double {
		get { readDouble("metal_settings.deband_threshold", default: 3.0) }
		set { write(newValue, "metal_settings.deband_threshold") }
	}

	public var metalDebandRadius: Double {
		get { readDouble("metal_settings.deband_radius", default: 16.0) }
		set { write(newValue, "metal_settings.deband_radius") }
	}

	public var metalDebandGrain: Double {
		get { readDouble("metal_settings.deband_grain", default: 4.0) }
		set { write(newValue, "metal_settings.deband_grain") }
	}

	// MARK: Colour adjustment

	public var metalColorAdjustmentEnabled: Bool {
		get { readBool("metal_settings.color_adjustment", default: true) }
		set { write(newValue, "metal_settings.color_adjustment") }
	}

	public var metalBrightness: Double {
		get { readDouble("metal_settings.color_adjustment_brightness", default: 0.0) }
		set { write(newValue, "metal_settings.color_adjustment_brightness") }
	}

	public var metalContrast: Double {
		get { readDouble("metal_settings.color_adjustment_contrast", default: 1.0) }
		set { write(newValue, "metal_settings.color_adjustment_contrast") }
	}

	public var metalSaturation: Double {
		get { readDouble("metal_settings.color_adjustment_saturation", default: 1.0) }
		set { write(newValue, "metal_settings.color_adjustment_saturation") }
	}

	public var metalHue: Double {
		get { readDouble("metal_settings.color_adjustment_hue", default: 0.0) }
		set { write(newValue, "metal_settings.color_adjustment_hue") }
	}

	public var metalGamma: Double {
		get { readDouble("metal_settings.color_adjustment_gamma", default: 1.0) }
		set { write(newValue, "metal_settings.color_adjustment_gamma") }
	}

	public var metalTemperature: Double {
		get { readDouble("metal_settings.color_adjustment_temperature", default: 0.0) }
		set { write(newValue, "metal_settings.color_adjustment_temperature") }
	}

	// MARK: Renderer parameters

	/// The parameters of `chiaki_mtl_renderer_create` and `_set_params`.
	public func metalRenderParams() -> ChiakiMtlRenderParams {
		var p = ChiakiMtlRenderParams()
		p.upscaler = metalUpscaler.cValue
		p.downscaler = metalDownscaler.cValue
		p.deband_enabled = metalDebandEnabled
		p.deband_preset = metalDebandPreset.cValue
		p.deband_iterations = Int32(clamping: metalDebandIterations)
		p.deband_threshold = Float(metalDebandThreshold)
		p.deband_radius = Float(metalDebandRadius)
		p.deband_grain = Float(metalDebandGrain)
		p.color_adjustment_enabled = metalColorAdjustmentEnabled
		p.brightness = Float(metalBrightness)
		p.contrast = Float(metalContrast)
		p.saturation = Float(metalSaturation)
		p.hue = Float(metalHue)
		p.gamma = Float(metalGamma)
		p.temperature = Float(metalTemperature)
		p.vsync_enabled = vSyncEnabled
		p.zoom_factor = Float(sZoomFactor)
		return p
	}
}
