// The list of connected controllers for the settings (TSK-204 step 6; GameController since task TSK-612).

import GameController
import SwiftUI

/// The list of connected controllers. SettingsUI shows it in the "Controllers" tab.
public struct ConnectedControllersView: View {
	/// Changes on a connect or disconnect, so the list reads the controllers again.
	@State private var generation = 0

	public init() {}

	public var body: some View {
		// GameController has no battery event: read the list again every 5 s
		TimelineView(.periodic(from: .now, by: 5)) { _ in
			let _ = generation
			Input.ControllerList(controllers: GCController.controllers())
		}
		.onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in generation += 1 }
		.onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in generation += 1 }
	}
}

extension Input {
	/// The text of a GameController battery, or nil if it is not known.
	static func batteryText(level: Float, state: GCDeviceBattery.State) -> String? {
		let percent = "\(Int((min(max(level, 0), 1) * 100).rounded())) %"
		switch state {
		case .charging: return "Charging, \(percent)"
		case .full: return "Battery full"
		case .discharging: return "Battery \(percent)"
		default: return nil
		}
	}

	struct ControllerList: View {
		var controllers: [GCController]

		var body: some View {
			// The source uses one controller (Input.GameControllerSource.preferred)
			let used = Input.GameControllerSource.preferred(controllers)
			VStack(alignment: .leading, spacing: 8) {
				if controllers.isEmpty {
					Text("No controller is connected.")
						.foregroundStyle(.secondary)
				}
				ForEach(controllers, id: \.self) { controller in
					row(controller, used: controller === used)
				}
				if controllers.count > 1 {
					Text("The stream uses one controller: the first DualSense, else the first gamepad.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}

		private func row(_ controller: GCController, used: Bool) -> some View {
			HStack(spacing: 10) {
				Image(systemName: "gamecontroller")
				VStack(alignment: .leading, spacing: 2) {
					Text(controller.vendorName ?? "Controller")
					Text(details(controller, used: used))
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}

		private func details(_ controller: GCController, used: Bool) -> String {
			var parts = [controller.productCategory]
			if let battery = controller.battery,
				let text = Input.batteryText(level: battery.batteryLevel, state: battery.batteryState) {
				parts.append(text)
			}
			if used {
				parts.append("Used in the stream")
			} else if controller.extendedGamepad == nil {
				parts.append("Not a gamepad: not used")
			}
			return parts.joined(separator: " · ")
		}
	}
}
