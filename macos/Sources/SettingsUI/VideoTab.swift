// The "Video" tab of SettingsDialog.qml.

import SwiftUI
import CChiaki

extension SettingsUI {
	struct VideoTab: View {
		@Bindable var settings: SettingsStore
		@State private var showPlacebo = false
		@State private var showDisplay = false
		@State private var showMetal = false

		// No window mode picker: the stream starts in a normal window (D14)
		var body: some View {
			Form {
				Section {
					Row("Video Pipeline:", default: "(Placebo)",
						help: "Applies at the next stream. CHIAKI_MAC_VIDEO_PIPELINE overrides it.") {
						Picker("", selection: $settings.videoPipeline) {
							ForEach(VideoPipelineValues.choices, id: \.value) { choice in
								Text(choice.label).tag(choice.value)
							}
						}
					}
					// No Zero-Copy toggle: it had no effect on any pipeline. useZeroCopy and its
					// key stay until task X removes FFmpeg.
					if VideoPipelineValues.showsHardwareDecoder(settings) {
						Row("Hardware Decoder:", default: "(Auto)") {
							Picker("", selection: decoderBinding) {
								ForEach(Decoders.available, id: \.self) { name in
									Text(name).tag(name)
								}
							}
							.fixedSize()
						}
					}
					Row("Toggle Fullscreen on Double-click:", default: "(Unchecked)") {
						Toggle("", isOn: $settings.fullscreenDoubleClick)
					}
					Row("Hide Cursor during Stream", default: "(Checked)") {
						Toggle("", isOn: $settings.hideCursor)
					}
					Row("Vertical Sync:", default: "(Unchecked)") {
						Toggle("", isOn: $settings.vSyncEnabled)
					}
				}
				if VideoPipelineValues.showsPlaceboRows(settings) {
					placeboSection
				}
				if VideoPipelineValues.showsMetalRows(settings) {
					metalSection
				}
			}
			.formStyle(.grouped)
			.sheet(isPresented: $showMetal) {
				SheetFrame(title: "Metal Renderer Settings", isPresented: $showMetal) {
					MetalSettingsView(settings: settings)
				}
			}
			.sheet(isPresented: $showPlacebo) {
				SheetFrame(title: "Placebo Renderer Settings", isPresented: $showPlacebo) {
					PlaceboSettingsView(settings: settings)
				}
			}
			.sheet(isPresented: $showDisplay) {
				SheetFrame(title: "Display Settings", isPresented: $showDisplay) {
					DisplaySettingsView(settings: settings)
				}
			}
		}

		/// The Metal renderer row. Only the ffmpeg-metal and native pipelines use it (VD8).
		private var metalSection: some View {
			Section {
				Row("Metal Renderer Settings") {
					Button("Open") { showMetal = true }
				}
			} footer: {
				if VideoPipelineValues.needsHardwareDecoder(settings) {
					Text("FFmpeg + Metal needs a hardware decoder. With \"none\", the stream uses Placebo.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}

		/// The libplacebo rows. Only the placebo pipeline uses them (VD8).
		private var placeboSection: some View {
			Section {
				Row("Render Preset:", default: "(High Quality)") {
					Picker("", selection: $settings.videoPreset) {
						Text("Fast").tag(SettingsStore.VideoPreset.fast)
						Text("Default").tag(SettingsStore.VideoPreset.default)
						Text("High Quality").tag(SettingsStore.VideoPreset.highQuality)
						Text("High Quality + Spatial Upscaling").tag(SettingsStore.VideoPreset.highQualitySpatial)
						Text("High Quality + Advanced Spatial Upscaling").tag(SettingsStore.VideoPreset.highQualityAdvancedSpatial)
						Text("Custom").tag(SettingsStore.VideoPreset.custom)
					}
				}
				Row("Frame Delivery:", default: "(Direct Mapping)", help: "The Qt app restarts after a change. ChiakiMac applies it at the next start.") {
					Picker("", selection: $settings.directFrameMapping) {
						Text("Direct Mapping").tag(true)
						Text("Frame Queue").tag(false)
					}
				}
				Row("Frame Mixer:", default: "(None)") {
					Picker("", selection: $settings.placeboFrameMixer) {
						Text("None").tag(SettingsStore.PlaceboFrameMixer.none)
						Text("Oversample").tag(SettingsStore.PlaceboFrameMixer.oversample)
						Text("Hermite").tag(SettingsStore.PlaceboFrameMixer.hermite)
						Text("Linear").tag(SettingsStore.PlaceboFrameMixer.linear)
						Text("Cubic").tag(SettingsStore.PlaceboFrameMixer.cubic)
					}
					.disabled(settings.directFrameMapping)
				}
				// Vulkan is the only renderer: the OpenGL fallback is dropped (D14)
				Row("Vulkan Deferred Swap:", default: "(Unchecked)") {
					Toggle("", isOn: $settings.vulkanDeferredSwap)
				}
				if settings.videoPreset == .custom {
					Row("Custom Renderer Settings") {
						Button("Open") { showPlacebo = true }
					}
				}
				Row("Display Settings") {
					Button("Open") { showDisplay = true }
				}
			} footer: {
				Text("Frame delivery changes apply at the next start of ChiakiMac.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}

		/// Qt: the index of the stored name, else 0; choosing index 0 ("none") stores "".
		private var decoderBinding: Binding<String> {
			Binding(
				get: { Decoders.selection(for: settings.decoder) },
				set: { settings.decoder = Decoders.storedValue(for: $0) })
		}
	}

	/// The choices and the rules of the "Video Pipeline" row (C5 of docs/native-video/README.md).
	enum VideoPipelineValues {
		struct Choice {
			let value: SettingsStore.VideoPipeline
			let label: String
		}

		/// One choice per `SettingsStore.VideoPipeline` case, in the order of the cases.
		static let choices: [Choice] = [
			Choice(value: .placebo, label: "Placebo (FFmpeg + libplacebo)"),
			Choice(value: .ffmpegMetal, label: "FFmpeg + Metal"),
			Choice(value: .native, label: "Native (VideoToolbox + Metal)"),
		]

		/// The placebo rows and screens (render preset, frame delivery, frame mixer, deferred
		/// swap, custom renderer settings, display settings) show only for placebo.
		@MainActor static func showsPlaceboRows(_ s: SettingsStore) -> Bool {
			s.videoPipeline == .placebo
		}

		/// The "Metal Renderer Settings: Open" row shows for ffmpeg-metal and native.
		@MainActor static func showsMetalRows(_ s: SettingsStore) -> Bool {
			s.videoPipeline != .placebo
		}

		/// The "Hardware Decoder" row is for FFmpeg; the native pipeline decodes with
		/// VideoToolbox, so the row hides there.
		@MainActor static func showsHardwareDecoder(_ s: SettingsStore) -> Bool {
			s.videoPipeline != .native
		}

		/// ffmpeg-metal with the software decoder ("none") falls back to placebo (C4).
		@MainActor static func needsHardwareDecoder(_ s: SettingsStore) -> Bool {
			s.videoPipeline == .ffmpegMetal && Session.hardwareDecoderName(s.decoder) == nil
		}
	}

	/// The hardware decoder choices (QmlSettings::availableDecoders).
	enum Decoders {
		/// `SettingsStore.availableDecoders`.
		static var available: [String] { SettingsStore.availableDecoders }

		static func selection(for stored: String) -> String {
			available.contains(stored) ? stored : available[0]
		}

		static func storedValue(for selection: String) -> String {
			selection == available[0] ? "" : selection
		}
	}

	/// A sheet with a title bar and a Close button, for the sub-screens.
	struct SheetFrame<Content: View>: View {
		let title: String
		@Binding var isPresented: Bool
		@ViewBuilder let content: () -> Content

		var body: some View {
			VStack(spacing: 0) {
				HStack {
					Text(title).font(.headline)
					Spacer()
					Button("Close") { isPresented = false }
						.keyboardShortcut(.cancelAction)
				}
				.padding(12)
				Divider()
				content()
			}
			.frame(minWidth: 720, idealWidth: 780, minHeight: 560, idealHeight: 640)
		}
	}
}
