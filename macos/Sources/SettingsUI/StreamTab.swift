// The "Stream" tab of SettingsDialog.qml: resolution, FPS, bitrate and codec for local and
// remote streams, for the console that "Settings for:" selects.

import SwiftUI

extension SettingsUI {
	enum Console: String, CaseIterable, Hashable {
		case ps4 = "PS4", ps5 = "PS5"
	}

	struct StreamTab: View {
		@Bindable var settings: SettingsStore
		/// The Qt dialog starts with PS5 (`selectedConsole: SettingsDialog.Console.PS5`).
		@State private var console: Console = .ps5

		var body: some View {
			Form {
				Section {
					Row("Settings for:") {
						Picker("", selection: $console) {
							ForEach(Console.allCases, id: \.self) { Text($0.rawValue).tag($0) }
						}
						.pickerStyle(.segmented)
						.fixedSize()
					}
				}
				switch console {
				case .ps4:
					slotSection("Local",
						resolution: \.resolutionLocalPS4, fps: \.fpsLocalPS4, bitrate: \.bitrateLocalPS4,
						resolutionLabels: StreamValues.resolutionLabelsPS4, codec: nil)
					slotSection("Remote",
						resolution: \.resolutionRemotePS4, fps: \.fpsRemotePS4, bitrate: \.bitrateRemotePS4,
						resolutionLabels: StreamValues.resolutionLabelsPS4, codec: nil)
				case .ps5:
					slotSection("Local",
						resolution: \.resolutionLocalPS5, fps: \.fpsLocalPS5, bitrate: \.bitrateLocalPS5,
						resolutionLabels: StreamValues.resolutionLabelsPS5Local, codec: \.codecLocalPS5)
					slotSection("Remote",
						resolution: \.resolutionRemotePS5, fps: \.fpsRemotePS5, bitrate: \.bitrateRemotePS5,
						resolutionLabels: StreamValues.resolutionLabelsPS5Remote, codec: \.codecRemotePS5)
				}
			}
			.formStyle(.grouped)
		}

		private func slotSection(
			_ title: String,
			resolution: ReferenceWritableKeyPath<SettingsStore, SettingsStore.Resolution>,
			fps: ReferenceWritableKeyPath<SettingsStore, SettingsStore.FPS>,
			bitrate: ReferenceWritableKeyPath<SettingsStore, Int>,
			resolutionLabels: [String],
			codec: ReferenceWritableKeyPath<SettingsStore, SettingsStore.Codec>?
		) -> some View {
			Section(title) {
				Row("Resolution:") {
					Picker("", selection: Binding(
						get: { settings[keyPath: resolution] },
						set: { StreamValues.setResolution($0, resolution, bitrate, in: settings) })
					) {
						ForEach(Array(SettingsStore.Resolution.allCases.enumerated()), id: \.offset) { index, value in
							Text(resolutionLabels[index]).tag(value)
						}
					}
				}
				Row("FPS:") {
					Picker("", selection: Binding(
						get: { settings[keyPath: fps] },
						set: { settings[keyPath: fps] = $0 })
					) {
						Text("30 fps").tag(SettingsStore.FPS.fps30)
						Text("60 fps (Default)").tag(SettingsStore.FPS.fps60)
					}
				}
				let defaultMbps = StreamValues.defaultBitrateMbps(settings[keyPath: resolution])
				SliderRow("Bitrate:",
					value: Binding(
						get: { StreamValues.sliderMbps(stored: settings[keyPath: bitrate], resolution: settings[keyPath: resolution]) },
						set: { settings[keyPath: bitrate] = Int(($0 * 1000).rounded()) }),
					in: 2...100, step: 1) { value in
					"\(Int(value.rounded())) Mbps (\(defaultMbps) Mbps)"
				}
				if let codec {
					Row("Codec:") {
						Picker("", selection: Binding(
							get: { settings[keyPath: codec] },
							set: { settings[keyPath: codec] = $0 })
						) {
							Text("H264").tag(SettingsStore.Codec.h264)
							Text("H265 (Default)").tag(SettingsStore.Codec.h265)
							Text("H265 HDR").tag(SettingsStore.Codec.h265HDR)
						}
					}
				}
			}
		}
	}

	/// The value rules of the Stream tab (SettingsDialog.qml).
	enum StreamValues {
		static let resolutionLabelsPS4 = ["360p", "540p", "720p (Default)", "1080p (PS5 and PS4 Pro)"]
		static let resolutionLabelsPS5Local = ["360p", "540p", "720p", "1080p (Default)"]
		static let resolutionLabelsPS5Remote = ["360p", "540p", "720p (Default)", "1080p"]

		/// The bitrate that the Qt slider shows when the stored bitrate is 0 (automatic).
		static func defaultBitrateMbps(_ resolution: SettingsStore.Resolution) -> Int {
			switch resolution {
			case .p360: 2
			case .p540: 6
			case .p720: 10
			case .p1080: 15
			}
		}

		/// The slider value: the stored kbit/s in Mbit/s, or the default for the resolution.
		static func sliderMbps(stored kbps: Int, resolution: SettingsStore.Resolution) -> Double {
			kbps / 1000 != 0 ? Double(kbps) / 1000 : Double(defaultBitrateMbps(resolution))
		}

		/// A new resolution also resets the bitrate of the same slot to automatic (0), as Qt does.
		@MainActor
		static func setResolution(_ value: SettingsStore.Resolution,
			_ resolution: ReferenceWritableKeyPath<SettingsStore, SettingsStore.Resolution>,
			_ bitrate: ReferenceWritableKeyPath<SettingsStore, Int>, in settings: SettingsStore) {
			settings[keyPath: resolution] = value
			settings[keyPath: bitrate] = 0
		}
	}
}
