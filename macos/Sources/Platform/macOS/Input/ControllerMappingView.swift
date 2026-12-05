// The controller mapping screen (task I5). A SwiftUI port of
// gui/src/qml/ControllerMappingDialog.qml and the "Controller Capture" dialogs of
// SettingsDialog.qml. SettingsUI shows it in the "Controllers" tab (contract C5).

import SwiftUI
import CChiaki

/// The controller mapping screen. SettingsUI shows it in the "Controllers" tab.
public struct ControllerMappingView: View {
	@Environment(\.appNavigator) private var navigator

	public init() {}

	public var body: some View {
		// The SDL mapping model left Input.Manager (task WZ step 2); step 3 removes this view
		if let model = Optional<Input.ControllerMappingModel>.none {
			Input.MappingContent(model: model)
		} else {
			Text("Controller mapping is not available here.")
				.foregroundStyle(.secondary)
		}
	}
}

extension Input {
	/// The buttons that start the flow, and the sheets of the flow.
	struct MappingContent: View {
		@Bindable var model: ControllerMappingModel

		var body: some View {
			VStack(alignment: .leading, spacing: 8) {
				HStack {
					Button("Create or Update Controller Mapping") { model.begin(reset: false) }
					Button("Reset Controller Mapping") { model.begin(reset: true) }
				}
				Text("Change which button of a controller gives which DualSense button. The mapping is stored for each controller model.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			.sheet(isPresented: choosingBinding) {
				ChooseControllerSheet(model: model)
			}
			.sheet(isPresented: mappingBinding) {
				MappingSheet(model: model)
			}
			.alert(model.message ?? "", isPresented: messageBinding) {
				Button("OK") { model.message = nil }
			}
			.onDisappear { model.quit() }
		}

		private var choosingBinding: Binding<Bool> {
			Binding(get: {
				if case .choosingController = model.phase { return true }
				return false
			}, set: { shown in
				if !shown, case .choosingController = model.phase { model.quit() }
			})
		}

		private var mappingBinding: Binding<Bool> {
			Binding(get: { model.phase == .mapping }, set: { shown in
				if !shown && model.phase == .mapping { model.quit() }
			})
		}

		private var messageBinding: Binding<Bool> {
			Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })
		}
	}

	/// "Controller Capture": choose the controller with a button press.
	struct ChooseControllerSheet: View {
		var model: ControllerMappingModel

		var body: some View {
			VStack(spacing: 16) {
				Text("Controller Capture").font(.headline)
				Text("Choose the controller by pressing any button on the controller.")
				ProgressView()
				Button("Close") { model.quit() }
					.keyboardShortcut(.cancelAction)
			}
			.padding(24)
			.frame(minWidth: 380)
		}
	}

	/// The mapping grid of ControllerMappingDialog.qml.
	struct MappingSheet: View {
		@Bindable var model: ControllerMappingModel

		private let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: 3)

		var body: some View {
			VStack(alignment: .leading, spacing: 12) {
				Text(model.controllerType).font(.headline)
				Toggle("Allow mapping analog sticks and L2/R2", isOn: $model.enableAnalogStickMapping)
				ScrollView {
					LazyVGrid(columns: columns, alignment: .trailing, spacing: 10) {
						ForEach(model.rows) { row in
							HStack(spacing: 8) {
								Text(row.name)
									.frame(minWidth: 110, alignment: .trailing)
								slotButton(row, slot: 0)
								slotButton(row, slot: 1)
							}
						}
					}
					.padding(.vertical, 4)
				}
				HStack {
					Spacer()
					Button("Close") { model.quit() }
						.keyboardShortcut(.cancelAction)
					Button("Update Controller Mapping") {
						model.apply()
						model.quit()
					}
					.keyboardShortcut(.defaultAction)
					.disabled(!model.altered)
				}
			}
			.padding(20)
			.frame(minWidth: 820, minHeight: 520)
			.overlay {
				if let capturing = model.capturing {
					CaptureOverlay(model: model, buttonName: Input.buttonName(capturing.button))
				}
			}
		}

		private func slotButton(_ row: ControllerMappingModel.Row, slot: Int) -> some View {
			Button {
				model.selectButton(row.button, slot: slot)
			} label: {
				Text(row.physical.count > slot ? row.physical[slot] : " ")
					.frame(minWidth: 44)
			}
		}
	}

	/// "Button Capture": wait for one physical button.
	struct CaptureOverlay: View {
		var model: ControllerMappingModel
		var buttonName: String

		var body: some View {
			ZStack {
				Color.black.opacity(0.35)
				VStack(spacing: 14) {
					Text("Button Capture").font(.headline)
					Text("Press any \(model.controllerType) button to map to the DualSense button \(buttonName), or click Close.")
						.multilineTextAlignment(.center)
					Button("Close") { model.cancelCapture() }
						.keyboardShortcut(.cancelAction)
				}
				.padding(24)
				.frame(maxWidth: 420)
				.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
			}
		}
	}
}
