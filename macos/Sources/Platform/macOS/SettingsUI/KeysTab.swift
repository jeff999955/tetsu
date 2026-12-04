// The "Keys" tab of SettingsDialog.qml: the keyboard-to-controller map.
//
// The map is stored in `SettingsStore.keyMapping` as Qt stores it: `keymap.<button>` = the
// QKeySequence text of the key (for example "Return", "Esc", "Ins"). Only changed buttons
// are stored; the defaults are those of settings.cpp `GetControllerMapping`. The key names
// and the defaults come from Core `KeyNames`, which Input reads too.

import AppKit
import SwiftUI

extension SettingsUI {
	struct KeysTab: View {
		@Bindable var settings: SettingsStore
		@State private var capturing: KeyMap.Button?

		var body: some View {
			Form {
				Section {
					HStack {
						Button("Reset All Keys") { KeyMap.reset(in: settings) }
						Spacer()
						Toggle("Keyboard as controller", isOn: $settings.keyboardEnabled)
						Spacer()
						Toggle("Enable Mouse Touchpad", isOn: $settings.mouseTouchEnabled)
					}
				}
				Section {
					ForEach(KeyMap.buttons) { button in
						LabeledContent(button.name) {
							Button(KeyMap.keyName(for: button, in: settings)) { capturing = button }
								.frame(minWidth: 170)
						}
					}
				}
			}
			.formStyle(.grouped)
			.sheet(item: $capturing) { button in
				KeyCaptureView(button: button) { keyName in
					KeyMap.set(keyName, for: button, in: settings)
					capturing = nil
				} onClose: {
					capturing = nil
				}
			}
		}
	}

	/// The Qt "Key Capture" dialog: the next key press becomes the button's key.
	struct KeyCaptureView: View {
		let button: KeyMap.Button
		let onKey: (String) -> Void
		let onClose: () -> Void
		@State private var monitor: Any?

		var body: some View {
			VStack(spacing: 16) {
				Text("Key Capture").font(.headline)
				Text(button.name).font(.title3)
				Text("Press any key to configure button or click close")
				Button("Close") { onClose() }
			}
			.padding(24)
			.frame(minWidth: 380)
			.onAppear {
				monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
					guard let name = KeyNames.name(for: event) else { return event }
					MainActor.assumeIsolated { onKey(name) }
					return nil
				}
			}
			.onDisappear {
				if let monitor { NSEvent.removeMonitor(monitor) }
				monitor = nil
			}
		}
	}

	/// The controller buttons of the key map and their default keys.
	enum KeyMap {
		struct Button: Identifiable, Hashable {
			/// The chiaki button value (controller.h, settings.h `ControllerButtonExt`).
			let value: Int
			/// `Settings::GetChiakiControllerButtonName`.
			let name: String
			/// The default key, as QKeySequence text (`KeyNames.defaultKeys`).
			var defaultKey: String { KeyNames.defaultKey(for: UInt32(value)) ?? "" }

			var id: Int { value }

			/// The stored name: lower case, spaces replaced by "_" (settings.cpp).
			var storageName: String { KeyNames.storageName(name) }
		}

		/// In the order of the Qt list (the QMap order of the button values).
		static let buttons: [Button] = [
			Button(value: 1 << 0, name: "Cross"),
			Button(value: 1 << 1, name: "Moon"),
			Button(value: 1 << 2, name: "Box"),
			Button(value: 1 << 3, name: "Pyramid"),
			Button(value: 1 << 4, name: "D-Pad Left"),
			Button(value: 1 << 5, name: "D-Pad Right"),
			Button(value: 1 << 6, name: "D-Pad Up"),
			Button(value: 1 << 7, name: "D-Pad Down"),
			Button(value: 1 << 8, name: "L1"),
			Button(value: 1 << 9, name: "R1"),
			Button(value: 1 << 10, name: "L3"),
			Button(value: 1 << 11, name: "R3"),
			Button(value: 1 << 12, name: "Options"),
			Button(value: 1 << 13, name: "Share"),
			Button(value: 1 << 14, name: "Touchpad"),
			Button(value: 1 << 15, name: "PS"),
			Button(value: 1 << 16, name: "L2"),
			Button(value: 1 << 17, name: "R2"),
			Button(value: 1 << 18, name: "Left Stick Right"),
			Button(value: 1 << 19, name: "Left Stick Left"),
			Button(value: 1 << 20, name: "Left Stick Up"),
			Button(value: 1 << 21, name: "Left Stick Down"),
			Button(value: 1 << 22, name: "Right Stick Right"),
			Button(value: 1 << 23, name: "Right Stick Left"),
			Button(value: 1 << 24, name: "Right Stick Up"),
			Button(value: 1 << 25, name: "Right Stick Down"),
		]

		@MainActor
		static func keyName(for button: Button, in settings: SettingsStore) -> String {
			settings.keyMapping[button.storageName] ?? button.defaultKey
		}

		/// `Settings::SetControllerButtonMapping`.
		@MainActor
		static func set(_ keyName: String, for button: Button, in settings: SettingsStore) {
			var map = settings.keyMapping
			map[button.storageName] = keyName
			settings.keyMapping = map
		}

		/// `Settings::ClearKeyMapping`: removes the stored keys of the listed buttons.
		@MainActor
		static func reset(in settings: SettingsStore) {
			var map = settings.keyMapping
			for button in buttons {
				map[button.storageName] = nil
			}
			settings.keyMapping = map
		}
	}
}
