// Port of DisplaySettingsDialog.qml ("Display Settings"): the display target of the renderer.

import SwiftUI

extension SettingsUI {
	struct DisplaySettingsView: View {
		@Bindable var settings: SettingsStore

		var body: some View {
			Form {
				Row("Target Primaries:", default: "(Auto)") {
					Picker("", selection: $settings.displayTargetPrim) {
						ForEach(Array(DisplayValues.primaries.enumerated()), id: \.offset) { index, name in
							Text(name).tag(index)
						}
					}
				}
				Row("Target Transfer Characteristics:", default: "(Auto)") {
					Picker("", selection: $settings.displayTargetTrc) {
						ForEach(Array(DisplayValues.transfers.enumerated()), id: \.offset) { index, name in
							Text(name).tag(index)
						}
					}
				}
				Row("Target Peak:", default: "(Auto)") {
					Picker("", selection: Binding(
						get: { DisplayValues.peakMode(settings.displayTargetPeak) },
						set: { settings.displayTargetPeak = DisplayValues.peakValue(for: $0) })
					) {
						Text("Auto").tag(DisplayValues.PeakMode.auto)
						Text("Numeric Value").tag(DisplayValues.PeakMode.numeric)
					}
				}
				if DisplayValues.peakMode(settings.displayTargetPeak) == .numeric {
					SliderRow("Target Peak Value:", value: doubleBinding(settings, \.displayTargetPeak),
						in: 10...10000, step: 10, default: "(1000 nits)") { "\(Int($0.rounded())) nits" }
				}
				Row("Target Contrast:", default: "(Auto)") {
					Picker("", selection: Binding(
						get: { DisplayValues.contrastMode(settings.displayTargetContrast) },
						set: { settings.displayTargetContrast = DisplayValues.contrastValue(for: $0) })
					) {
						Text("Auto").tag(DisplayValues.ContrastMode.auto)
						Text("Infinity").tag(DisplayValues.ContrastMode.infinity)
						Text("Numeric Value").tag(DisplayValues.ContrastMode.numeric)
					}
				}
				if DisplayValues.contrastMode(settings.displayTargetContrast) == .numeric {
					SliderRow("Target Contrast Value:", value: doubleBinding(settings, \.displayTargetContrast),
						in: 10...1_000_000, step: 1000, default: "(1000)") { "\(Int($0.rounded()))" }
				}
			}
			.formStyle(.grouped)
		}
	}

	/// The choices and value rules of DisplaySettingsDialog.qml.
	enum DisplayValues {
		static let primaries = [
			"Auto", "ITU-R Rec. BT.601 NTSC (Standard Gamut)", "ITU-R Rec. BT.601 PAL (Standard Gamut)",
			"ITU-R Rec. BT.709 (Standard Gamut)", "ITU-R Rec. BT.470 M (Standard Gamut)", "EBU Tech. 3213-E (Standard Gamut)",
			"ITU-R Rec. BT.2020 (Wide Gamut)", "Apple RGB (Wide Gamut)", "Adobe RGB (Wide Gamut)", "ProPhoto RGB (Wide Gamut)",
			"CIE 1931 RGB primaries (Wide Gamut)", "DCI-P3 (Wide Gamut)", "DCI-P3 with D65 white point (Wide Gamut)",
			"Panasonic V-Gamut (Wide Gamut)", "Sony S-Gamut (Wide Gamut)",
			"Traditional film primaries with Illuminant C (Wide Gamut)", "ACES Primaries #0 (Wide Gamut)",
			"ACES Primaries #1 (Wide Gamut)",
		]
		static let transfers = [
			"Auto", "ITU-R Rec. BT.1886 (SDR)", "IEC 61966-2-4 sRGB (SDR)", "Linear light content (SDR)",
			"IPure power gamma 1.8 (SDR)", "Pure power gamma 2.0 (SDR)", "Pure power gamma 2.2 (SDR)",
			"Pure power gamma 2.4 (SDR)", "Pure power gamma 2.6 (SDR)", "Pure power gamma 2.8 (SDR)", "ProPhoto RGB (SDR)",
			"Digital Cinema Distribution Master (SDR)", "ITU-R BT.2100 PQ / SMPTE ST2048 (HDR)",
			"ITU-R BT.2100 HLG / ARIB STD-B67 (HDR)", "Panasonic V-Log (HDR)", "Sony S-Log1 (HDR)", "Sony S-Log2 (HDR)",
		]

		enum PeakMode: Hashable { case auto, numeric }
		enum ContrastMode: Hashable { case auto, infinity, numeric }

		/// 0 is Auto; any other value is a number of nits.
		static func peakMode(_ peak: Int) -> PeakMode { peak == 0 ? .auto : .numeric }
		/// Numeric starts at 1000 nits.
		static func peakValue(for mode: PeakMode) -> Int { mode == .auto ? 0 : 1000 }

		/// 0 is Auto, -1 is Infinity; any other value is a contrast ratio.
		static func contrastMode(_ contrast: Int) -> ContrastMode {
			switch contrast {
			case 0: .auto
			case -1: .infinity
			default: .numeric
			}
		}

		/// Numeric starts at 1000.
		static func contrastValue(for mode: ContrastMode) -> Int {
			switch mode {
			case .auto: 0
			case .infinity: -1
			case .numeric: 1000
			}
		}
	}
}
