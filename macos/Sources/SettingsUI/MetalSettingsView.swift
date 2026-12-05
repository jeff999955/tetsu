// The "Metal Renderer Settings" screen: the settings that DEC-408 keeps for the Metal path
// (docs/native-video/README.md, CON-406 and DEC-408). The Video tab opens it.
//
// The sliders show perceptual units (task TSK-406): %, ×, degrees and K. The stored values stay the
// values of `ChiakiMtlRenderParams` that the renderer reads, so the keys need no migration.
//
// The other kept settings already have a control, so this screen does not repeat them:
// vertical sync (Video tab), display mode and zoom factor (stream menu), stream stats
// (Audio/Wi-Fi tab).

import SwiftUI
#if !targetEnvironment(simulator)
import VideoToolbox
#endif

extension SettingsUI {
	struct MetalSettingsView: View {
		@Bindable var settings: SettingsStore

		var body: some View {
			Form {
				Section {
					Row("Upscaler:", default: "(MetalFX)") {
						Picker("", selection: $settings.metalUpscaler) {
							ForEach(MetalValues.shownUpscalers(selected: settings.metalUpscaler), id: \.value) { choice in
								Text(choice.label).tag(choice.value)
									.disabled(choice.value == .vtSuperResolution
										&& MetalValues.superResolutionPlaces(settings).isEmpty)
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
				} header: {
					Text("Scaling")
				} footer: {
					if let note = MetalValues.superResolutionNote(settings) {
						Text(note)
							.font(.caption)
							.foregroundStyle(.secondary)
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
						Row("Reset to Neutral") {
							Button("Reset") { MetalValues.resetColorToNeutral(settings) }
						}
					}
				} header: {
					Text("Color Adjustment")
				} footer: {
					Text("Double-click a slider to reset it. Vertical sync is in the Video tab. Display mode and zoom are in the stream menu.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
			.formStyle(.grouped)
		}

		private func sliders(_ specs: [MetalValues.Slider]) -> some View {
			ForEach(specs, id: \.key) { spec in
				MetalSliderRow(spec: spec, value: spec.uiBinding(settings))
			}
		}
	}

	/// A slider in the shown unit. A double-click resets it to its neutral value. The value
	/// text takes the double-click too: NSSlider tracks the mouse itself and may keep the
	/// gesture from the slider.
	struct MetalSliderRow: View {
		let spec: MetalValues.Slider
		@Binding var value: Double

		var body: some View {
			Row(spec.title, default: spec.defaultText) {
				Slider(value: $value, in: spec.range, step: spec.step)
					.frame(minWidth: 200, maxWidth: 260)
					.simultaneousGesture(TapGesture(count: 2).onEnded { reset() })
				Text(spec.text(value))
					.monospacedDigit()
					.frame(minWidth: 110, alignment: .leading)
					.contentShape(Rectangle())
					.onTapGesture(count: 2) { reset() }
					.help("Double-click to reset")
			}
		}

		private func reset() {
			value = spec.neutral
		}
	}

	/// The choices, sliders and rules of the Metal renderer screen.
	enum MetalValues {
		struct Choice<Value: Hashable & Sendable>: Sendable {
			let value: Value
			let label: String
		}

		/// One slider: its stored key (without the profile prefix), its range in the shown unit
		/// and the mapping between the shown value and the stored (`ChiakiMtlRenderParams`) value.
		struct Slider: Sendable {
			let title: String
			let key: String
			/// The UI range, in the shown unit.
			let range: ClosedRange<Double>
			let step: Double
			/// The UI value of "no change" (colour) or of the default (deband).
			let neutral: Double
			/// True for the colour sliders: they snap to `neutral` near it.
			let snaps: Bool
			let defaultText: String
			let text: @Sendable (Double) -> String
			let toStored: @Sendable (Double) -> Double
			let fromStored: @Sendable (Double) -> Double
			/// The binding of the stored value.
			let stored: @MainActor @Sendable (SettingsStore) -> Binding<Double>

			/// The shown value of a stored value, clamped to the UI range. NaN shows as neutral.
			func uiValue(stored value: Double) -> Double {
				let x = fromStored(value)
				guard !x.isNaN else { return neutral }
				return min(max(x, range.lowerBound), range.upperBound)
			}

			/// The stored value of a shown value. A colour slider snaps to neutral within 2 % of
			/// its range.
			func storedValue(ui value: Double) -> Double {
				var x = min(max(value, range.lowerBound), range.upperBound)
				if snaps && abs(x - neutral) <= 0.02 * (range.upperBound - range.lowerBound) {
					x = neutral
				}
				return toStored(x)
			}

			/// The slider's binding in the shown unit. Reading never writes: a stored value
			/// outside the UI range stays until the slider moves.
			@MainActor func uiBinding(_ settings: SettingsStore) -> Binding<Double> {
				let b = stored(settings)
				return Binding(
					get: { uiValue(stored: b.wrappedValue) },
					set: { b.wrappedValue = storedValue(ui: $0) })
			}
		}

		/// "+5 %", "0 %", "−10°": a signed integer with U+2212 for the minus sign.
		static func signed(_ value: Double, _ unit: String) -> String {
			let n = Int(value.rounded())
			let sign = n > 0 ? "+" : n < 0 ? "\u{2212}" : ""
			return "\(sign)\(abs(n))\(unit)"
		}

		/// "1.25×"
		static func times(_ value: Double) -> String {
			String(format: "%.2f\u{00D7}", value)
		}

		/// log₂ of a stored factor (contrast, gamma). Zero or a negative value gives −∞ or NaN;
		/// the clamp in `uiValue` shows −∞ as the lower bound and NaN as neutral.
		static func log2Factor(_ stored: Double) -> Double {
			stored > 0 ? log2(stored) : -.infinity
		}

		/// Degrees in −180 … 180 of a stored hue in radians. The slider before task TSK-406 stored
		/// 0 … 2π, so 6.0 rad shows as −16°. `post.c` uses cos and sin, so the stored angle
		/// may be negative.
		static func hueDegrees(_ stored: Double) -> Double {
			remainder(stored * 180 / .pi, 360)
		}

		/// The neutral colour temperature in K; the stored 0.
		static let neutralKelvin = 6500.0

		/// `temperature_matrix` in post.c moves the white point to 6500 + 3500 · t K.
		static let kelvinPerStoredUnit = 3500.0

		/// DEC-407: MetalFX spatial is the default, MPS Lanczos the second choice. VideoToolbox
		/// Super Resolution (docs/super-resolution/) falls back to MetalFX when it cannot run.
		static let upscalers: [Choice<SettingsStore.MetalUpscaler>] = [
			Choice(value: .metalfx, label: "MetalFX Spatial"),
			Choice(value: .lanczos, label: "Lanczos"),
			Choice(value: .bilinear, label: "Bilinear"),
			Choice(value: .vtSuperResolution, label: "VideoToolbox Super Resolution"),
		]
		/// True if this device runs VideoToolbox's low-latency super resolution at all.
		static let superResolutionSupported: Bool = {
			#if targetEnvironment(simulator)
			return false
			#else
			return VTLowLatencySuperResolutionScalerConfiguration.isSupported
			#endif
		}()

		/// The upscaler choices to show: without super resolution on a device that has none,
		/// unless it is the stored choice (then the user sees it and the note says why).
		static func shownUpscalers(selected: SettingsStore.MetalUpscaler,
			supported: Bool = superResolutionSupported) -> [Choice<SettingsStore.MetalUpscaler>] {
			upscalers.filter { $0.value != .vtSuperResolution || supported || selected == .vtSuperResolution }
		}

		/// The rule of the renderer (docs/super-resolution/): an 8-bit stream (not H265 HDR) at
		/// 540p or 360p. 720p (factor 1.5 only, blurrier) and 1080p (too large) use MetalFX.
		static func superResolutionRuns(codec: SettingsStore.Codec, resolution: SettingsStore.Resolution) -> Bool {
			codec != .h265HDR && (resolution == .p540 || resolution == .p360)
		}

		/// The stream settings where super resolution runs, by name. Empty: it runs nowhere, so
		/// the choice is disabled.
		@MainActor static func superResolutionPlaces(_ s: SettingsStore) -> [String] {
			let places: [(String, SettingsStore.Codec, SettingsStore.Resolution)] = [
				("PS5 home network", s.codecLocalPS5, s.resolutionLocalPS5),
				("PS5 remote", s.codecRemotePS5, s.resolutionRemotePS5),
				("PS4 home network", s.codecPS4, s.resolutionLocalPS4),
				("PS4 remote", s.codecPS4, s.resolutionRemotePS4),
			]
			return places.filter { superResolutionRuns(codec: $0.1, resolution: $0.2) }.map(\.0)
		}

		/// The note under the scaling section: when super resolution runs, or why it cannot.
		@MainActor static func superResolutionNote(_ s: SettingsStore, supported: Bool = superResolutionSupported) -> String? {
			let rule = "VideoToolbox Super Resolution needs the stream at 540p or 360p and the codec H264 or H265 (not H265 HDR)."
			if !supported {
				return s.metalUpscaler == .vtSuperResolution
					? "This device has no VideoToolbox Super Resolution. The stream uses MetalFX." : nil
			}
			let places = superResolutionPlaces(s)
			if places.isEmpty {
				return rule + " No stream setting fits now, so the choice is off. Change the Stream tab first."
					+ (s.metalUpscaler == .vtSuperResolution ? " Until then the stream uses MetalFX." : "")
			}
			guard s.metalUpscaler == .vtSuperResolution else { return rule }
			return rule + " It runs for: " + places.joined(separator: ", ") + ". Other streams use MetalFX."
		}

		static let downscalers: [Choice<SettingsStore.MetalDownscaler>] = [
			Choice(value: .lanczos, label: "Lanczos"),
			Choice(value: .bilinear, label: "Bilinear"),
		]
		/// "Custom" uses the four deband sliders, "Default" uses the renderer's built-in values.
		static let debandPresets: [Choice<SettingsStore.MetalDebandPreset>] = [
			Choice(value: .none, label: "Custom"),
			Choice(value: .default, label: "Default"),
		]

		/// The deband values are stored as shown. Double-click resets to the Metal default.
		static let debandSliders: [Slider] = [
			Slider(title: "Deband Iterations:", key: "metal_settings.deband_iterations", range: 0...16, step: 1,
				neutral: 1, snaps: false, defaultText: "(1)", text: { "\(Int($0.rounded()))" },
				toStored: { $0 }, fromStored: { $0 }) { doubleBinding($0, \.metalDebandIterations) },
			Slider(title: "Deband Threshold:", key: "metal_settings.deband_threshold", range: 0...20, step: 0.1,
				neutral: 3, snaps: false, defaultText: "(3.0)", text: { fixed($0, 1) },
				toStored: { $0 }, fromStored: { $0 }) { Bindable($0).metalDebandThreshold },
			Slider(title: "Deband Radius:", key: "metal_settings.deband_radius", range: 0...64, step: 1,
				neutral: 16, snaps: false, defaultText: "(16 px)", text: { "\(Int($0.rounded())) px" },
				toStored: { $0 }, fromStored: { $0 }) { Bindable($0).metalDebandRadius },
			Slider(title: "Deband Grain:", key: "metal_settings.deband_grain", range: 0...32, step: 0.1,
				neutral: 4, snaps: false, defaultText: "(4.0)", text: { fixed($0, 1) },
				toStored: { $0 }, fromStored: { $0 }) { Bindable($0).metalDebandGrain },
		]

		/// Perceptual ranges (task TSK-406). The stored values stay the `ChiakiMtlRenderParams` values.
		static let colorSliders: [Slider] = [
			Slider(title: "Brightness:", key: "metal_settings.color_adjustment_brightness", range: -25...25, step: 1,
				neutral: 0, snaps: true, defaultText: "(0 %)", text: { signed($0, " %") },
				toStored: { $0 / 100 }, fromStored: { $0 * 100 }) { Bindable($0).metalBrightness },
			Slider(title: "Contrast:", key: "metal_settings.color_adjustment_contrast", range: -1...1, step: 0.01,
				neutral: 0, snaps: true, defaultText: "(1.00\u{00D7})", text: { times(exp2($0)) },
				toStored: { exp2($0) }, fromStored: { log2Factor($0) }) { Bindable($0).metalContrast },
			Slider(title: "Saturation:", key: "metal_settings.color_adjustment_saturation", range: 0...200, step: 1,
				neutral: 100, snaps: true, defaultText: "(100 %)", text: { "\(Int($0.rounded())) %" },
				toStored: { $0 / 100 }, fromStored: { $0 * 100 }) { Bindable($0).metalSaturation },
			Slider(title: "Hue:", key: "metal_settings.color_adjustment_hue", range: -30...30, step: 1,
				neutral: 0, snaps: true, defaultText: "(0\u{00B0})", text: { signed($0, "\u{00B0}") },
				toStored: { $0 * .pi / 180 }, fromStored: { hueDegrees($0) }) { Bindable($0).metalHue },
			Slider(title: "Gamma:", key: "metal_settings.color_adjustment_gamma", range: -1...1, step: 0.01,
				neutral: 0, snaps: true, defaultText: "(1.00\u{00D7})", text: { times(exp2($0)) },
				toStored: { exp2($0) }, fromStored: { log2Factor($0) }) { Bindable($0).metalGamma },
			Slider(title: "Temperature:", key: "metal_settings.color_adjustment_temperature", range: 4500...9300,
				step: 50, neutral: neutralKelvin, snaps: true, defaultText: "(6500 K)",
				text: { "\(Int($0.rounded())) K" },
				toStored: { ($0 - neutralKelvin) / kelvinPerStoredUnit },
				fromStored: { neutralKelvin + $0 * kelvinPerStoredUnit }) { Bindable($0).metalTemperature },
		]

		/// "Reset to Neutral": the stored values of no colour change.
		@MainActor static func resetColorToNeutral(_ s: SettingsStore) {
			s.metalBrightness = 0
			s.metalContrast = 1
			s.metalSaturation = 1
			s.metalHue = 0
			s.metalGamma = 1
			s.metalTemperature = 0
		}

		/// The keys that the controls of this screen write.
		/// The tests compare it with `SettingsStore.metalSettingKeys`.
		static let controlKeys: [String] = [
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
