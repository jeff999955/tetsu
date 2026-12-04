// Typed settings of SettingsStore (contract C3).
//
// One property for each setting of gui/include/qmlsettings.h (and a few more of
// gui/include/settings.h), with the Qt key and the default of gui/src/settings.cpp.
// The values keep the encoding that QSettings writes, so the Qt import is a plain copy:
// enum settings are their Qt strings, and some floats are strings with a fixed number of
// decimals.
//
// Task X removed the settings of the old renderer and decoder. Their keys stay in the
// domain, unused (VD9 of docs/native-video/README.md).
//
// Generated from a table of settings.cpp. To change a setting, keep this file consistent
// with that table: the key, the type and the default.

import Foundation

extension SettingsStore {
	/// Every key of this file, without the profile prefix (for tests and the import).
	public nonisolated static let typedSettingKeys: [String] = [
		"settings.add_steam_shortcut_ask",
		"settings.hide_cursor",
		"settings.audio_video_disabled",
		"settings.resolution_local_ps4",
		"settings.resolution_remote_ps4",
		"settings.resolution_local_ps5",
		"settings.resolution_remote_ps5",
		"settings.disconnect_action",
		"settings.suspend_action",
		"settings.log_verbose",
		"settings.log_sanitize",
		"settings.vsync",
		"settings.rumble_haptics_intensity",
		"settings.buttons_by_pos",
		"settings.start_mic_unmuted",
		"settings.enable_speech_processing",
		"settings.noise_suppress_level",
		"settings.echo_suppress_level",
		"settings.show_stream_stats",
		"settings.streamer_mode",
		"settings.haptic_override",
		"settings.fullscreen_doubleclick",
		"settings.fps_local_ps4",
		"settings.fps_remote_ps4",
		"settings.fps_local_ps5",
		"settings.fps_remote_ps5",
		"settings.bitrate_local_ps4",
		"settings.bitrate_remote_ps4",
		"settings.bitrate_local_ps5",
		"settings.bitrate_remote_ps5",
		"settings.codec_ps4",
		"settings.codec_local_ps5",
		"settings.codec_remote_ps5",
		"settings.audio_buffer_size",
		"settings.audio_volume",
		"settings.audio_in_device",
		"settings.audio_out_device",
		"settings.hw_decoder",
		"settings.window_type",
		"settings.custom_resolution_width",
		"settings.custom_resolution_length",
		"settings.zoom_factor",
		"settings.packet_loss_reported_max",
		"settings.auto_connect_mac",
		"settings.allow_joystick_background_events",
		"settings.wifi_dropped_notif_percent",
		"settings.psn_account_id",
		"settings.mouse_touch_enabled",
		"settings.keyboard_enabled",
		"settings.dpad_touch_enabled",
		"settings.idr_on_fec_failure",
		"settings.dpad_touch_increment",
		"settings.dpad_touch_shortcut1",
		"settings.dpad_touch_shortcut2",
		"settings.dpad_touch_shortcut3",
		"settings.dpad_touch_shortcut4",
		"settings.stream_menu_enabled",
		"settings.stream_menu_shortcut1",
		"settings.stream_menu_shortcut2",
		"settings.stream_menu_shortcut3",
		"settings.stream_menu_shortcut4",
		"settings.auto_discovery",
		"settings.automatic_connect",
	]

	// MARK: settings.* (per profile)

	public var addSteamShortcutAsk: Bool {
		get { readBool("settings.add_steam_shortcut_ask", default: true) }
		set { write(newValue, "settings.add_steam_shortcut_ask") }
	}

	public var hideCursor: Bool {
		get { readBool("settings.hide_cursor", default: true) }
		set { write(newValue, "settings.hide_cursor") }
	}

	public var audioVideoDisabled: Int {
		get { readInt("settings.audio_video_disabled", default: 0) }
		set { write(newValue, "settings.audio_video_disabled") }
	}

	public var resolutionLocalPS4: Resolution {
		get { readEnum("settings.resolution_local_ps4", default: Resolution.p720) }
		set { writeEnum(newValue, "settings.resolution_local_ps4") }
	}

	public var resolutionRemotePS4: Resolution {
		get { readEnum("settings.resolution_remote_ps4", default: Resolution.p720) }
		set { writeEnum(newValue, "settings.resolution_remote_ps4") }
	}

	public var resolutionLocalPS5: Resolution {
		get { readEnum("settings.resolution_local_ps5", default: Resolution.p1080) }
		set { writeEnum(newValue, "settings.resolution_local_ps5") }
	}

	public var resolutionRemotePS5: Resolution {
		get { readEnum("settings.resolution_remote_ps5", default: Resolution.p720) }
		set { writeEnum(newValue, "settings.resolution_remote_ps5") }
	}

	public var disconnectAction: DisconnectAction {
		get { readEnum("settings.disconnect_action", default: DisconnectAction.ask) }
		set { writeEnum(newValue, "settings.disconnect_action") }
	}

	public var suspendAction: SuspendAction {
		get { readEnum("settings.suspend_action", default: SuspendAction.nothing) }
		set { writeEnum(newValue, "settings.suspend_action") }
	}

	public var logVerbose: Bool {
		get { readBool("settings.log_verbose", default: false) }
		set { write(newValue, "settings.log_verbose") }
	}

	public var logSanitize: Bool {
		get { readBool("settings.log_sanitize", default: true) }
		set { write(newValue, "settings.log_sanitize") }
	}

	public var vSyncEnabled: Bool {
		get { readBool("settings.vsync", default: false) }
		set { write(newValue, "settings.vsync") }
	}

	public var rumbleHapticsIntensity: RumbleHapticsIntensity {
		get { readEnum("settings.rumble_haptics_intensity", default: RumbleHapticsIntensity.normal) }
		set { writeEnum(newValue, "settings.rumble_haptics_intensity") }
	}

	public var buttonsByPosition: Bool {
		get { readBool("settings.buttons_by_pos", default: false) }
		set { write(newValue, "settings.buttons_by_pos") }
	}

	public var startMicUnmuted: Bool {
		get { readBool("settings.start_mic_unmuted", default: false) }
		set { write(newValue, "settings.start_mic_unmuted") }
	}

	public var speechProcessing: Bool {
		get { readBool("settings.enable_speech_processing", default: false) }
		set { write(newValue, "settings.enable_speech_processing") }
	}

	public var noiseSuppressLevel: Int {
		get { readInt("settings.noise_suppress_level", default: 6) }
		set { write(newValue, "settings.noise_suppress_level") }
	}

	public var echoSuppressLevel: Int {
		get { readInt("settings.echo_suppress_level", default: 30) }
		set { write(newValue, "settings.echo_suppress_level") }
	}

	public var showStreamStats: Bool {
		get { readBool("settings.show_stream_stats", default: false) }
		set { write(newValue, "settings.show_stream_stats") }
	}

	public var streamerMode: Bool {
		get { readBool("settings.streamer_mode", default: false) }
		set { write(newValue, "settings.streamer_mode") }
	}

	public var hapticOverride: Double {
		get { readDouble("settings.haptic_override", default: 1.0) }
		set { write(newValue, "settings.haptic_override") }
	}

	public var fullscreenDoubleClick: Bool {
		get { readBool("settings.fullscreen_doubleclick", default: false) }
		set { write(newValue, "settings.fullscreen_doubleclick") }
	}

	public var fpsLocalPS4: FPS {
		get { readEnum("settings.fps_local_ps4", default: FPS.fps60) }
		set { writeEnum(newValue, "settings.fps_local_ps4") }
	}

	public var fpsRemotePS4: FPS {
		get { readEnum("settings.fps_remote_ps4", default: FPS.fps60) }
		set { writeEnum(newValue, "settings.fps_remote_ps4") }
	}

	public var fpsLocalPS5: FPS {
		get { readEnum("settings.fps_local_ps5", default: FPS.fps60) }
		set { writeEnum(newValue, "settings.fps_local_ps5") }
	}

	public var fpsRemotePS5: FPS {
		get { readEnum("settings.fps_remote_ps5", default: FPS.fps60) }
		set { writeEnum(newValue, "settings.fps_remote_ps5") }
	}

	public var bitrateLocalPS4: Int {
		get { readInt("settings.bitrate_local_ps4", default: 0) }
		set { write(newValue, "settings.bitrate_local_ps4") }
	}

	public var bitrateRemotePS4: Int {
		get { readInt("settings.bitrate_remote_ps4", default: 0) }
		set { write(newValue, "settings.bitrate_remote_ps4") }
	}

	public var bitrateLocalPS5: Int {
		get { readInt("settings.bitrate_local_ps5", default: 0) }
		set { write(newValue, "settings.bitrate_local_ps5") }
	}

	public var bitrateRemotePS5: Int {
		get { readInt("settings.bitrate_remote_ps5", default: 0) }
		set { write(newValue, "settings.bitrate_remote_ps5") }
	}

	public var codecPS4: Codec {
		get { readEnum("settings.codec_ps4", default: Codec.h264) }
		set { writeEnum(newValue, "settings.codec_ps4") }
	}

	/// The Metal renderer shows H265 HDR, so the OpenGL fallback of settings.cpp is gone.
	public var codecLocalPS5: Codec {
		get { readEnum("settings.codec_local_ps5", default: Codec.h265) }
		set { writeEnum(newValue, "settings.codec_local_ps5") }
	}

	/// The Metal renderer shows H265 HDR, so the OpenGL fallback of settings.cpp is gone.
	public var codecRemotePS5: Codec {
		get { readEnum("settings.codec_remote_ps5", default: Codec.h265) }
		set { writeEnum(newValue, "settings.codec_remote_ps5") }
	}

	public var audioBufferSize: Int {
		get { readInt("settings.audio_buffer_size", default: 0) }
		set { write(newValue, "settings.audio_buffer_size") }
	}

	public var audioVolume: Int {
		get { readInt("settings.audio_volume", default: 128) }
		set { write(newValue, "settings.audio_volume") }
	}

	public var audioInDevice: String {
		get { readString("settings.audio_in_device", default: "") }
		set { write(newValue, "settings.audio_in_device") }
	}

	public var audioOutDevice: String {
		get { readString("settings.audio_out_device", default: "") }
		set { write(newValue, "settings.audio_out_device") }
	}

	/// The old hardware decoder name. Only `Session.Config` (ConnectConfig.swift) still reads
	/// it; the VideoToolbox decoder does not use it.
	public var decoder: String {
		get { readString("settings.hw_decoder", default: "auto") }
		set { write(newValue, "settings.hw_decoder") }
	}

	public var windowType: WindowType {
		get { readEnum("settings.window_type", default: WindowType.fullscreen) }
		set { writeEnum(newValue, "settings.window_type") }
	}

	public var customResolutionWidth: Int {
		get { readInt("settings.custom_resolution_width", default: 1920) }
		set { write(newValue, "settings.custom_resolution_width") }
	}

	public var customResolutionHeight: Int {
		get { readInt("settings.custom_resolution_length", default: 1080) }
		set { write(newValue, "settings.custom_resolution_length") }
	}

	public var sZoomFactor: Double {
		get { readDouble("settings.zoom_factor", default: -1.0) }
		set { writeFixed(newValue, decimals: 2, "settings.zoom_factor") }
	}

	/// A fraction (0.05 = 5 %). Qt also reads the older key settings.packet_loss_max.
	public var packetLossReportedMax: Double {
		get { readDouble("settings.packet_loss_reported_max", default: readDouble("settings.packet_loss_max", default: 0.05)) }
		set { writeFixed(newValue, decimals: 2, "settings.packet_loss_reported_max") }
	}

	/// 6 bytes, or empty for none.
	public var autoConnectMac: Data {
		get { readData("settings.auto_connect_mac") ?? Data() }
		set { write(newValue, "settings.auto_connect_mac") }
	}

	public var allowJoystickBackgroundEvents: Bool {
		get { readBool("settings.allow_joystick_background_events", default: true) }
		set { write(newValue, "settings.allow_joystick_background_events") }
	}

	public var wifiDroppedNotif: Int {
		get { readInt("settings.wifi_dropped_notif_percent", default: 3) }
		set { write(newValue, "settings.wifi_dropped_notif_percent") }
	}

	public var psnAccountId: String {
		get { readString("settings.psn_account_id", default: "") }
		set { write(newValue, "settings.psn_account_id") }
	}

	public var mouseTouchEnabled: Bool {
		get { readBool("settings.mouse_touch_enabled", default: true) }
		set { write(newValue, "settings.mouse_touch_enabled") }
	}

	public var keyboardEnabled: Bool {
		get { readBool("settings.keyboard_enabled", default: true) }
		set { write(newValue, "settings.keyboard_enabled") }
	}

	public var dpadTouchEnabled: Bool {
		get { readBool("settings.dpad_touch_enabled", default: true) }
		set { write(newValue, "settings.dpad_touch_enabled") }
	}

	/// On by default (task F of docs/native-video; Qt: off). Without it a lost frame breaks the
	/// picture until the PS5 sends a keyframe by itself. A stored value stays as it is.
	public var iDROnFECFailureEnabled: Bool {
		get { readBool("settings.idr_on_fec_failure", default: true) }
		set { write(newValue, "settings.idr_on_fec_failure") }
	}

	public var dpadTouchIncrement: Int {
		get { readInt("settings.dpad_touch_increment", default: 30) }
		set { write(newValue, "settings.dpad_touch_increment") }
	}

	public var dpadTouchShortcut1: Int {
		get { readInt("settings.dpad_touch_shortcut1", default: 9) }
		set { write(newValue, "settings.dpad_touch_shortcut1") }
	}

	public var dpadTouchShortcut2: Int {
		get { readInt("settings.dpad_touch_shortcut2", default: 10) }
		set { write(newValue, "settings.dpad_touch_shortcut2") }
	}

	public var dpadTouchShortcut3: Int {
		get { readInt("settings.dpad_touch_shortcut3", default: 7) }
		set { write(newValue, "settings.dpad_touch_shortcut3") }
	}

	public var dpadTouchShortcut4: Int {
		get { readInt("settings.dpad_touch_shortcut4", default: 0) }
		set { write(newValue, "settings.dpad_touch_shortcut4") }
	}

	public var streamMenuEnabled: Bool {
		get { readBool("settings.stream_menu_enabled", default: true) }
		set { write(newValue, "settings.stream_menu_enabled") }
	}

	public var streamMenuShortcut1: Int {
		get { readInt("settings.stream_menu_shortcut1", default: 9) }
		set { write(newValue, "settings.stream_menu_shortcut1") }
	}

	public var streamMenuShortcut2: Int {
		get { readInt("settings.stream_menu_shortcut2", default: 10) }
		set { write(newValue, "settings.stream_menu_shortcut2") }
	}

	public var streamMenuShortcut3: Int {
		get { readInt("settings.stream_menu_shortcut3", default: 11) }
		set { write(newValue, "settings.stream_menu_shortcut3") }
	}

	public var streamMenuShortcut4: Int {
		get { readInt("settings.stream_menu_shortcut4", default: 12) }
		set { write(newValue, "settings.stream_menu_shortcut4") }
	}

	public var discoveryEnabled: Bool {
		get { readBool("settings.auto_discovery", default: true) }
		set { write(newValue, "settings.auto_discovery") }
	}

	public var automaticConnect: Bool {
		get { readBool("settings.automatic_connect", default: false) }
		set { write(newValue, "settings.automatic_connect") }
	}
}
