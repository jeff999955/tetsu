// The "Audio/Wifi" tab of SettingsDialog.qml.

import SwiftUI

extension SettingsUI {
	struct AudioWifiTab: View {
		@Bindable var settings: SettingsStore
		#if os(macOS)
		/// The Core Audio device lists (task TSK-611). The names are the names that SDL2 listed, so
		/// the stored device settings keep their meaning.
		private let devices = AudioDevices.shared
		private var audioOutputDevices: [String] { devices.outputDevices }
		private var audioInputDevices: [String] { devices.inputDevices }
		#else
		// iPadOS picks the route itself (AVAudioSession): only "Auto" (task TSK-605)
		private var audioOutputDevices: [String] { [] }
		private var audioInputDevices: [String] { [] }
		#endif

		var body: some View {
			Form {
				Section {
					Row("Output Device:", default: "(Auto)") {
						devicePicker(\.audioOutDevice, devices: audioOutputDevices)
					}
					Row("Input Device:", default: "(Auto)") {
						devicePicker(\.audioInDevice, devices: audioInputDevices)
					}
					SliderRow("Audio Buffer Size:",
						value: Binding(
							get: { AudioValues.bufferSliderValue(stored: settings.audioBufferSize) },
							set: { settings.audioBufferSize = AudioValues.bufferStoredValue(slider: $0) }),
						in: 10...100, step: 5, default: "(50 ms)") { value in
						"\(Int(value.rounded())) ms"
					}
					SliderRow("Audio Volume:", value: doubleBinding(settings, \.audioVolume),
						in: 0...128, step: 1, default: "(100%)") { value in
						"\(Int((value / 128 * 100).rounded()))% volume"
					}
					Row("Start Mic Unmuted:", default: "(Unchecked)") {
						Toggle("", isOn: $settings.startMicUnmuted)
					}
					Row("Speech Processing:", default: "(Unchecked)", help: "Noise suppression + echo cancellation") {
						Toggle("", isOn: $settings.speechProcessing)
						Text("Noise suppression + echo cancellation")
					}
					if settings.speechProcessing {
						SliderRow("Noise To Suppress:", value: doubleBinding(settings, \.noiseSuppressLevel),
							in: 0...60, step: 1, default: "(6 dB)") { "\(Int($0.rounded())) dB" }
						SliderRow("Echo To Suppress:", value: doubleBinding(settings, \.echoSuppressLevel),
							in: 0...60, step: 1, default: "(30 dB)") { "\(Int($0.rounded())) dB" }
					}
				}
				Section {
					SliderRow("Weak Wifi Notification:", value: doubleBinding(settings, \.wifiDroppedNotif),
						in: 0...100, step: 1, default: "(3%)") { ">= \(Int($0.rounded()))% dropped packets" }
					SliderRow("Packet Loss Reported Max:",
						value: Binding(
							get: { Double(AudioValues.packetLossPercent(settings.packetLossReportedMax)) },
							set: { settings.packetLossReportedMax = Double(Int($0.rounded())) / 100 }),
						in: 0...100, step: 1, default: "(5%)") { "\(Int($0.rounded()))% packet loss" }
					Row("Request IDR Frame on FEC Failure", default: "(Checked)") {
						Toggle("", isOn: $settings.iDROnFECFailureEnabled)
					}
					Row("Show Stream Stats During Gameplay", default: "(Unchecked)") {
						Toggle("", isOn: $settings.showStreamStats)
					}
				}
			}
			.formStyle(.grouped)
			#if os(macOS)
			.onAppear { devices.refresh() }
			#endif
		}

		/// "Auto" stores "". A stored device that is not connected stays selectable.
		private func devicePicker(_ keyPath: ReferenceWritableKeyPath<SettingsStore, String>, devices: [String]) -> some View {
			let stored = settings[keyPath: keyPath]
			let names = !stored.isEmpty && !devices.contains(stored) ? devices + [stored] : devices
			return Picker("", selection: Binding(
				get: { settings[keyPath: keyPath] },
				set: { settings[keyPath: keyPath] = $0 })
			) {
				Text("Auto").tag("")
				ForEach(names, id: \.self) { Text($0).tag($0) }
			}
		}
	}

	/// The value rules of the Audio/Wifi tab (SettingsDialog.qml, QmlSettings).
	enum AudioValues {
		/// The slider shows milliseconds in 5 ms steps. The stored value is in bytes: 192 bytes
		/// are 1 ms (48 kHz, 2 channels, 16 bit), so 1920 is 10 ms. 0 (automatic) shows as 50.
		static func bufferSliderValue(stored: Int) -> Double {
			let ms = Double(stored) / 192
			return ms != 0 ? ms : 50
		}

		static func bufferStoredValue(slider: Double) -> Int {
			Int((slider / 5).rounded()) * 5 * 192
		}

		/// QmlSettings gives QML the fraction times 100, truncated to an int.
		static func packetLossPercent(_ fraction: Double) -> Int {
			Int(fraction * 100 + 1e-9)
		}
	}
}
