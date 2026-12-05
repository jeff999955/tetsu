// The "Controllers" tab of SettingsDialog.qml.
//
// The connected controllers come from GameController (ConnectedControllersView). The Qt
// "Change Controller Mapping" and "Reset Controller Mapping" buttons are gone (DEC-606): apps
// cannot remap GameController buttons; macOS System Settings > Game Controllers can. The
// stored `controller_mappings.*` keys stay, unread.

import SwiftUI

extension SettingsUI {
	struct ControllersTab: View {
		@Bindable var settings: SettingsStore

		var body: some View {
			Form {
				Section("Connected Controllers") {
					ConnectedControllersView()
				}
				Section("Controller Mapping") {
					Text("To remap the buttons, use System Settings > Game Controllers.")
						.foregroundStyle(.secondary)
				}
				Section {
					Row("Background Controller Events:", default: "(Checked)") {
						Toggle("", isOn: $settings.allowJoystickBackgroundEvents)
						Text("Process controller input when application is in background")
					}
					Row("Dpad Touchpad Emulation", default: "(Checked)") {
						Toggle("", isOn: $settings.dpadTouchEnabled)
					}
					if settings.dpadTouchEnabled {
						SliderRow("Dpad Touch Increment:", value: doubleBinding(settings, \.dpadTouchIncrement),
							in: 1...1079, step: 1, default: "(0.3 mm)") { value in
							"\(ControllerValues.millimeters(Int(value.rounded()))) mm"
						}
						Row("Dpad Regular/Touch Combo:", default: "(L1+R1+dpad Up)") {
							ComboButtonPicker(selection: $settings.dpadTouchShortcut1)
							ComboButtonPicker(selection: $settings.dpadTouchShortcut2)
							ComboButtonPicker(selection: $settings.dpadTouchShortcut3)
							ComboButtonPicker(selection: $settings.dpadTouchShortcut4)
						}
					}
					Row("Buttons By Position:", default: "(Unchecked)") {
						Toggle("", isOn: $settings.buttonsByPosition)
						Text("Use buttons by position instead of by label")
					}
					Row("Rumble Haptics:", default: "(Normal)") {
						Picker("", selection: $settings.rumbleHapticsIntensity) {
							Text("Off").tag(SettingsStore.RumbleHapticsIntensity.off)
							Text("Very Weak").tag(SettingsStore.RumbleHapticsIntensity.veryWeak)
							Text("Weak").tag(SettingsStore.RumbleHapticsIntensity.weak)
							Text("Normal").tag(SettingsStore.RumbleHapticsIntensity.normal)
							Text("Strong").tag(SettingsStore.RumbleHapticsIntensity.strong)
							Text("Very Strong").tag(SettingsStore.RumbleHapticsIntensity.veryStrong)
						}
					}
					SliderRow("True Haptics Intensity:", value: $settings.hapticOverride,
						in: 0...2, step: 0.1, default: "(console setting)") { value in
						ControllerValues.hapticText(value)
					}
				}
			}
			.formStyle(.grouped)
		}
	}

	/// The value texts of the Controllers tab.
	enum ControllerValues {
		/// Qt: `value / 100` mm (JavaScript number text).
		static func millimeters(_ increment: Int) -> String {
			let mm = Double(increment) / 100
			return mm == mm.rounded() ? String(Int(mm)) : String(format: "%g", mm)
		}

		/// Qt: "console setting" near 1.0, else "N % console setting".
		static func hapticText(_ value: Double) -> String {
			if value > 0.99 && value < 1.01 { return "console setting" }
			return "\(Int((value * 100).rounded())) % console setting"
		}
	}
}
