// Shared building blocks of the settings screens.
//
// The Qt dialogs put the default value in brackets to the right of each control, for
// example "(Checked)". `SettingsUI.Row` does the same.

import SwiftUI

extension SettingsUI {
	/// One row: the Qt label on the left, the control and the Qt default text on the right.
	struct Row<Content: View>: View {
		let title: String
		let defaultText: String?
		let help: String?
		@ViewBuilder let content: () -> Content

		init(_ title: String, default defaultText: String? = nil, help: String? = nil, @ViewBuilder content: @escaping () -> Content) {
			self.title = title
			self.defaultText = defaultText
			self.help = help
			self.content = content
		}

		var body: some View {
			LabeledContent {
				HStack(spacing: 10) {
					content()
						.labelsHidden()
					if let defaultText {
						Text(defaultText)
							.font(.callout)
							.foregroundStyle(.secondary)
							.fixedSize()
					}
				}
			} label: {
				Text(title)
			}
			.help(help ?? defaultText.map { "Default: \($0)" } ?? "")
		}
	}

	/// A slider row with the value text to its right, as the Qt sliders show it.
	struct SliderRow: View {
		let title: String
		@Binding var value: Double
		let range: ClosedRange<Double>
		let step: Double
		let defaultText: String?
		let valueText: (Double) -> String

		init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
			default defaultText: String? = nil, valueText: @escaping (Double) -> String) {
			self.title = title
			_value = value
			self.range = range
			self.step = step
			self.defaultText = defaultText
			self.valueText = valueText
		}

		var body: some View {
			Row(title, default: defaultText) {
				Slider(value: $value, in: range, step: step)
					.frame(minWidth: 200, maxWidth: 260)
				Text(valueText(value))
					.monospacedDigit()
					.frame(minWidth: 110, alignment: .leading)
			}
		}
	}

	/// The value text of a Qt slider that shows `value.toFixed(n)`.
	static func fixed(_ value: Double, _ decimals: Int) -> String {
		String(format: "%.\(decimals)f", value)
	}

	/// A `Binding<Double>` over an `Int` setting, for a slider.
	@MainActor
	static func doubleBinding(_ settings: SettingsStore, _ keyPath: ReferenceWritableKeyPath<SettingsStore, Int>) -> Binding<Double> {
		Binding(
			get: { Double(settings[keyPath: keyPath]) },
			set: { settings[keyPath: keyPath] = Int($0.rounded()) })
	}

	/// The choices of the Qt combo boxes for a controller button combo (stream menu and
	/// D-pad touch shortcuts). The stored value is the index in this list.
	static let comboButtonNames: [String] = [
		"Not Used", "Cross", "Moon", "Box", "Pyramid", "Dpad Left", "Dpad Right", "Dpad Up", "Dpad Down",
		"L1", "R1", "L3", "R3", "Options", "Share", "Touchpad", "PS",
	]

	/// One combo box of a button combo.
	struct ComboButtonPicker: View {
		@Binding var selection: Int

		var body: some View {
			Picker("", selection: $selection) {
				ForEach(Array(SettingsUI.comboButtonNames.enumerated()), id: \.offset) { index, name in
					Text(name).tag(index)
				}
			}
			.labelsHidden()
			.fixedSize()
		}
	}

	/// The profile helpers of the settings screens.
	enum Profiles {
		/// The name that the Qt dialogs show for the profile without a name.
		static let defaultName = "default"
	}
}
