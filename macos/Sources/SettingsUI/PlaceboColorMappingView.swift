// Port of PlaceboColorMappingDialog.qml ("Color Mapping Settings"): gamut mapping and tone
// mapping, in the 5 Qt tabs. Each detail row is shown only for the functions that use it.

import SwiftUI

extension SettingsUI {
	struct PlaceboColorMappingView: View {
		@Bindable var settings: SettingsStore
		@State private var tab = 0

		private static let tabs = ["Gamut Mapping 1", "Gamut Mapping 2", "Tone-mapping 1", "Tone-mapping 2", "Tone-mapping 3"]

		var body: some View {
			TabView(selection: $tab) {
				ForEach(Array(Self.tabs.enumerated()), id: \.offset) { index, title in
					Form { page(index) }
						.formStyle(.grouped)
						.tabItem { Text(title) }
						.tag(index)
				}
			}
			.padding(.top, 6)
		}

		@ViewBuilder
		private func page(_ index: Int) -> some View {
			switch index {
			case 0: gamut1
			case 1: gamut2
			case 2: tone1
			case 3: tone2
			default: tone3
			}
		}

		@ViewBuilder
		private var gamut1: some View {
			let f = settings.placeboGamutMappingFunction
			Row("Gamut Mapping Function:", default: "(Perceptual)") {
				Picker("", selection: $settings.placeboGamutMappingFunction) {
					ForEach(Array(SettingsStore.PlaceboGamutMappingFunction.allCases.enumerated()), id: \.offset) { index, value in
						Text(ColorMappingValues.gamutLabels[index]).tag(value)
					}
				}
			}
			if ColorMappingValues.showsPerceptual(f) {
				SliderRow("Perceptual Deadzone:", value: $settings.placeboGamutMappingPerceptualDeadzone,
					in: 0...1, step: 0.01, default: "(0.30)") { fixed($0, 2) }
				SliderRow("Perceptual Strength:", value: $settings.placeboGamutMappingPerceptualStrength,
					in: 0...1, step: 0.01, default: "(0.80)") { fixed($0, 2) }
			}
			if ColorMappingValues.showsColorimetricGamma(f) {
				SliderRow("Colorimetric Gamma:", value: $settings.placeboGamutMappingColorimetricGamma,
					in: 0...10, step: 0.01, default: "(1.80)") { fixed($0, 2) }
			}
			if ColorMappingValues.showsSoftClipKnee(f) {
				SliderRow("Soft Clip Knee:", value: $settings.placeboGamutMappingSoftClipKnee,
					in: 0...1, step: 0.01, default: "(0.70)") { fixed($0, 2) }
			}
			if f == .softClip {
				SliderRow("Soft Clip Desaturation:", value: $settings.placeboGamutMappingSoftClipDesat,
					in: 0...1, step: 0.01, default: "(0.35)") { fixed($0, 2) }
			}
		}

		@ViewBuilder
		private var gamut2: some View {
			SliderRow("LUT 3D Size I:", value: doubleBinding(settings, \.placeboGamutMappingLut3dSizeI),
				in: 0...1024, step: 1, default: "(48)") { "\(Int($0.rounded()))" }
			SliderRow("LUT 3D Size C:", value: doubleBinding(settings, \.placeboGamutMappingLut3dSizeC),
				in: 0...1024, step: 1, default: "(32)") { "\(Int($0.rounded()))" }
			SliderRow("LUT 3D Size h:", value: doubleBinding(settings, \.placeboGamutMappingLut3dSizeH),
				in: 0...1024, step: 1, default: "(256)") { "\(Int($0.rounded()))" }
			Row("LUT 3D Tricubic Enabled:", default: "(Unchecked)") {
				Toggle("", isOn: $settings.placeboGamutMappingLut3dTricubicEnabled)
				Text("Enable Tricubic Interpolation for 3DLUTs")
			}
			Row("Gamut Expansion Enabled:", default: "(Unchecked)") {
				Toggle("", isOn: $settings.placeboGamutMappingGamutExpansionEnabled)
				Text("Enable Gamut Expansion")
			}
		}

		@ViewBuilder
		private var tone1: some View {
			let f = settings.placeboToneMappingFunction
			Row("Tone-mapping Function:", default: "(Spline)") {
				Picker("", selection: $settings.placeboToneMappingFunction) {
					ForEach(Array(SettingsStore.PlaceboToneMappingFunction.allCases.enumerated()), id: \.offset) { index, value in
						Text(ColorMappingValues.toneLabels[index]).tag(value)
					}
				}
			}
			if ColorMappingValues.showsKnee(f) {
				SliderRow("Knee Adaptation:", value: $settings.placeboToneMappingKneeAdaptation,
					in: 0...1, step: 0.01, default: "(0.40)") { fixed($0, 2) }
				SliderRow("Knee Minimum:", value: $settings.placeboToneMappingKneeMinimum,
					in: 0...0.5, step: 0.01, default: "(0.10)") { fixed($0, 2) }
				SliderRow("Knee Maximum:", value: $settings.placeboToneMappingKneeMaximum,
					in: 0.5...1, step: 0.01, default: "(0.80)") { fixed($0, 2) }
			}
			SliderRow("Knee Default:", value: $settings.placeboToneMappingKneeDefault,
				in: 0...1, step: 0.01, default: "(0.40)") { fixed($0, 2) }
			if f == .bt2390 {
				SliderRow("Knee Offset:", value: $settings.placeboToneMappingKneeOffset,
					in: 0.5...2, step: 0.01, default: "(1.00)") { fixed($0, 2) }
			}
		}

		@ViewBuilder
		private var tone2: some View {
			let f = settings.placeboToneMappingFunction
			if f == .spline {
				SliderRow("Slope Tuning:", value: $settings.placeboToneMappingSlopeTuning,
					in: 0...10, step: 0.1, default: "(1.5)") { fixed($0, 1) }
				SliderRow("Slope Offset:", value: $settings.placeboToneMappingSlopeOffset,
					in: 0...1, step: 0.01, default: "(0.20)") { fixed($0, 2) }
				SliderRow("Spline Contrast:", value: $settings.placeboToneMappingSplineContrast,
					in: 0...1.5, step: 0.01, default: "(0.50)") { fixed($0, 2) }
			}
			if f == .reinhard {
				SliderRow("Reinhard Contrast:", value: $settings.placeboToneMappingReinhardContrast,
					in: 0...1, step: 0.01, default: "(0.50)") { fixed($0, 2) }
			}
			if f == .mobius || f == .gamma {
				SliderRow("Linear Knee:", value: $settings.placeboToneMappingLinearKnee,
					in: 0...1, step: 0.01, default: "(0.3)") { fixed($0, 2) }
			}
			if f == .linear || f == .linearLight {
				SliderRow("Exposure:", value: $settings.placeboToneMappingExposure,
					in: 0...10, step: 0.1, default: "(1.0)") { fixed($0, 1) }
			}
			if !ColorMappingValues.hasTone2Rows(f) {
				Text("The selected tone-mapping function has no settings on this page.")
					.foregroundStyle(.secondary)
			}
		}

		@ViewBuilder
		private var tone3: some View {
			Row("Inverse Tone-mapping Enabled:", default: "(Unchecked)") {
				Toggle("", isOn: $settings.placeboToneMappingInverseToneMappingEnabled)
				Text("Enable Inverse Tone-mapping")
			}
			Row("Tone-mapping Metadata:", default: "(Any)") {
				Picker("", selection: $settings.placeboToneMappingMetadata) {
					Text("Any").tag(SettingsStore.PlaceboToneMappingMetadata.any)
					Text("None").tag(SettingsStore.PlaceboToneMappingMetadata.none)
					Text("HDR10").tag(SettingsStore.PlaceboToneMappingMetadata.hdr10)
					Text("HDR10 Plus").tag(SettingsStore.PlaceboToneMappingMetadata.hdr10Plus)
					Text("Cie_y").tag(SettingsStore.PlaceboToneMappingMetadata.cieY)
				}
			}
			SliderRow("Tone LUT Size:", value: doubleBinding(settings, \.placeboToneMappingToneLutSize),
				in: 0...4096, step: 1, default: "(256)") { "\(Int($0.rounded()))" }
			SliderRow("Contrast Recovery:", value: $settings.placeboToneMappingContrastRecovery,
				in: 0...2, step: 0.01, default: "(0.30)") { fixed($0, 2) }
			SliderRow("Contrast Smoothness:", value: $settings.placeboToneMappingContrastSmoothness,
				in: 1...32, step: 0.1, default: "(3.5)") { fixed($0, 1) }
		}
	}

	/// Labels and row rules of PlaceboColorMappingDialog.qml.
	enum ColorMappingValues {
		static let gamutLabels = [
			"Clip", "Perceptual", "Soft Clip", "Relative", "Saturation", "Absolute", "Desaturate", "Darken", "Highlight", "Linear",
		]
		static let toneLabels = [
			"Clip", "Spline", "St2094-40", "St-2094-10", "Bt2390", "Bt2446a", "Reinhard", "Mobius", "Hable", "Gamma",
			"Linear", "Linear Light",
		]

		static func showsPerceptual(_ f: SettingsStore.PlaceboGamutMappingFunction) -> Bool {
			f == .perceptual
		}

		static func showsColorimetricGamma(_ f: SettingsStore.PlaceboGamutMappingFunction) -> Bool {
			f == .relative || f == .absolute || f == .darken
		}

		static func showsSoftClipKnee(_ f: SettingsStore.PlaceboGamutMappingFunction) -> Bool {
			f == .perceptual || f == .softClip
		}

		static func showsKnee(_ f: SettingsStore.PlaceboToneMappingFunction) -> Bool {
			f == .spline || f == .st209440 || f == .st209410
		}

		static func hasTone2Rows(_ f: SettingsStore.PlaceboToneMappingFunction) -> Bool {
			[.spline, .reinhard, .mobius, .gamma, .linear, .linearLight].contains(f)
		}
	}
}
