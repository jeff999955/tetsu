// The list of connected controllers for the settings (task I6).

import SwiftUI
import CChiaki

/// The list of connected controllers. SettingsUI shows it in the "Controllers" tab.
public struct ConnectedControllersView: View {
	@Environment(\.appNavigator) private var navigator

	public init() {}

	public var body: some View {
		// The SDL controller manager left Input.Manager (task WZ step 2); step 3 lists GameController
		if let manager = Optional<Input.ControllerManager>.none {
			Input.ControllerList(manager: manager)
		} else {
			Text("The controller list is not available here.")
				.foregroundStyle(.secondary)
		}
	}
}

extension Input {
	/// A readable name of an SDL controller type.
	static func typeName(_ type: SDL_GameControllerType) -> String {
		switch type {
		case SDL_CONTROLLER_TYPE_PS3: "PlayStation 3"
		case SDL_CONTROLLER_TYPE_PS4: "PlayStation 4"
		case SDL_CONTROLLER_TYPE_PS5: "PlayStation 5"
		case SDL_CONTROLLER_TYPE_XBOX360: "Xbox 360"
		case SDL_CONTROLLER_TYPE_XBOXONE: "Xbox One"
		case SDL_CONTROLLER_TYPE_NINTENDO_SWITCH_PRO: "Nintendo Switch Pro"
		case SDL_CONTROLLER_TYPE_VIRTUAL: "Virtual"
		case SDL_CONTROLLER_TYPE_AMAZON_LUNA: "Amazon Luna"
		case SDL_CONTROLLER_TYPE_GOOGLE_STADIA: "Google Stadia"
		case SDL_CONTROLLER_TYPE_NVIDIA_SHIELD: "NVIDIA Shield"
		case SDL_CONTROLLER_TYPE_NINTENDO_SWITCH_JOYCON_LEFT, SDL_CONTROLLER_TYPE_NINTENDO_SWITCH_JOYCON_RIGHT,
			SDL_CONTROLLER_TYPE_NINTENDO_SWITCH_JOYCON_PAIR: "Nintendo Joy-Con"
		default: "Game controller"
		}
	}

	/// The battery text, or nil if SDL does not know it.
	static func batteryText(_ level: SDL_JoystickPowerLevel) -> String? {
		switch level {
		case SDL_JOYSTICK_POWER_EMPTY: "Battery empty"
		case SDL_JOYSTICK_POWER_LOW: "Battery low"
		case SDL_JOYSTICK_POWER_MEDIUM: "Battery medium"
		case SDL_JOYSTICK_POWER_FULL: "Battery full"
		case SDL_JOYSTICK_POWER_WIRED: "Wired"
		default: nil
		}
	}

	struct ControllerList: View {
		var manager: ControllerManager

		var body: some View {
			// The battery level has no SDL event; read it again every 5 s
			TimelineView(.periodic(from: .now, by: 5)) { _ in
				VStack(alignment: .leading, spacing: 8) {
					if manager.controllers.isEmpty {
						Text("No controller is connected.")
							.foregroundStyle(.secondary)
					}
					ForEach(manager.controllers) { controller in
						row(controller)
					}
				}
			}
		}

		private func row(_ controller: Controller) -> some View {
			HStack(spacing: 10) {
				Image(systemName: "gamecontroller")
				VStack(alignment: .leading, spacing: 2) {
					Text(controller.joystickName.isEmpty ? "Controller" : controller.joystickName)
					Text(details(controller))
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}

		private func details(_ controller: Controller) -> String {
			var parts = [Input.typeName(controller.controllerType), controller.vidPid.string]
			if let battery = Input.batteryText(controller.powerLevel) {
				parts.append(battery)
			}
			return parts.joined(separator: " · ")
		}
	}
}
