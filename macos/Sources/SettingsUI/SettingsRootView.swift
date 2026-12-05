// The settings window (task TSK-206, contract CON-205). It ports gui/src/qml/SettingsDialog.qml.
//
// Every control binds to its SettingsStore property. No view keeps a copy of a value.
// The tabs, labels, choices and their order are those of the Qt dialog.

import SwiftUI

/// The settings window. App shows it in the Settings scene.
public struct SettingsRootView: View {
	@Environment(\.appNavigator) private var navigator

	public init() {}

	public var body: some View {
		if let settings = navigator?.settings {
			SettingsUI.SettingsTabs(settings: settings)
		} else {
			// Never fall back to SettingsStore(): that is the real settings domain.
			Text("Settings are not available.")
				.foregroundStyle(.secondary)
				.frame(minWidth: 480, minHeight: 320)
		}
	}
}

extension SettingsUI {
	/// The 8 tabs of SettingsDialog.qml, in the Qt order.
	enum Tab: String, CaseIterable, Hashable {
		case general = "General"
		case video = "Video"
		case stream = "Stream"
		case audioWifi = "Audio/Wifi"
		case consoles = "Consoles"
		case keys = "Keys"
		case controllers = "Controllers"
		case config = "Config"

		var systemImage: String {
			switch self {
			case .general: "gearshape"
			case .video: "display"
			case .stream: "antenna.radiowaves.left.and.right"
			case .audioWifi: "speaker.wave.2"
			case .consoles: "gamecontroller"
			case .keys: "keyboard"
			case .controllers: "gamecontroller.fill"
			case .config: "slider.horizontal.3"
			}
		}
	}

	/// The profile bar and the tab view.
	struct SettingsTabs: View {
		@Bindable var settings: SettingsStore
		@State private var tab: Tab = .general

		var body: some View {
			VStack(spacing: 0) {
				ProfileBar(settings: settings)
					.padding(.horizontal, 20)
					.padding(.vertical, 10)
				Divider()
				TabView(selection: $tab) {
					ForEach(Tab.allCases, id: \.self) { tab in
						content(tab)
							.tabItem { Label(tab.rawValue, systemImage: tab.systemImage) }
							.tag(tab)
					}
				}
				.padding(.top, 6)
			}
			.frame(minWidth: 760, idealWidth: 820, minHeight: 600, idealHeight: 700)
		}

		@ViewBuilder
		private func content(_ tab: Tab) -> some View {
			switch tab {
			case .general: GeneralTab(settings: settings)
			case .video: VideoTab(settings: settings)
			case .stream: StreamTab(settings: settings)
			case .audioWifi: AudioWifiTab(settings: settings)
			case .consoles: ConsolesTab(settings: settings)
			#if os(macOS)
			case .keys: KeysTab(settings: settings)
			case .controllers: ControllersTab(settings: settings)
			#else
			// Keys: no keyboard on the iPad. Controllers: the Mac settings of the controllers
			// (background events, D-pad touch, buttons by position) are macOS only.
			case .keys, .controllers: Text("Not available on iPadOS").foregroundStyle(.secondary)
			#endif
			case .config: ConfigTab(settings: settings)
			}
		}
	}

	/// "Profile:" picker above the tabs. The Qt dialog has no such picker (it switches
	/// profiles in "Config > Manage Profiles"); the task asks for one at the top.
	struct ProfileBar: View {
		@Bindable var settings: SettingsStore

		var body: some View {
			HStack {
				Picker("Profile:", selection: Binding(
					get: { settings.currentProfile },
					set: { settings.currentProfile = $0 })
				) {
					Text(Profiles.defaultName).tag("")
					ForEach(settings.profiles, id: \.self) { name in
						Text(name).tag(name)
					}
				}
				.fixedSize()
				Spacer()
				Text("* Defaults in () to right of value or marked with (Default)")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
	}
}
