// The controller mapping flow (task I5). A port of the controller mapping part of
// gui/src/qmlbackend.cpp: beginControllerMapping, controllerMappingUpdate,
// controllerMappingSelectButton, updateButton, controllerMappingReset,
// controllerMappingApply, controllerMappingQuit and updateControllerMappings.

import Foundation
import Observation
import CChiaki

extension Input {
	/// The buttons of the mapping screen and their SDL mapping keys, in button order
	/// (qmlbackend.cpp `currentControllerMapping` and `updateButton`).
	static let mappingButtons: [(button: UInt32, sdlKey: String)] = [
		(CHIAKI_CONTROLLER_BUTTON_CROSS.rawValue, "a"),
		(CHIAKI_CONTROLLER_BUTTON_MOON.rawValue, "b"),
		(CHIAKI_CONTROLLER_BUTTON_BOX.rawValue, "x"),
		(CHIAKI_CONTROLLER_BUTTON_PYRAMID.rawValue, "y"),
		(CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT.rawValue, "dpleft"),
		(CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue, "dpright"),
		(CHIAKI_CONTROLLER_BUTTON_DPAD_UP.rawValue, "dpup"),
		(CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN.rawValue, "dpdown"),
		(CHIAKI_CONTROLLER_BUTTON_L1.rawValue, "leftshoulder"),
		(CHIAKI_CONTROLLER_BUTTON_R1.rawValue, "rightshoulder"),
		(CHIAKI_CONTROLLER_BUTTON_L3.rawValue, "leftstick"),
		(CHIAKI_CONTROLLER_BUTTON_R3.rawValue, "rightstick"),
		(CHIAKI_CONTROLLER_BUTTON_OPTIONS.rawValue, "start"),
		(CHIAKI_CONTROLLER_BUTTON_SHARE.rawValue, "back"),
		(CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue, "touchpad"),
		(CHIAKI_CONTROLLER_BUTTON_PS.rawValue, "guide"),
		(Input.l2Button, "lefttrigger"),
		(Input.r2Button, "righttrigger"),
		(ButtonExt.leftX, "leftx"),
		(ButtonExt.leftY, "lefty"),
		(ButtonExt.rightX, "rightx"),
		(ButtonExt.rightY, "righty"),
		(ButtonExt.misc1, "misc1"),
	]

	/// An SDL game controller mapping string, split up.
	struct SDLMapping: Equatable {
		var guid: String
		/// The controller name field ("*" is replaced by the caller).
		var type: String
		/// SDL key ("a", "leftx", "platform") to its values ("b0", "h0.1", "Mac OS X").
		var mappings: [String: [String]]

		/// Keys that are not buttons (they are not in the physical button list).
		static func isButtonKey(_ key: String) -> Bool {
			key != "crc" && key != "platform" && key != "type" && key != "hint" && !key.hasPrefix("sdk")
		}

		/// Parses "<guid>,<name>,key:value,...". Nil if it has fewer than two fields.
		init?(_ string: String) {
			var fields = string.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
			guard fields.count >= 2 else { return nil }
			guid = fields.removeFirst()
			type = fields.removeFirst()
			mappings = [:]
			for field in fields {
				var parts = field.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
				guard parts.count >= 2 else { continue }
				let key = parts.removeFirst()
				mappings[key, default: []].append(contentsOf: parts)
			}
		}

		/// Physical button ("b0") to SDL key ("a").
		var physicalButtons: [String: String] {
			var result: [String: String] = [:]
			for (key, values) in mappings where Self.isButtonKey(key) {
				for value in values {
					result[value] = key
				}
			}
			return result
		}

		/// The stored form without the GUID: "<name>,key:value,..." with the keys sorted
		/// (`controllerMappingApply`; QMap iterates in key order).
		static func storedString(type: String, mappings: [String: [String]]) -> String {
			var result = type
			for key in mappings.keys.sorted() {
				for value in mappings[key] ?? [] {
					result += ",\(key):\(value)"
				}
			}
			return result
		}
	}

	/// Replaces or adds the mapping of `vidpid` (Settings::SetControllerMapping).
	static func upsertMapping(_ list: [ControllerMapping], vidpid: String, mapping: String) -> [ControllerMapping] {
		var list = list
		if let i = list.firstIndex(where: { $0.vidpid == vidpid }) {
			list[i].mapping = mapping
		} else {
			list.append(ControllerMapping(vidpid: vidpid, mapping: mapping))
		}
		return list
	}

	/// Adds a mapping to SDL. Returns false and logs the SDL error if it fails.
	@discardableResult
	static func addSDLMapping(_ mapping: String, guid: String) -> Bool {
		let result = SDL_GameControllerAddMapping(mapping)
		switch result {
		case -1:
			log.warning("Error setting controller mapping for guid \(guid): \(String(cString: SDL_GetError()))")
			return false
		case 0:
			log.info("Updated controller mapping for guid \(guid)")
		default:
			log.info("Added controller mapping for guid \(guid)")
		}
		return true
	}

	// MARK: - Model

	/// The state of the mapping screen.
	@Observable
	@MainActor
	final class ControllerMappingModel {
		enum Phase: Equatable {
			case idle
			/// Waiting for a button press that chooses the controller.
			case choosingController(reset: Bool)
			/// A controller is chosen; its buttons can be changed.
			case mapping
		}

		/// One line of the mapping screen.
		struct Row: Identifiable, Equatable {
			var button: UInt32
			var name: String
			var physical: [String]
			var id: UInt32 { button }
		}

		private(set) var phase: Phase = .idle
		/// The name of the chosen controller (`currentControllerType`).
		private(set) var controllerType = ""
		private(set) var mappings: [String: [String]] = [:]
		/// The mapping differs from the applied one (`controllerMappingAltered`).
		private(set) var altered = false
		/// The controller had no mapping of this app yet (`controllerMappingDefaultMapping`).
		private(set) var isDefaultMapping = false
		/// The button that waits for a physical button: (button, slot 0 or 1).
		private(set) var capturing: (button: UInt32, slot: Int)?
		/// Shown once, then cleared by the view.
		var message: String?
		var enableAnalogStickMapping = false {
			didSet { controller?.enableAnalogStickMapping = enableAnalogStickMapping }
		}

		@ObservationIgnored private let settings: SettingsStore
		@ObservationIgnored private let controllerManager: ControllerManager
		@ObservationIgnored private var controller: Controller?
		@ObservationIgnored private var guid = ""
		@ObservationIgnored private var vidpid = ""
		@ObservationIgnored private var applied: [String: [String]] = [:]
		@ObservationIgnored private var physical: [String: String] = [:]
		/// The SDL mapping of each GUID before this app changed it, for a reset.
		@ObservationIgnored private var originals: [String: String] = [:]

		init(settings: SettingsStore, controllerManager: ControllerManager) {
			self.settings = settings
			self.controllerManager = controllerManager
		}

		var rows: [Row] {
			guard phase == .mapping else { return [] }
			return Input.mappingButtons.map { Row(button: $0.button, name: Input.buttonName($0.button), physical: mappings[$0.sdlKey] ?? []) }
		}

		var capturingSlot: Int? { capturing?.slot }

		// MARK: Stored mappings

		/// Applies the stored mappings to new controllers (`updateControllers` and
		/// `updateControllerMappings`).
		func controllersChanged(added: [Controller], removed: [Controller]) {
			if let controller, removed.contains(where: { $0 === controller }) {
				quit()
			}
			for controller in added {
				migrateGUIDMapping(controller)
				applyStoredMapping(to: controller)
			}
		}

		/// Older Qt versions stored a mapping under the platform GUID. Move it to the VID/PID.
		private func migrateGUIDMapping(_ controller: Controller) {
			var list = settings.controllerMappings
			guard let i = list.firstIndex(where: { $0.vidpid == controller.guid }) else { return }
			var mapping = list[i].mapping
			if let comma = mapping.firstIndex(of: ",") {
				mapping = String(mapping[mapping.index(after: comma)...])
			}
			list.remove(at: i)
			settings.controllerMappings = Input.upsertMapping(list, vidpid: controller.vidPid.string, mapping: mapping)
			Input.log.info("Migrated controller mapping from GUID \(controller.guid) to VID/PID \(controller.vidPid.string)")
		}

		private func applyStoredMapping(to controller: Controller) {
			guard let stored = settings.controllerMappings.first(where: { $0.vidpid == controller.vidPid.string }) else { return }
			if originals[controller.guid] == nil, let original = controller.sdlMapping {
				originals[controller.guid] = original
			}
			Input.addSDLMapping("\(controller.guid),\(stored.mapping)", guid: controller.guid)
		}

		// MARK: Flow

		/// `beginControllerMapping`: the next button press chooses the controller.
		func begin(reset: Bool) {
			quit()
			phase = .choosingController(reset: reset)
			controllerManager.waitingForMappingController = true
		}

		/// `controllerMappingUpdate`.
		func controllerChosen(_ controller: Controller) {
			guard case .choosingController(let reset) = phase else { return }
			if controller.isSteamVirtual && !reset {
				quit()
				message = "Steam virtual controllers are mapped in Steam. Change the mapping in Steam's controller settings."
				return
			}
			guard let original = controller.sdlMapping, var parsed = SDLMapping(original) else {
				Input.log.warning("Error retrieving controller mapping: \(String(cString: SDL_GetError()))")
				quit()
				return
			}
			Input.log.info("Original controller mapping: \(original)")
			self.controller = controller
			guid = parsed.guid
			vidpid = controller.vidPid.string
			isDefaultMapping = originals[guid] == nil
			if originals[guid] == nil {
				originals[guid] = original
			}
			if parsed.type == "*" {
				parsed.type = controller.joystickName.isEmpty ? "Unidentified Controller" : controller.joystickName
			}
			if reset {
				resetMapping()
				return
			}
			controller.enableAnalogStickMapping = enableAnalogStickMapping
			controllerType = parsed.type
			mappings = parsed.mappings
			physical = parsed.physicalButtons
			applied = mappings
			altered = false
			phase = .mapping
		}

		/// `controllerMappingSelectButton`: wait for a physical button for `button`.
		func selectButton(_ button: UInt32, slot: Int) {
			guard phase == .mapping, let controller else { return }
			capturing = (button, slot)
			controller.updatingMappingButton = true
		}

		/// `controllerMappingButtonQuit`: stop waiting.
		func cancelCapture() {
			controller?.updatingMappingButton = false
			capturing = nil
		}

		/// A physical button arrived from the controller (`controllerMappingChangeButton`).
		func buttonCaptured(_ physicalButton: String, from controller: Controller) {
			guard phase == .mapping, controller === self.controller, let capturing else { return }
			self.capturing = nil
			updateButton(capturing.button, physical: physicalButton, slot: capturing.slot)
		}

		/// `updateButton`: give `physical` to `button` in slot `slot`.
		func updateButton(_ button: UInt32, physical physicalButton: String, slot: Int) {
			guard let key = Input.mappingButtons.first(where: { $0.button == button })?.sdlKey else { return }
			let oldKey = physical[physicalButton] ?? ""
			if key == oldKey { return }
			if !oldKey.isEmpty {
				var oldValues = mappings[oldKey] ?? []
				if oldValues.count > 1 {
					oldValues.removeAll { $0 == physicalButton }
					mappings[oldKey] = oldValues
				} else {
					mappings[oldKey] = nil
				}
			}
			var values = mappings[key] ?? []
			if values.count > slot {
				physical[values[slot]] = ""
				values.remove(at: slot)
			}
			if slot == 0 {
				values.insert(physicalButton, at: 0)
			} else {
				values.append(physicalButton)
			}
			mappings[key] = values
			physical[physicalButton] = key
			altered = mappings != applied
		}

		/// `controllerMappingApply`: store the mapping and give it to SDL.
		func apply() {
			guard phase == .mapping else { return }
			let stored = SDLMapping.storedString(type: controllerType, mappings: mappings)
			if let original = originals[guid], let parsedOriginal = SDLMapping(original), parsedOriginal.mappings == mappings {
				// The user changed it back to the default: remove the stored mapping
				removeStoredMapping()
				Input.addSDLMapping(original, guid: guid)
			} else {
				settings.controllerMappings = Input.upsertMapping(settings.controllerMappings, vidpid: vidpid, mapping: stored)
				for c in controllerManager.controllers where c.vidPid.string == vidpid {
					if originals[c.guid] == nil, let original = c.sdlMapping {
						originals[c.guid] = original
					}
					Input.addSDLMapping("\(c.guid),\(stored)", guid: c.guid)
				}
			}
			applied = mappings
			altered = false
		}

		/// `controllerMappingReset`: remove the stored mapping and give SDL the original.
		private func resetMapping() {
			if settings.controllerMappings.contains(where: { $0.vidpid == vidpid }) {
				removeStoredMapping()
				if let original = originals[guid] {
					Input.addSDLMapping(original, guid: guid)
				}
				message = "The controller mapping is reset to the default."
			}
			quit()
		}

		private func removeStoredMapping() {
			settings.controllerMappings = settings.controllerMappings.filter { $0.vidpid != vidpid }
		}

		/// `controllerMappingQuit`.
		func quit() {
			controllerManager.waitingForMappingController = false
			controller?.updatingMappingButton = false
			controller?.enableAnalogStickMapping = false
			controller = nil
			enableAnalogStickMapping = false
			isDefaultMapping = false
			altered = false
			capturing = nil
			guid = ""
			vidpid = ""
			controllerType = ""
			mappings = [:]
			applied = [:]
			physical = [:]
			phase = .idle
		}
	}
}
