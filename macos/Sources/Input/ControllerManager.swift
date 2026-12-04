// Controllers through SDL2 (task I1). A port of gui/src/controllermanager.cpp.
//
// SDLRuntime (Core) owns SDL_Init, SDL_Quit and the event pump (contract C7). This file
// registers the controller event handler and opens the controllers with
// SDL_GameControllerOpen. It never inits, quits or pumps SDL.

import AppKit
import Observation
import CChiaki

extension Input {
	/// The touchpad size of a DualSense or DualShock 4 (controllermanager.h PS_TOUCHPAD_MAXX/Y).
	static let controllerTouchpadMaxX: Float = 1920
	static let controllerTouchpadMaxY: Float = 1079

	/// A vendor and product ID pair.
	struct VidPid: Hashable, Sendable {
		var vendor: UInt16
		var product: UInt16

		/// "0xVVVV:0xPPPP", as `Controller::GetVIDPIDString` writes it.
		var string: String {
			String(format: "0x%04x:0x%04x", vendor, product)
		}
	}

	static let dualSenseIDs: Set<VidPid> = [VidPid(vendor: 0x054c, product: 0x0ce6)]
	static let dualSenseEdgeIDs: Set<VidPid> = [VidPid(vendor: 0x054c, product: 0x0df2)]
	static let handheldIDs: Set<VidPid> = [
		VidPid(vendor: 0x28de, product: 0x1205), // Steam Deck
		VidPid(vendor: 0x0b05, product: 0x1abe), // Rog Ally
		VidPid(vendor: 0x17ef, product: 0x6182), // Legion Go
		VidPid(vendor: 0x0db0, product: 0x1901), // MSI Claw
	]
	/// On macOS the Steam virtual controller shows as an Xbox 360 controller.
	static let steamVirtualIDs: Set<VidPid> = [VidPid(vendor: 0x045e, product: 0x028e)]

	/// Pads that SDL also lists as a separate motion-only device (controllermanager.cpp
	/// `chiaki_motion_controller_guids`). A device with one of these GUIDs and no buttons is
	/// skipped.
	static let motionControllerGUIDs: Set<String> = [
		// Sony on Linux
		"03000000341a00003608000011010000", "030000004c0500006802000010010000",
		"030000004c0500006802000010810000", "030000004c0500006802000011010000",
		"030000004c0500006802000011810000", "030000006f0e00001402000011010000",
		"030000008f0e00000300000010010000", "050000004c0500006802000000010000",
		"050000004c0500006802000000800000", "050000004c0500006802000000810000",
		"05000000504c415953544154494f4e00", "060000004c0500006802000000010000",
		"030000004c050000a00b000011010000", "030000004c050000a00b000011810000",
		"030000004c050000c405000011010000", "030000004c050000c405000011810000",
		"030000004c050000cc09000000010000", "030000004c050000cc09000011010000",
		"030000004c050000cc09000011810000", "03000000c01100000140000011010000",
		"050000004c050000c405000000010000", "050000004c050000c405000000810000",
		"050000004c050000c405000001800000", "050000004c050000cc09000000010000",
		"050000004c050000cc09000000810000", "050000004c050000cc09000001800000",
		// Sony on iOS
		"050000004c050000cc090000df070000",
		// Sony on Android
		"050000004c05000068020000dfff3f00", "030000004c050000cc09000000006800",
		"050000004c050000c4050000fffe3f00", "050000004c050000cc090000fffe3f00",
		"050000004c050000cc090000ffff3f00", "35643031303033326130316330353564",
		// Sony on macOS
		"030000004c050000cc09000000000000", "030000004c0500006802000000000000",
		"030000004c0500006802000000010000", "030000004c050000a00b000000010000",
		"030000004c050000c405000000000000", "030000004c050000c405000000010000",
		"030000004c050000cc09000000010000", "03000000c01100000140000000010000",
		// Sony on Windows
		"030000004c050000a00b000000000000", "030000004c050000c405000000000000",
		"030000004c050000cc09000000000000", "03000000250900000500000000000000",
		"030000004c0500006802000000000000", "03000000632500007505000000000000",
		"03000000888800000803000000000000", "030000008f0e00001431000000000000",
	]

	/// An idle controller state (`chiaki_controller_state_set_idle`).
	static func idleState() -> ChiakiControllerState {
		var state = ChiakiControllerState()
		chiaki_controller_state_set_idle(&state)
		return state
	}

	static func guidString(_ guid: SDL_JoystickGUID) -> String {
		var buffer = [CChar](repeating: 0, count: 64)
		SDL_JoystickGetGUIDString(guid, &buffer, Int32(buffer.count))
		return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
	}

	// MARK: - Controller

	/// One open game controller (`Controller` of controllermanager.cpp).
	///
	/// It lives on the main actor: the SDL pump, the stream state and the views all run there,
	/// so the `SDL_GameController` pointer never crosses threads.
	@MainActor
	final class Controller: Identifiable {
		/// The SDL joystick instance ID.
		let id: SDL_JoystickID
		private(set) var handle: OpaquePointer?

		let vidPid: VidPid
		let isDualSense: Bool
		let isDualSenseEdge: Bool
		let isHandheld: Bool
		let isSteamVirtual: Bool
		let isSteamVirtualUnmasked: Bool
		let hasLED: Bool
		let firmwareVersion: UInt16
		/// `SDL_JoystickName`.
		let joystickName: String
		/// The SDL GUID as hex.
		let guid: String

		private(set) var state = Input.idleState()
		private var orientation = OrientationTracker()
		private var accelZero = AccelNewZero()
		private var realAccel = AccelNewZero()
		private var lastMotionTimestamp: UInt32 = 0
		private var touchIDs: [Int64: UInt8] = [:]
		private var micButtonPush = false

		/// Set by the mapping screen: the next joystick button, hat or axis is reported.
		var updatingMappingButton = false
		/// Lets the mapping screen capture axes (sticks, L2, R2) too.
		var enableAnalogStickMapping = false

		init?(id: SDL_JoystickID) {
			var deviceIndex: Int32 = -1
			for i in 0..<SDL_NumJoysticks() where SDL_JoystickGetDeviceInstanceID(i) == id {
				deviceIndex = i
				break
			}
			guard deviceIndex >= 0, let handle = SDL_GameControllerOpen(deviceIndex) else { return nil }
			self.id = id
			self.handle = handle
			if SDL_GameControllerHasSensor(handle, SDL_SENSOR_ACCEL) == SDL_TRUE {
				SDL_GameControllerSetSensorEnabled(handle, SDL_SENSOR_ACCEL, SDL_TRUE)
			}
			if SDL_GameControllerHasSensor(handle, SDL_SENSOR_GYRO) == SDL_TRUE {
				SDL_GameControllerSetSensorEnabled(handle, SDL_SENSOR_GYRO, SDL_TRUE)
			}
			hasLED = SDL_GameControllerHasLED(handle) == SDL_TRUE
			let vidPid = VidPid(vendor: SDL_GameControllerGetVendor(handle), product: SDL_GameControllerGetProduct(handle))
			self.vidPid = vidPid
			isDualSense = Input.dualSenseIDs.contains(vidPid)
			isHandheld = Input.handheldIDs.contains(vidPid)
			isDualSenseEdge = Input.dualSenseEdgeIDs.contains(vidPid)
			firmwareVersion = SDL_GameControllerGetFirmwareVersion(handle)
			let joystick = SDL_GameControllerGetJoystick(handle)
			let sdlGUID = SDL_JoystickGetGUID(joystick)
			guid = Input.guidString(sdlGUID)
			joystickName = SDL_JoystickName(joystick).map { String(cString: $0) } ?? ""
			var guidVendor: UInt16 = 0, guidProduct: UInt16 = 0, guidVersion: UInt16 = 0
			SDL_GetJoystickGUIDInfo(sdlGUID, &guidVendor, &guidProduct, &guidVersion, nil)
			let guidVidPid = VidPid(vendor: guidVendor, product: guidProduct)
			isSteamVirtual = guidVersion == 0 && Input.steamVirtualIDs.contains(guidVidPid)
			isSteamVirtualUnmasked = guidVersion == 0 && Input.steamVirtualIDs.contains(vidPid)
			accelZero.setInactive(realAccel: false)
			realAccel.setInactive(realAccel: true)
		}

		/// Clears the trigger effects and the rumble, then closes the controller.
		func close() {
			guard let handle else { return }
			if SDL_WasInit(UInt32(SDL_INIT_GAMECONTROLLER)) != 0 {
				// Clear trigger effects, SDL doesn't do it automatically
				clearFeedback()
				SDL_GameControllerClose(handle)
			}
			self.handle = nil
		}

		var isConnected: Bool {
			guard let handle else { return false }
			return SDL_GameControllerGetAttached(handle) == SDL_TRUE
		}

		/// "<joystick name> (<guid>)", as `Controller::GetName` writes it.
		var name: String { "\(joystickName) (\(guid))" }

		/// `SDL_GameControllerGetType`.
		var controllerType: SDL_GameControllerType {
			guard let handle else { return SDL_CONTROLLER_TYPE_UNKNOWN }
			return SDL_GameControllerGetType(handle)
		}

		var isPS: Bool {
			let type = controllerType
			return type == SDL_CONTROLLER_TYPE_PS3 || type == SDL_CONTROLLER_TYPE_PS4 || type == SDL_CONTROLLER_TYPE_PS5
		}

		var isAnyDualSense: Bool { isDualSense || isDualSenseEdge }

		var powerLevel: SDL_JoystickPowerLevel {
			guard let handle, let joystick = SDL_GameControllerGetJoystick(handle) else { return SDL_JOYSTICK_POWER_UNKNOWN }
			return SDL_JoystickCurrentPowerLevel(joystick)
		}

		/// True if SDL reports a battery level. Wired and unknown do not rule out a cable.
		var isWireless: Bool {
			switch powerLevel {
			case SDL_JOYSTICK_POWER_EMPTY, SDL_JOYSTICK_POWER_LOW, SDL_JOYSTICK_POWER_MEDIUM, SDL_JOYSTICK_POWER_FULL: true
			default: false
			}
		}

		/// The current SDL mapping string of this controller, or nil.
		var sdlMapping: String? {
			guard let handle, let mapping = SDL_GameControllerMapping(handle) else { return nil }
			defer { SDL_free(mapping) }
			return String(cString: mapping)
		}

		// MARK: Events

		/// What an event did to this controller.
		enum EventResult {
			case none
			case stateChanged
			case micButton
			/// The mapping screen asked for a button and got this one ("b3", "h0.1", "a2").
			case mappingButton(String)
		}

		/// `Controller::UpdateState`.
		func handle(_ event: SDL_Event) -> EventResult {
			switch SDL_EventType(rawValue: event.type) {
			case SDL_JOYAXISMOTION:
				if updatingMappingButton && enableAnalogStickMapping && abs(Int32(event.jaxis.value)) > 16384 {
					updatingMappingButton = false
					return .mappingButton("a\(event.jaxis.axis)")
				}
				return .none
			case SDL_JOYBUTTONDOWN:
				if updatingMappingButton {
					updatingMappingButton = false
					return .mappingButton("b\(event.jbutton.button)")
				}
				return .none
			case SDL_JOYHATMOTION:
				if updatingMappingButton && event.jhat.value != 0 {
					updatingMappingButton = false
					return .mappingButton("h\(event.jhat.hat).\(event.jhat.value)")
				}
				return .none
			case SDL_CONTROLLERBUTTONDOWN, SDL_CONTROLLERBUTTONUP:
				return handleButton(event.cbutton)
			case SDL_CONTROLLERAXISMOTION:
				return handleAxis(event.caxis) ? .stateChanged : .none
			case SDL_CONTROLLERSENSORUPDATE:
				return handleSensor(event.csensor) ? .stateChanged : .none
			case SDL_CONTROLLERTOUCHPADDOWN, SDL_CONTROLLERTOUCHPADMOTION, SDL_CONTROLLERTOUCHPADUP:
				return handleTouchpad(event.ctouchpad) ? .stateChanged : .none
			default:
				return .none
			}
		}

		private func handleButton(_ event: SDL_ControllerButtonEvent) -> EventResult {
			let button = SDL_GameControllerButton(rawValue: Int32(event.button))
			let pressed = event.type == SDL_CONTROLLERBUTTONDOWN.rawValue
			if button == SDL_CONTROLLER_BUTTON_MISC1 {
				// The DualSense mic button: toggles the mute on release
				if pressed {
					micButtonPush = true
					return .none
				}
				if micButtonPush {
					micButtonPush = false
					return .micButton
				}
				return .none
			}
			guard let psButton = Input.psButton(for: button) else { return .none }
			if pressed {
				state.buttons |= psButton
			} else {
				state.buttons &= ~psButton
			}
			return .stateChanged
		}

		private func handleAxis(_ event: SDL_ControllerAxisEvent) -> Bool {
			switch SDL_GameControllerAxis(rawValue: Int32(event.axis)) {
			case SDL_CONTROLLER_AXIS_TRIGGERLEFT: state.l2_state = UInt8(truncatingIfNeeded: event.value >> 7)
			case SDL_CONTROLLER_AXIS_TRIGGERRIGHT: state.r2_state = UInt8(truncatingIfNeeded: event.value >> 7)
			case SDL_CONTROLLER_AXIS_LEFTX: state.left_x = event.value
			case SDL_CONTROLLER_AXIS_LEFTY: state.left_y = event.value
			case SDL_CONTROLLER_AXIS_RIGHTX: state.right_x = event.value
			case SDL_CONTROLLER_AXIS_RIGHTY: state.right_y = event.value
			default: return false
			}
			return true
		}

		private func handleSensor(_ event: SDL_ControllerSensorEvent) -> Bool {
			let gravity: Float = 9.80665 // SDL_STANDARD_GRAVITY
			let timestampUs = event.timestamp &* 1000
			switch event.sensor {
			case SDL_SENSOR_ACCEL.rawValue:
				let ax = event.data.0 / gravity, ay = event.data.1 / gravity, az = event.data.2 / gravity
				realAccel.setActive(x: ax, y: ay, z: az, realAccel: true)
				orientation.update(gx: state.gyro_x, gy: state.gyro_y, gz: state.gyro_z, ax: ax, ay: ay, az: az,
					accelZero: accelZero, accelZeroApplied: false, timestampUs: timestampUs)
			case SDL_SENSOR_GYRO.rawValue:
				orientation.update(gx: event.data.0, gy: event.data.1, gz: event.data.2,
					ax: state.accel_x, ay: state.accel_y, az: state.accel_z,
					accelZero: accelZero, accelZeroApplied: true, timestampUs: timestampUs)
			default:
				return false
			}
			lastMotionTimestamp = timestampUs
			orientation.apply(to: &state)
			return true
		}

		private func handleTouchpad(_ event: SDL_ControllerTouchpadEvent) -> Bool {
			let key = Int64(event.touchpad) << 32 | Int64(UInt32(bitPattern: event.finger))
			let x = UInt16(clamping: Int(event.x * Input.controllerTouchpadMaxX))
			let y = UInt16(clamping: Int(event.y * Input.controllerTouchpadMaxY))
			switch SDL_EventType(rawValue: event.type) {
			case SDL_CONTROLLERTOUCHPADDOWN:
				guard touchIDs.count < Int(CHIAKI_CONTROLLER_TOUCHES_MAX) else { return false }
				let id = chiaki_controller_state_start_touch(&state, x, y)
				guard id >= 0 else { return false }
				touchIDs[key] = UInt8(id)
			case SDL_CONTROLLERTOUCHPADMOTION:
				guard let id = touchIDs[key] else { return false }
				chiaki_controller_state_set_touch_pos(&state, id, x, y)
			case SDL_CONTROLLERTOUCHPADUP:
				guard let id = touchIDs.removeValue(forKey: key) else { return false }
				chiaki_controller_state_stop_touch(&state, id)
			default:
				return false
			}
			return true
		}

		/// `Controller::resetMotionControls`: the current position becomes the zero.
		func resetMotionControls() {
			guard handle != nil else { return }
			accelZero.setActive(x: realAccel.x, y: realAccel.y, z: realAccel.z, realAccel: false)
			orientation = OrientationTracker()
			orientation.update(gx: state.gyro_x, gy: state.gyro_y, gz: state.gyro_z,
				ax: realAccel.x, ay: realAccel.y, az: realAccel.z,
				accelZero: accelZero, accelZeroApplied: false, timestampUs: lastMotionTimestamp)
			orientation.apply(to: &state)
		}
	}

	/// The PlayStation button for an SDL game controller button (`HandleButtonEvent`).
	/// Nil for the paddles, MISC1 and unknown buttons.
	static func psButton(for button: SDL_GameControllerButton) -> UInt32? {
		switch button {
		case SDL_CONTROLLER_BUTTON_A: CHIAKI_CONTROLLER_BUTTON_CROSS.rawValue
		case SDL_CONTROLLER_BUTTON_B: CHIAKI_CONTROLLER_BUTTON_MOON.rawValue
		case SDL_CONTROLLER_BUTTON_X: CHIAKI_CONTROLLER_BUTTON_BOX.rawValue
		case SDL_CONTROLLER_BUTTON_Y: CHIAKI_CONTROLLER_BUTTON_PYRAMID.rawValue
		case SDL_CONTROLLER_BUTTON_DPAD_LEFT: CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT.rawValue
		case SDL_CONTROLLER_BUTTON_DPAD_RIGHT: CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT.rawValue
		case SDL_CONTROLLER_BUTTON_DPAD_UP: CHIAKI_CONTROLLER_BUTTON_DPAD_UP.rawValue
		case SDL_CONTROLLER_BUTTON_DPAD_DOWN: CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN.rawValue
		case SDL_CONTROLLER_BUTTON_LEFTSHOULDER: CHIAKI_CONTROLLER_BUTTON_L1.rawValue
		case SDL_CONTROLLER_BUTTON_RIGHTSHOULDER: CHIAKI_CONTROLLER_BUTTON_R1.rawValue
		case SDL_CONTROLLER_BUTTON_LEFTSTICK: CHIAKI_CONTROLLER_BUTTON_L3.rawValue
		case SDL_CONTROLLER_BUTTON_RIGHTSTICK: CHIAKI_CONTROLLER_BUTTON_R3.rawValue
		case SDL_CONTROLLER_BUTTON_START: CHIAKI_CONTROLLER_BUTTON_OPTIONS.rawValue
		case SDL_CONTROLLER_BUTTON_BACK: CHIAKI_CONTROLLER_BUTTON_SHARE.rawValue
		case SDL_CONTROLLER_BUTTON_GUIDE: CHIAKI_CONTROLLER_BUTTON_PS.rawValue
		case SDL_CONTROLLER_BUTTON_TOUCHPAD: CHIAKI_CONTROLLER_BUTTON_TOUCHPAD.rawValue
		default: nil
		}
	}

	// MARK: - Controller manager

	/// Finds, opens and closes the controllers, and sends their events on
	/// (`ControllerManager` of controllermanager.cpp).
	@Observable
	@MainActor
	final class ControllerManager {
		/// The open controllers, in the order they were connected.
		private(set) var controllers: [Controller] = []

		/// After a controller was added or removed.
		@ObservationIgnored var controllersChanged: ((_ added: [Controller], _ removed: [Controller]) -> Void)?
		/// After the state of a controller changed.
		@ObservationIgnored var stateChanged: ((Controller) -> Void)?
		/// The DualSense mic button was pressed and released.
		@ObservationIgnored var micButtonPressed: ((Controller) -> Void)?
		/// The mapping screen waits for a controller: the next button press chooses it.
		@ObservationIgnored var waitingForMappingController = false
		/// The controller that the mapping screen should use.
		@ObservationIgnored var mappingControllerChosen: ((Controller) -> Void)?
		/// A joystick button for the mapping screen ("b3", "h0.1", "a2").
		@ObservationIgnored var mappingButtonCaptured: ((Controller, String) -> Void)?

		@ObservationIgnored private let settings: SettingsStore
		@ObservationIgnored private var availableIDs: Set<SDL_JoystickID> = []
		/// The first scan always logs the controller count, also when it is 0.
		@ObservationIgnored private var didFirstScan = false

		init(settings: SettingsStore, sdl: SDLRuntime) {
			self.settings = settings
			sdl.controllerEventHandler = { [weak self] event in
				self?.handle(event)
			}
		}

		func controller(id: SDL_JoystickID) -> Controller? {
			controllers.first { $0.id == id }
		}

		/// `ControllerManager::UpdateAvailableControllers` plus opening and closing.
		func updateAvailableControllers() {
			guard SDL_WasInit(UInt32(SDL_INIT_GAMECONTROLLER)) != 0 else { return }
			var current: Set<SDL_JoystickID> = []
			for i in 0..<SDL_NumJoysticks() {
				guard SDL_IsGameController(i) == SDL_TRUE else { continue }
				// Skip the motion-only device that SDL lists next to some Sony pads
				let guid = Input.guidString(SDL_JoystickGetDeviceGUID(i))
				if Input.motionControllerGUIDs.contains(guid), let joystick = SDL_JoystickOpen(i) {
					let noButtons = SDL_JoystickNumButtons(joystick) == 0
					SDL_JoystickClose(joystick)
					if noButtons { continue }
				}
				current.insert(SDL_JoystickGetDeviceInstanceID(i))
			}
			guard current != availableIDs || !didFirstScan else { return }
			didFirstScan = true
			availableIDs = current

			var removed: [Controller] = []
			for controller in controllers where !current.contains(controller.id) || !controller.isConnected {
				Input.log.info("Controller \(controller.id) disconnected")
				removed.append(controller)
			}
			controllers.removeAll { c in removed.contains { $0 === c } }
			for controller in removed {
				controller.close()
			}

			var added: [Controller] = []
			for id in current.sorted() where controller(id: id) == nil {
				guard let controller = Controller(id: id) else {
					Input.log.error("Failed to open controller \(id): \(String(cString: SDL_GetError()))")
					continue
				}
				Input.log.info("Controller \(id) opened: \"\(controller.name)\"")
				added.append(controller)
			}
			controllers.append(contentsOf: added)
			Input.log.info("\(controllers.count) controller(s) connected")
			controllersChanged?(added, removed)
		}

		/// Closes every controller (when the app ends).
		func closeAll() {
			for controller in controllers {
				controller.close()
			}
			controllers.removeAll()
			availableIDs.removeAll()
		}

		/// The handler that SDLRuntime calls for each controller, joystick and sensor event.
		private func handle(_ event: SDL_Event) {
			let type = SDL_EventType(rawValue: event.type)
			switch type {
			case SDL_JOYDEVICEADDED, SDL_JOYDEVICEREMOVED:
				updateAvailableControllers()
				return
			case SDL_CONTROLLERDEVICEADDED, SDL_CONTROLLERDEVICEREMOVED, SDL_CONTROLLERDEVICEREMAPPED:
				return
			default:
				break
			}
			// The Qt app drops controller input while it is in the background, unless allowed
			if !settings.allowJoystickBackgroundEvents && !NSApplication.shared.isActive {
				return
			}
			let which: SDL_JoystickID
			var choosesMappingController = false
			switch type {
			case SDL_CONTROLLERBUTTONDOWN, SDL_CONTROLLERBUTTONUP: which = event.cbutton.which
			case SDL_CONTROLLERAXISMOTION: which = event.caxis.which
			case SDL_CONTROLLERSENSORUPDATE: which = event.csensor.which
			case SDL_CONTROLLERTOUCHPADDOWN, SDL_CONTROLLERTOUCHPADMOTION, SDL_CONTROLLERTOUCHPADUP: which = event.ctouchpad.which
			case SDL_JOYAXISMOTION: which = event.jaxis.which
			case SDL_JOYBUTTONDOWN:
				which = event.jbutton.which
				choosesMappingController = true
			case SDL_JOYBUTTONUP: which = event.jbutton.which
			case SDL_JOYHATMOTION:
				which = event.jhat.which
				choosesMappingController = true
			default: return
			}
			guard let controller = controller(id: which) else { return }
			if waitingForMappingController && choosesMappingController {
				waitingForMappingController = false
				mappingControllerChosen?(controller)
			}
			switch controller.handle(event) {
			case .none:
				break
			case .stateChanged:
				stateChanged?(controller)
			case .micButton:
				micButtonPressed?(controller)
			case .mappingButton(let button):
				mappingButtonCaptured?(controller, button)
			}
		}
	}
}
