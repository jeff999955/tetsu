// The "Metal Renderer Settings" screen: the settings that VD8 keeps for the Metal path
// (docs/native-video/README.md, C6 and VD8). The Video tab opens it for the ffmpeg-metal and
// native pipelines.
//
// The other kept settings already have a control, so this screen does not repeat them:
// vertical sync (Video tab), display mode and zoom factor (stream menu), stream stats
// (Audio/Wi-Fi tab).

import SwiftUI

extension SettingsUI {
	struct MetalSettingsView: View {
		@Bindable var settings: SettingsStore

		var body: some View {
			Form {
				Section("Scaling") {
					Row("Upscaler:", default: "(MetalFX)") {
						Picker("", selection: $settings.metalUpscaler) {
							ForEach(MetalValues.upscalers, id: \.value) { choice in
								Text(choice.label).tag(choice.value)
							}
						}
					}
					Row("Downscaler:", default: "(Lanczos)") {
						Picker("", selection: $settings.metalDownscaler) {
							ForEach(MetalValues.downscalers, id: \.value) { choice in
								Text(choice.label).tag(choice.value)
							}
						}
					}
				}
				Section("Debanding") {
					Row("Deband Enabled:", default: "(Checked)") {
						Toggle("", isOn: $settings.metalDebandEnabled)
						Text("Enable Debanding")
					}
					if settings.metalDebandEnabled {
						Row("Deband Preset:", default: "(Custom)") {
							Picker("", selection: $settings.metalDebandPreset) {
								ForEach(MetalValues.debandPresets, id: \.value) { choice in
									Text(choice.label).tag(choice.value)
								}
							}
						}
					}
					if MetalValues.debandDetails(settings) {
						sliders(MetalValues.debandSliders)
					}
				}
				Section {
					Row("Color Adjustment Enabled:", default: "(Checked)") {
						Toggle("", isOn: $settings.metalColorAdjustmentEnabled)
						Text("Enable Color Adjustment")
					}
					if MetalValues.colorDetails(settings) {
						sliders(MetalValues.colorSliders)
					}
				} header: {
					Text("Color Adjustment")
				} footer: {
					Text("Vertical sync is in the Video tab. Display mode and zoom are in the stream menu.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
			.formStyle(.grouped)
		}

		private func sliders(_ specs: [MetalValues.Slider]) -> some View {
			ForEach(specs, id: \.key) { spec in
				SliderRow(spec.title, value: spec.binding(settings), in: spec.range, step: spec.step,
					default: spec.defaultText) { fixed($0, spec.decimals) }
			}
		}
	}

	/// The choices, sliders and rules of the Metal renderer screen.
	enum MetalValues {
		struct Choice<Value: Hashable & Sendable>: Sendable {
			let value: Value
			let label: String
		}

		/// One slider: its stored key (without the profile prefix) and its binding.
		struct Slider: Sendable {
			let title: String
			let key: String
			let range: ClosedRange<Double>
			let step: Double
			let defaultText: String
			let decimals: Int
			let binding: @MainActor @Sendable (SettingsStore) -> Binding<Double>
		}

		/// VD7: MetalFX spatial is the default, MPS Lanczos the second choice.
		static let upscalers: [Choice<SettingsStore.MetalUpscaler>] = [
			Choice(value: .metalfx, label: "MetalFX Spatial"),
			Choice(value: .lanczos, label: "Lanczos"),
			Choice(value: .bilinear, label: "Bilinear"),
		]
		static let downscalers: [Choice<SettingsStore.MetalDownscaler>] = [
			Choice(value: .lanczos, label: "Lanczos"),
			Choice(value: .bilinear, label: "Bilinear"),
		]
		/// "Custom" uses the four deband sliders, "Default" uses libplacebo's values.
		static let debandPresets: [Choice<SettingsStore.MetalDebandPreset>] = [
			Choice(value: .none, label: "Custom"),
			Choice(value: .default, label: "Default"),
		]

		/// The ranges of the placebo screen; the default texts are the Metal defaults.
		static let debandSliders: [Slider] = [
			Slider(title: "Deband Iterations:", key: "metal_settings.deband_iterations", range: 0...16, step: 1,
				defaultText: "(1)", decimals: 0) { doubleBinding($0, \.metalDebandIterations) },
			Slider(title: "Deband Threshold:", key: "metal_settings.deband_threshold", range: 0...1000, step: 0.1,
				defaultText: "(3.0)", decimals: 1) { Bindable($0).metalDebandThreshold },
			Slider(title: "Deband Radius:", key: "metal_settings.deband_radius", range: 0...1000, step: 0.1,
				defaultText: "(16.0)", decimals: 1) { Bindable($0).metalDebandRadius },
			Slider(title: "Deband Grain:", key: "metal_settings.deband_grain", range: 0...1000, step: 0.1,
				defaultText: "(4.0)", decimals: 1) { Bindable($0).metalDebandGrain },
		]

		static let colorSliders: [Slider] = [
			Slider(title: "Brightness:", key: "metal_settings.color_adjustment_brightness", range: -1...1, step: 0.01,
				defaultText: "(0.00)", decimals: 2) { Bindable($0).metalBrightness },
			Slider(title: "Contrast:", key: "metal_settings.color_adjustment_contrast", range: 0...100, step: 0.1,
				defaultText: "(1.0)", decimals: 1) { Bindable($0).metalContrast },
			Slider(title: "Saturation:", key: "metal_settings.color_adjustment_saturation", range: 0...100, step: 0.1,
				defaultText: "(1.0)", decimals: 1) { Bindable($0).metalSaturation },
			Slider(title: "Hue:", key: "metal_settings.color_adjustment_hue", range: 0...6.28, step: 0.01,
				defaultText: "(0.00)", decimals: 2) { Bindable($0).metalHue },
			Slider(title: "Gamma:", key: "metal_settings.color_adjustment_gamma", range: 0...100, step: 0.1,
				defaultText: "(1.0)", decimals: 1) { Bindable($0).metalGamma },
			Slider(title: "Temperature:", key: "metal_settings.color_adjustment_temperature", range: -1.143...5.286,
				step: 0.001, defaultText: "(0.000)", decimals: 3) { Bindable($0).metalTemperature },
		]

		/// The keys that the controls of this screen and the Video tab's pipeline picker write.
		/// The tests compare it with `SettingsStore.metalSettingKeys`.
		static let controlKeys: [String] = [
			"settings.video_pipeline",
			"metal_settings.upscaler",
			"metal_settings.downscaler",
			"metal_settings.deband",
			"metal_settings.deband_preset",
			"metal_settings.color_adjustment",
		] + debandSliders.map(\.key) + colorSliders.map(\.key)

		/// The deband sliders show when debanding is on and the preset is Custom.
		@MainActor static func debandDetails(_ s: SettingsStore) -> Bool {
			s.metalDebandEnabled && s.metalDebandPreset == .none
		}

		/// The colour sliders show when colour adjustment is on (V0 has no Metal colour preset).
		@MainActor static func colorDetails(_ s: SettingsStore) -> Bool {
			s.metalColorAdjustmentEnabled
		}
	}
}
