// Port of PlaceboSettingsDialog.qml ("Placebo Renderer Settings"): the libplacebo options of
// the "Custom" render preset, in the 8 Qt tabs.
//
// A preset picker (deband, sigmoid, colour adjustment, peak detection, colour mapping) only
// writes its preset key, as settings.cpp does. The detail rows are shown only for "Custom".

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SettingsUI {
	struct PlaceboSettingsView: View {
		@Bindable var settings: SettingsStore
		@State private var tab = 0
		@State private var showColorMapping = false
		@State private var transferError: String?

		private static let tabs = ["Config", "Scaling", "Deinterlace", "Debanding", "Sigmoidization", "Color", "Peak Detection", "Color Mapping"]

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
			.sheet(isPresented: $showColorMapping) {
				SheetFrame(title: "Color Mapping Settings", isPresented: $showColorMapping) {
					PlaceboColorMappingView(settings: settings)
				}
			}
			.alert("Render Settings File", isPresented: Binding(
				get: { transferError != nil },
				set: { if !$0 { transferError = nil } })
			) {
				Button("OK", role: .cancel) {}
			} message: {
				Text(transferError ?? "")
			}
		}

		@ViewBuilder
		private func page(_ index: Int) -> some View {
			switch index {
			case 0: configPage
			case 1: scalingPage
			case 2: deinterlacePage
			case 3: debandPage
			case 4: sigmoidPage
			case 5: colorPage
			case 6: peakPage
			default: colorMappingPage
			}
		}

		// MARK: Config

		@ViewBuilder
		private var configPage: some View {
			Row("Libplacebo Renderer Options Details") {
				Button("Open Documentation") { PlaceboValues.openOptionsLink() }
			}
			Row("Export Render Settings to File") {
				Button("Export") { exportPlacebo() }
			}
			Row("Import Render Settings from File") {
				Button("Import") { importPlacebo() }
			}
		}

		private func exportPlacebo() {
			let panel = NSSavePanel()
			panel.title = "Export Placebo Renderer Settings To File"
			panel.allowedContentTypes = [.propertyList]
			panel.nameFieldStringValue = "chiaki-ng-placebo.plist"
			panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
			guard panel.runModal() == .OK, let url = panel.url else { return }
			do {
				try SettingsTransfer.write(SettingsTransfer.exportPlacebo(settings), to: url)
			} catch {
				transferError = "Export failed: \(error.localizedDescription)"
			}
		}

		private func importPlacebo() {
			let panel = NSOpenPanel()
			panel.title = "Import Placebo Renderer Settings From File"
			panel.allowedContentTypes = [.propertyList]
			panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
			guard panel.runModal() == .OK, let url = panel.url else { return }
			do {
				SettingsTransfer.importPlacebo(try SettingsTransfer.read(url), into: settings)
			} catch {
				transferError = "Import failed: \(error.localizedDescription)"
			}
		}

		// MARK: Scaling

		@ViewBuilder
		private var scalingPage: some View {
			Row("Upscaler:", default: "(EwaLanczos)") {
				Picker("", selection: $settings.placeboUpscaler) {
					ForEach(Array(SettingsStore.PlaceboUpscaler.allCases.enumerated()), id: \.offset) { index, value in
						Text(PlaceboValues.upscalerLabels[index]).tag(value)
					}
				}
			}
			Row("Plane Upscaler:", default: "(Chosen Upscaler)") {
				Picker("", selection: $settings.placeboPlaneUpscaler) {
					ForEach(Array(SettingsStore.PlaceboUpscaler.allCases.prefix(PlaceboValues.planeUpscalerLabels.count).enumerated()), id: \.offset) { index, value in
						Text(PlaceboValues.planeUpscalerLabels[index]).tag(value)
					}
				}
			}
			Row("Downscaler:", default: "(Hermite)") {
				Picker("", selection: $settings.placeboDownscaler) {
					ForEach(Array(SettingsStore.PlaceboDownscaler.allCases.enumerated()), id: \.offset) { index, value in
						Text(PlaceboValues.downscalerLabels[index]).tag(value)
					}
				}
			}
			Row("Plane Downscaler:", default: "(Chosen Downscaler)") {
				Picker("", selection: $settings.placeboPlaneDownscaler) {
					ForEach(Array(SettingsStore.PlaceboDownscaler.allCases.enumerated()), id: \.offset) { index, value in
						Text(PlaceboValues.planeDownscalerLabels[index]).tag(value)
					}
				}
			}
			SliderRow("Anti-ringing Strength:", value: $settings.placeboAntiringingStrength,
				in: 0...1, step: 0.01, default: "(0.00)") { fixed($0, 2) }
		}

		// MARK: Deinterlace

		@ViewBuilder
		private var deinterlacePage: some View {
			Row("Enable Deinterlace:", default: "(no)") {
				Toggle("", isOn: $settings.placeboDeinterlaceEnabled)
			}
			if settings.placeboDeinterlaceEnabled {
				Row("Preset:", default: "(Default)") {
					Picker("", selection: $settings.placeboDeinterlacePreset) {
						Text("Default").tag(SettingsStore.PlaceboDeinterlacePreset.default)
					}
				}
				Row("Algorithm:", default: "(Yadif)") {
					Picker("", selection: $settings.placeboDeinterlaceAlgorithm) {
						Text("Weave").tag(SettingsStore.PlaceboDeinterlaceAlgorithm.weave)
						Text("Bob").tag(SettingsStore.PlaceboDeinterlaceAlgorithm.bob)
						Text("Yadif").tag(SettingsStore.PlaceboDeinterlaceAlgorithm.yadif)
						Text("Bwdif").tag(SettingsStore.PlaceboDeinterlaceAlgorithm.bwdif)
					}
				}
				Row("Skip spatial check:", default: "(no)") {
					Toggle("", isOn: $settings.placeboDeinterlaceSkipSpatial)
				}
			}
		}

		// MARK: Debanding

		@ViewBuilder
		private var debandPage: some View {
			Row("Deband Enabled:", default: "(Checked)") {
				Toggle("", isOn: $settings.placeboDebandEnabled)
				Text("Enable Debanding")
			}
			if settings.placeboDebandEnabled {
				Row("Deband Preset:", default: "(Custom)") {
					Picker("", selection: $settings.placeboDebandPreset) {
						Text("Custom").tag(SettingsStore.PlaceboDebandPreset.none)
						Text("Default").tag(SettingsStore.PlaceboDebandPreset.default)
					}
				}
			}
			if PlaceboVisibility.debandDetails(settings) {
				SliderRow("Deband Iterations:", value: doubleBinding(settings, \.placeboDebandIterations),
					in: 0...16, step: 1, default: "(1)") { "\(Int($0.rounded()))" }
				SliderRow("Deband Threshold:", value: $settings.placeboDebandThreshold,
					in: 0...1000, step: 0.1, default: "(3.0)") { fixed($0, 1) }
				SliderRow("Deband Radius:", value: $settings.placeboDebandRadius,
					in: 0...1000, step: 0.1, default: "(16.0)") { fixed($0, 1) }
				SliderRow("Deband Grain:", value: $settings.placeboDebandGrain,
					in: 0...1000, step: 0.1, default: "(4.0)") { fixed($0, 1) }
			}
		}

		// MARK: Sigmoidization

		@ViewBuilder
		private var sigmoidPage: some View {
			Row("Sigmoidization Enabled:", default: "(Checked)") {
				Toggle("", isOn: $settings.placeboSigmoidEnabled)
				Text("Enable Sigmoidization")
			}
			if settings.placeboSigmoidEnabled {
				Row("Sigmoid Preset:", default: "(Custom)") {
					Picker("", selection: $settings.placeboSigmoidPreset) {
						Text("Custom").tag(SettingsStore.PlaceboSigmoidPreset.none)
						Text("Default").tag(SettingsStore.PlaceboSigmoidPreset.default)
					}
				}
			}
			if PlaceboVisibility.sigmoidDetails(settings) {
				SliderRow("Sigmoid Center:", value: $settings.placeboSigmoidCenter,
					in: 0...1, step: 0.01, default: "(0.75)") { fixed($0, 2) }
				SliderRow("Sigmoid Slope:", value: $settings.placeboSigmoidSlope,
					in: 1...20, step: 0.1, default: "(6.5)") { fixed($0, 1) }
			}
		}

		// MARK: Color

		@ViewBuilder
		private var colorPage: some View {
			Row("Color Adjustment Enabled:", default: "(Checked)") {
				Toggle("", isOn: $settings.placeboColorAdjustmentEnabled)
				Text("Enable Color Adjustment")
			}
			if settings.placeboColorAdjustmentEnabled {
				Row("Color Adjustment Preset:", default: "(Custom)") {
					Picker("", selection: $settings.placeboColorAdjustmentPreset) {
						Text("Custom").tag(SettingsStore.PlaceboColorAdjustmentPreset.none)
						Text("Neutral").tag(SettingsStore.PlaceboColorAdjustmentPreset.neutral)
					}
				}
			}
			if PlaceboVisibility.colorAdjustmentDetails(settings) {
				SliderRow("Brightness:", value: $settings.placeboColorAdjustmentBrightness,
					in: -1...1, step: 0.01, default: "(0.00)") { fixed($0, 2) }
				SliderRow("Contrast:", value: $settings.placeboColorAdjustmentContrast,
					in: 0...100, step: 0.1, default: "(1.0)") { fixed($0, 1) }
				SliderRow("Saturation:", value: $settings.placeboColorAdjustmentSaturation,
					in: 0...100, step: 0.1, default: "(1.0)") { fixed($0, 1) }
				SliderRow("Hue:", value: $settings.placeboColorAdjustmentHue,
					in: 0...6.28, step: 0.01, default: "(0.00)") { fixed($0, 2) }
				SliderRow("Gamma:", value: $settings.placeboColorAdjustmentGamma,
					in: 0...100, step: 0.1, default: "(1.0)") { fixed($0, 1) }
				SliderRow("Temperature:", value: $settings.placeboColorAdjustmentTemperature,
					in: -1.143...5.286, step: 0.001, default: "(0.000)") { fixed($0, 3) }
			}
		}

		// MARK: Peak Detection

		@ViewBuilder
		private var peakPage: some View {
			Row("HDR Peak Detection Enabled:", default: "(Checked)") {
				Toggle("", isOn: $settings.placeboPeakDetectionEnabled)
				Text("Enable HDR Peak Detection")
			}
			if settings.placeboPeakDetectionEnabled {
				Row("Peak Detection Preset:", default: "(High Quality)") {
					Picker("", selection: $settings.placeboPeakDetectionPreset) {
						Text("Custom").tag(SettingsStore.PlaceboPeakDetectionPreset.none)
						Text("Default").tag(SettingsStore.PlaceboPeakDetectionPreset.default)
						Text("High Quality").tag(SettingsStore.PlaceboPeakDetectionPreset.highQuality)
					}
				}
			}
			if PlaceboVisibility.peakDetectionDetails(settings) {
				SliderRow("Peak Smoothing Period:", value: $settings.placeboPeakDetectionPeakSmoothingPeriod,
					in: 0...1000, step: 0.1, default: "(20.0)") { fixed($0, 1) }
				SliderRow("Scene Threshold Low:", value: $settings.placeboPeakDetectionSceneThresholdLow,
					in: 0...100, step: 0.1, default: "(1.0)") { fixed($0, 1) }
				SliderRow("Scene Threshold High:", value: $settings.placeboPeakDetectionSceneThresholdHigh,
					in: 0...100, step: 0.1, default: "(3.0)") { fixed($0, 1) }
				SliderRow("Peak Percentile:", value: $settings.placeboPeakDetectionPeakPercentile,
					in: 0...100, step: 0.001, default: "(99.995)") { fixed($0, 3) }
				SliderRow("Black Cutoff:", value: $settings.placeboPeakDetectionBlackCutoff,
					in: 0...100, step: 0.1, default: "(1.0)") { fixed($0, 1) }
				Row("Allow Delayed Peak:", default: "(Unchecked)") {
					Toggle("", isOn: $settings.placeboPeakDetectionAllowDelayedPeak)
					Text("Enable 1-Frame Delayed Peak")
				}
			}
		}

		// MARK: Color Mapping

		@ViewBuilder
		private var colorMappingPage: some View {
			Row("Color Mapping Enabled:", default: "(Checked)") {
				Toggle("", isOn: $settings.placeboColorMappingEnabled)
				Text("Use Color Mapping Settings")
			}
			if settings.placeboColorMappingEnabled {
				Row("Color Mapping Preset:", default: "(High Quality)") {
					Picker("", selection: $settings.placeboColorMappingPreset) {
						Text("Custom").tag(SettingsStore.PlaceboColorMappingPreset.none)
						Text("Default").tag(SettingsStore.PlaceboColorMappingPreset.default)
						Text("High Quality").tag(SettingsStore.PlaceboColorMappingPreset.highQuality)
					}
				}
			}
			if PlaceboVisibility.colorMappingDetails(settings) {
				Row("Color Mapping Settings:") {
					Button("Open") { showColorMapping = true }
				}
			}
		}
	}

	/// Labels and links of the placebo screens.
	enum PlaceboValues {
		static let optionsURL = URL(string: "https://libplacebo.org/options/")!

		static let upscalerLabels = [
			"Custom", "Nearest", "Bilinear", "Oversample", "Bicubic", "Gaussian", "Catmull Rom", "Lanczos",
			"EwaLanczos", "EwaLanczosSharp", "EwaLanczosSharpest", "FSR", "FSRCNNX x2 8-0-4-1", "FSRCNNX x2 16-0-4-1",
		]
		/// The plane upscaler offers the first 11 upscalers only.
		static let planeUpscalerLabels = [
			"Chosen Upscaler", "Nearest", "Bilinear", "Oversample", "Bicubic", "Gaussian", "Catmull Rom", "Lanczos",
			"EwaLanczos", "EwaLanczosSharp", "EwaLanczosSharpest",
		]
		static let downscalerLabels = [
			"Custom", "Box", "Hermite", "Bilinear", "Bicubic", "Gaussian", "Catmull Rom", "Mitchell", "Lanczos",
		]
		static let planeDownscalerLabels = [
			"Chosen Downscaler", "Box", "Hermite", "Bilinear", "Bicubic", "Gaussian", "Catmull Rom", "Mitchell", "Lanczos",
		]

		/// `QmlBackend::openPlaceboOptionsLink`: opens the libplacebo options page.
		@MainActor
		static func openOptionsLink() {
			NSWorkspace.shared.open(optionsURL)
		}
	}

	/// When the Qt placebo dialogs show their detail rows.
	enum PlaceboVisibility {
		@MainActor static func debandDetails(_ s: SettingsStore) -> Bool {
			s.placeboDebandEnabled && s.placeboDebandPreset == .none
		}

		@MainActor static func sigmoidDetails(_ s: SettingsStore) -> Bool {
			s.placeboSigmoidEnabled && s.placeboSigmoidPreset == .none
		}

		@MainActor static func colorAdjustmentDetails(_ s: SettingsStore) -> Bool {
			s.placeboColorAdjustmentEnabled && s.placeboColorAdjustmentPreset == .none
		}

		@MainActor static func peakDetectionDetails(_ s: SettingsStore) -> Bool {
			s.placeboPeakDetectionEnabled && s.placeboPeakDetectionPreset == .none
		}

		/// The "Color Mapping Settings: Open" row.
		@MainActor static func colorMappingDetails(_ s: SettingsStore) -> Bool {
			s.placeboColorMappingEnabled && s.placeboColorMappingPreset == .none
		}
	}
}
