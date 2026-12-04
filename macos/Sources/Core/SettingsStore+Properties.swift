// Typed settings of SettingsStore (contract C3).
//
// One property for each setting of gui/include/qmlsettings.h (and a few more of
// gui/include/settings.h), with the Qt key and the default of gui/src/settings.cpp.
// The values keep the encoding that QSettings writes, so the Qt import is a plain copy:
// enum settings are their Qt strings, placebo booleans are "yes"/"no", and most placebo
// floats are strings with a fixed number of decimals.
//
// Generated from a table of settings.cpp. To change a setting, keep this file consistent
// with that table: the key, the type and the default.

import Foundation
import CChiakiRender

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
		"settings.display_target_contrast",
		"settings.display_target_peak",
		"settings.display_target_prim",
		"settings.display_target_trc",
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
		"settings.use_zero_copy",
		"settings.vulkan_deferred_swap",
		"settings.window_type",
		"settings.custom_resolution_width",
		"settings.custom_resolution_length",
		"settings.placebo_preset",
		"settings.render_backend",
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
		"settings.placebo_frame_mixer",
		"settings.direct_frame_mapping",
		"settings.auto_discovery",
		"settings.automatic_connect",
		"settings.vulkan_startup_pending",
		"placebo_settings.upscaler",
		"placebo_settings.plane_upscaler",
		"placebo_settings.downscaler",
		"placebo_settings.plane_downscaler",
		"placebo_settings.deinterlace",
		"placebo_settings.deinterlace_preset",
		"placebo_settings.deinterlace_algo",
		"placebo_settings.deinterlace_skip_spatial",
		"placebo_settings.antiringing_strength",
		"placebo_settings.deband",
		"placebo_settings.deband_preset",
		"placebo_settings.deband_iterations",
		"placebo_settings.deband_threshold",
		"placebo_settings.deband_radius",
		"placebo_settings.deband_grain",
		"placebo_settings.sigmoid",
		"placebo_settings.sigmoid_preset",
		"placebo_settings.sigmoid_center",
		"placebo_settings.sigmoid_slope",
		"placebo_settings.color_adjustment",
		"placebo_settings.color_adjustment_preset",
		"placebo_settings.brightness",
		"placebo_settings.contrast",
		"placebo_settings.saturation",
		"placebo_settings.hue",
		"placebo_settings.gamma",
		"placebo_settings.temperature",
		"placebo_settings.peak_detect",
		"placebo_settings.peak_detect_preset",
		"placebo_settings.peak_smoothing_period",
		"placebo_settings.scene_threshold_low",
		"placebo_settings.scene_threshold_high",
		"placebo_settings.peak_percentile",
		"placebo_settings.black_cutoff",
		"placebo_settings.allow_delayed_peak",
		"placebo_settings.color_map",
		"placebo_settings.color_map_preset",
		"placebo_settings.gamut_mapping",
		"placebo_settings.perceptual_deadzone",
		"placebo_settings.perceptual_strength",
		"placebo_settings.colorimetric_gamma",
		"placebo_settings.softclip_knee",
		"placebo_settings.softclip_desat",
		"placebo_settings.lut3d_size_I",
		"placebo_settings.lut3d_size_C",
		"placebo_settings.lut3d_size_h",
		"placebo_settings.lut3d_tricubic",
		"placebo_settings.gamut_expansion",
		"placebo_settings.tone_mapping",
		"placebo_settings.knee_adaptation",
		"placebo_settings.knee_minimum",
		"placebo_settings.knee_maximum",
		"placebo_settings.knee_default",
		"placebo_settings.knee_offset",
		"placebo_settings.slope_tuning",
		"placebo_settings.slope_offset",
		"placebo_settings.spline_contrast",
		"placebo_settings.reinhard_contrast",
		"placebo_settings.linear_knee",
		"placebo_settings.exposure",
		"placebo_settings.inverse_tone_mapping",
		"placebo_settings.tone_map_metadata",
		"placebo_settings.tone_lut_size",
		"placebo_settings.contrast_recovery",
		"placebo_settings.contrast_smoothness",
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

	public var displayTargetContrast: Int {
		get { readInt("settings.display_target_contrast", default: 0) }
		set { write(newValue, "settings.display_target_contrast") }
	}

	public var displayTargetPeak: Int {
		get { readInt("settings.display_target_peak", default: 0) }
		set { write(newValue, "settings.display_target_peak") }
	}

	public var displayTargetPrim: Int {
		get { readInt("settings.display_target_prim", default: 0) }
		set { write(newValue, "settings.display_target_prim") }
	}

	public var displayTargetTrc: Int {
		get { readInt("settings.display_target_trc", default: 0) }
		set { write(newValue, "settings.display_target_trc") }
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

	/// H265 HDR falls back to H265 with the OpenGL backend, as settings.cpp does.
	public var codecLocalPS5: Codec {
		get {
			let codec = readEnum("settings.codec_local_ps5", default: Codec.h265)
			return rendererBackend == .opengl && codec == .h265HDR ? .h265 : codec
		}
		set { writeEnum(newValue, "settings.codec_local_ps5") }
	}

	/// H265 HDR falls back to H265 with the OpenGL backend, as settings.cpp does.
	public var codecRemotePS5: Codec {
		get {
			let codec = readEnum("settings.codec_remote_ps5", default: Codec.h265)
			return rendererBackend == .opengl && codec == .h265HDR ? .h265 : codec
		}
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

	public var decoder: String {
		get { readString("settings.hw_decoder", default: "auto") }
		set { write(newValue, "settings.hw_decoder") }
	}

	public var useZeroCopy: Bool {
		get { readBool("settings.use_zero_copy", default: true) }
		set { write(newValue, "settings.use_zero_copy") }
	}

	public var vulkanDeferredSwap: Bool {
		get { readBool("settings.vulkan_deferred_swap", default: false) }
		set { write(newValue, "settings.vulkan_deferred_swap") }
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

	public var videoPreset: VideoPreset {
		get { readEnum("settings.placebo_preset", default: VideoPreset.highQuality) }
		set { writeEnum(newValue, "settings.placebo_preset") }
	}

	public var rendererBackend: RenderBackend {
		get { readEnum("settings.render_backend", default: RenderBackend.vulkan) }
		set { writeEnum(newValue, "settings.render_backend") }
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

	public var placeboFrameMixer: PlaceboFrameMixer {
		get { readEnum("settings.placebo_frame_mixer", default: PlaceboFrameMixer.none, lowercased: true) }
		set { writeEnum(newValue, "settings.placebo_frame_mixer") }
	}

	public var directFrameMapping: Bool {
		get { readBool("settings.direct_frame_mapping", default: true) }
		set { write(newValue, "settings.direct_frame_mapping") }
	}

	public var discoveryEnabled: Bool {
		get { readBool("settings.auto_discovery", default: true) }
		set { write(newValue, "settings.auto_discovery") }
	}

	public var automaticConnect: Bool {
		get { readBool("settings.automatic_connect", default: false) }
		set { write(newValue, "settings.automatic_connect") }
	}

	public var vulkanStartupPending: Bool {
		get { readBool("settings.vulkan_startup_pending", default: false) }
		set { write(newValue, "settings.vulkan_startup_pending") }
	}

	// MARK: placebo_settings.* (global, from com.chiaki.pl_render_params)

	public var placeboUpscaler: PlaceboUpscaler {
		get { readEnum("placebo_settings.upscaler", default: PlaceboUpscaler.ewaLanczosSharp) }
		set { writeEnum(newValue, "placebo_settings.upscaler") }
	}

	public var placeboPlaneUpscaler: PlaceboUpscaler {
		get { readEnum("placebo_settings.plane_upscaler", default: PlaceboUpscaler.none) }
		set { writeEnum(newValue, "placebo_settings.plane_upscaler") }
	}

	public var placeboDownscaler: PlaceboDownscaler {
		get { readEnum("placebo_settings.downscaler", default: PlaceboDownscaler.hermite) }
		set { writeEnum(newValue, "placebo_settings.downscaler") }
	}

	public var placeboPlaneDownscaler: PlaceboDownscaler {
		get { readEnum("placebo_settings.plane_downscaler", default: PlaceboDownscaler.none) }
		set { writeEnum(newValue, "placebo_settings.plane_downscaler") }
	}

	public var placeboDeinterlaceEnabled: Bool {
		get { readYesNo("placebo_settings.deinterlace", default: false) }
		set { writeYesNo(newValue, "placebo_settings.deinterlace") }
	}

	public var placeboDeinterlacePreset: PlaceboDeinterlacePreset {
		get { readEnum("placebo_settings.deinterlace_preset", default: PlaceboDeinterlacePreset.default) }
		set { writeEnum(newValue, "placebo_settings.deinterlace_preset") }
	}

	public var placeboDeinterlaceAlgorithm: PlaceboDeinterlaceAlgorithm {
		get { readEnum("placebo_settings.deinterlace_algo", default: PlaceboDeinterlaceAlgorithm.yadif) }
		set { writeEnum(newValue, "placebo_settings.deinterlace_algo") }
	}

	public var placeboDeinterlaceSkipSpatial: Bool {
		get { readYesNo("placebo_settings.deinterlace_skip_spatial", default: false) }
		set { writeYesNo(newValue, "placebo_settings.deinterlace_skip_spatial") }
	}

	public var placeboAntiringingStrength: Double {
		get { readDouble("placebo_settings.antiringing_strength", default: 0.0) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.antiringing_strength") }
	}

	public var placeboDebandEnabled: Bool {
		get { readYesNo("placebo_settings.deband", default: true) }
		set { writeYesNo(newValue, "placebo_settings.deband") }
	}

	public var placeboDebandPreset: PlaceboDebandPreset {
		get { readEnum("placebo_settings.deband_preset", default: PlaceboDebandPreset.none) }
		set { writeEnum(newValue, "placebo_settings.deband_preset") }
	}

	public var placeboDebandIterations: Int {
		get { readInt("placebo_settings.deband_iterations", default: 1) }
		set { write(newValue, "placebo_settings.deband_iterations") }
	}

	public var placeboDebandThreshold: Double {
		get { readDouble("placebo_settings.deband_threshold", default: 3.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.deband_threshold") }
	}

	public var placeboDebandRadius: Double {
		get { readDouble("placebo_settings.deband_radius", default: 16.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.deband_radius") }
	}

	public var placeboDebandGrain: Double {
		get { readDouble("placebo_settings.deband_grain", default: 4.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.deband_grain") }
	}

	public var placeboSigmoidEnabled: Bool {
		get { readYesNo("placebo_settings.sigmoid", default: true) }
		set { writeYesNo(newValue, "placebo_settings.sigmoid") }
	}

	public var placeboSigmoidPreset: PlaceboSigmoidPreset {
		get { readEnum("placebo_settings.sigmoid_preset", default: PlaceboSigmoidPreset.none) }
		set { writeEnum(newValue, "placebo_settings.sigmoid_preset") }
	}

	public var placeboSigmoidCenter: Double {
		get { readDouble("placebo_settings.sigmoid_center", default: 0.75) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.sigmoid_center") }
	}

	public var placeboSigmoidSlope: Double {
		get { readDouble("placebo_settings.sigmoid_slope", default: 6.5) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.sigmoid_slope") }
	}

	public var placeboColorAdjustmentEnabled: Bool {
		get { readYesNo("placebo_settings.color_adjustment", default: true) }
		set { writeYesNo(newValue, "placebo_settings.color_adjustment") }
	}

	public var placeboColorAdjustmentPreset: PlaceboColorAdjustmentPreset {
		get { readEnum("placebo_settings.color_adjustment_preset", default: PlaceboColorAdjustmentPreset.none) }
		set { writeEnum(newValue, "placebo_settings.color_adjustment_preset") }
	}

	public var placeboColorAdjustmentBrightness: Double {
		get { readDouble("placebo_settings.brightness", default: 0.0) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.brightness") }
	}

	public var placeboColorAdjustmentContrast: Double {
		get { readDouble("placebo_settings.contrast", default: 1.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.contrast") }
	}

	public var placeboColorAdjustmentSaturation: Double {
		get { readDouble("placebo_settings.saturation", default: 1.0) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.saturation") }
	}

	public var placeboColorAdjustmentHue: Double {
		get { readDouble("placebo_settings.hue", default: 0.0) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.hue") }
	}

	public var placeboColorAdjustmentGamma: Double {
		get { readDouble("placebo_settings.gamma", default: 1.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.gamma") }
	}

	public var placeboColorAdjustmentTemperature: Double {
		get { readDouble("placebo_settings.temperature", default: 0.0) }
		set { writeFixed(newValue, decimals: 3, "placebo_settings.temperature") }
	}

	public var placeboPeakDetectionEnabled: Bool {
		get { readYesNo("placebo_settings.peak_detect", default: true) }
		set { writeYesNo(newValue, "placebo_settings.peak_detect") }
	}

	public var placeboPeakDetectionPreset: PlaceboPeakDetectionPreset {
		get { readEnum("placebo_settings.peak_detect_preset", default: PlaceboPeakDetectionPreset.none) }
		set { writeEnum(newValue, "placebo_settings.peak_detect_preset") }
	}

	public var placeboPeakDetectionPeakSmoothingPeriod: Double {
		get { readDouble("placebo_settings.peak_smoothing_period", default: 20.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.peak_smoothing_period") }
	}

	public var placeboPeakDetectionSceneThresholdLow: Double {
		get { readDouble("placebo_settings.scene_threshold_low", default: 1.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.scene_threshold_low") }
	}

	public var placeboPeakDetectionSceneThresholdHigh: Double {
		get { readDouble("placebo_settings.scene_threshold_high", default: 3.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.scene_threshold_high") }
	}

	public var placeboPeakDetectionPeakPercentile: Double {
		get { readDouble("placebo_settings.peak_percentile", default: 100.0) }
		set { writeFixed(newValue, decimals: 3, "placebo_settings.peak_percentile") }
	}

	public var placeboPeakDetectionBlackCutoff: Double {
		get { readDouble("placebo_settings.black_cutoff", default: 1.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.black_cutoff") }
	}

	public var placeboPeakDetectionAllowDelayedPeak: Bool {
		get { readYesNo("placebo_settings.allow_delayed_peak", default: false) }
		set { writeYesNo(newValue, "placebo_settings.allow_delayed_peak") }
	}

	public var placeboColorMappingEnabled: Bool {
		get { readYesNo("placebo_settings.color_map", default: true) }
		set { writeYesNo(newValue, "placebo_settings.color_map") }
	}

	public var placeboColorMappingPreset: PlaceboColorMappingPreset {
		get { readEnum("placebo_settings.color_map_preset", default: PlaceboColorMappingPreset.none) }
		set { writeEnum(newValue, "placebo_settings.color_map_preset") }
	}

	public var placeboGamutMappingFunction: PlaceboGamutMappingFunction {
		get { readEnum("placebo_settings.gamut_mapping", default: PlaceboGamutMappingFunction.perceptual) }
		set { writeEnum(newValue, "placebo_settings.gamut_mapping") }
	}

	public var placeboGamutMappingPerceptualDeadzone: Double {
		get { readDouble("placebo_settings.perceptual_deadzone", default: 0.30) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.perceptual_deadzone") }
	}

	public var placeboGamutMappingPerceptualStrength: Double {
		get { readDouble("placebo_settings.perceptual_strength", default: 0.80) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.perceptual_strength") }
	}

	public var placeboGamutMappingColorimetricGamma: Double {
		get { readDouble("placebo_settings.colorimetric_gamma", default: 1.80) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.colorimetric_gamma") }
	}

	public var placeboGamutMappingSoftClipKnee: Double {
		get { readDouble("placebo_settings.softclip_knee", default: 0.70) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.softclip_knee") }
	}

	public var placeboGamutMappingSoftClipDesat: Double {
		get { readDouble("placebo_settings.softclip_desat", default: 0.35) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.softclip_desat") }
	}

	public var placeboGamutMappingLut3dSizeI: Int {
		get { readInt("placebo_settings.lut3d_size_I", default: 48) }
		set { write(newValue, "placebo_settings.lut3d_size_I") }
	}

	public var placeboGamutMappingLut3dSizeC: Int {
		get { readInt("placebo_settings.lut3d_size_C", default: 32) }
		set { write(newValue, "placebo_settings.lut3d_size_C") }
	}

	public var placeboGamutMappingLut3dSizeH: Int {
		get { readInt("placebo_settings.lut3d_size_h", default: 256) }
		set { write(newValue, "placebo_settings.lut3d_size_h") }
	}

	public var placeboGamutMappingLut3dTricubicEnabled: Bool {
		get { readYesNo("placebo_settings.lut3d_tricubic", default: false) }
		set { writeYesNo(newValue, "placebo_settings.lut3d_tricubic") }
	}

	public var placeboGamutMappingGamutExpansionEnabled: Bool {
		get { readYesNo("placebo_settings.gamut_expansion", default: false) }
		set { writeYesNo(newValue, "placebo_settings.gamut_expansion") }
	}

	public var placeboToneMappingFunction: PlaceboToneMappingFunction {
		get { readEnum("placebo_settings.tone_mapping", default: PlaceboToneMappingFunction.spline) }
		set { writeEnum(newValue, "placebo_settings.tone_mapping") }
	}

	public var placeboToneMappingKneeAdaptation: Double {
		get { readDouble("placebo_settings.knee_adaptation", default: 0.4) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.knee_adaptation") }
	}

	public var placeboToneMappingKneeMinimum: Double {
		get { readDouble("placebo_settings.knee_minimum", default: 0.1) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.knee_minimum") }
	}

	public var placeboToneMappingKneeMaximum: Double {
		get { readDouble("placebo_settings.knee_maximum", default: 0.8) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.knee_maximum") }
	}

	public var placeboToneMappingKneeDefault: Double {
		get { readDouble("placebo_settings.knee_default", default: 0.4) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.knee_default") }
	}

	public var placeboToneMappingKneeOffset: Double {
		get { readDouble("placebo_settings.knee_offset", default: 1.0) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.knee_offset") }
	}

	public var placeboToneMappingSlopeTuning: Double {
		get { readDouble("placebo_settings.slope_tuning", default: 1.5) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.slope_tuning") }
	}

	public var placeboToneMappingSlopeOffset: Double {
		get { readDouble("placebo_settings.slope_offset", default: 0.2) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.slope_offset") }
	}

	public var placeboToneMappingSplineContrast: Double {
		get { readDouble("placebo_settings.spline_contrast", default: 0.5) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.spline_contrast") }
	}

	public var placeboToneMappingReinhardContrast: Double {
		get { readDouble("placebo_settings.reinhard_contrast", default: 0.5) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.reinhard_contrast") }
	}

	public var placeboToneMappingLinearKnee: Double {
		get { readDouble("placebo_settings.linear_knee", default: 0.3) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.linear_knee") }
	}

	public var placeboToneMappingExposure: Double {
		get { readDouble("placebo_settings.exposure", default: 1.0) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.exposure") }
	}

	public var placeboToneMappingInverseToneMappingEnabled: Bool {
		get { readYesNo("placebo_settings.inverse_tone_mapping", default: false) }
		set { writeYesNo(newValue, "placebo_settings.inverse_tone_mapping") }
	}

	public var placeboToneMappingMetadata: PlaceboToneMappingMetadata {
		get { readEnum("placebo_settings.tone_map_metadata", default: PlaceboToneMappingMetadata.any) }
		set { writeEnum(newValue, "placebo_settings.tone_map_metadata") }
	}

	public var placeboToneMappingToneLutSize: Int {
		get { readInt("placebo_settings.tone_lut_size", default: 256) }
		set { write(newValue, "placebo_settings.tone_lut_size") }
	}

	public var placeboToneMappingContrastRecovery: Double {
		get { readDouble("placebo_settings.contrast_recovery", default: 0.0) }
		set { writeFixed(newValue, decimals: 2, "placebo_settings.contrast_recovery") }
	}

	public var placeboToneMappingContrastSmoothness: Double {
		get { readDouble("placebo_settings.contrast_smoothness", default: 3.5) }
		set { writeFixed(newValue, decimals: 1, "placebo_settings.contrast_smoothness") }
	}

	// MARK: Renderer parameters

	/// The renderer parameters of contract C4, from the settings above.
	public func renderParams() -> ChiakiRenderParams {
		var p = ChiakiRenderParams()
		p.display_target_contrast = Int32(clamping: displayTargetContrast)
		p.display_target_peak = Int32(clamping: displayTargetPeak)
		p.display_target_prim = Int32(clamping: displayTargetPrim)
		p.display_target_trc = Int32(clamping: displayTargetTrc)
		p.placebo_frame_mixer = placeboFrameMixer.index
		p.placebo_upscaler = placeboUpscaler.index
		p.placebo_plane_upscaler = placeboPlaneUpscaler.index
		p.placebo_downscaler = placeboDownscaler.index
		p.placebo_plane_downscaler = placeboPlaneDownscaler.index
		p.placebo_deinterlace_enabled = placeboDeinterlaceEnabled
		p.placebo_deinterlace_preset = placeboDeinterlacePreset.index
		p.placebo_deinterlace_algorithm = placeboDeinterlaceAlgorithm.index
		p.placebo_deinterlace_skip_spatial = placeboDeinterlaceSkipSpatial
		p.placebo_antiringing_strength = Float(placeboAntiringingStrength)
		p.placebo_deband_enabled = placeboDebandEnabled
		p.placebo_deband_preset = placeboDebandPreset.index
		p.placebo_deband_iterations = Int32(clamping: placeboDebandIterations)
		p.placebo_deband_threshold = Float(placeboDebandThreshold)
		p.placebo_deband_radius = Float(placeboDebandRadius)
		p.placebo_deband_grain = Float(placeboDebandGrain)
		p.placebo_sigmoid_enabled = placeboSigmoidEnabled
		p.placebo_sigmoid_preset = placeboSigmoidPreset.index
		p.placebo_sigmoid_center = Float(placeboSigmoidCenter)
		p.placebo_sigmoid_slope = Float(placeboSigmoidSlope)
		p.placebo_color_adjustment_enabled = placeboColorAdjustmentEnabled
		p.placebo_color_adjustment_preset = placeboColorAdjustmentPreset.index
		p.placebo_color_adjustment_brightness = Float(placeboColorAdjustmentBrightness)
		p.placebo_color_adjustment_contrast = Float(placeboColorAdjustmentContrast)
		p.placebo_color_adjustment_saturation = Float(placeboColorAdjustmentSaturation)
		p.placebo_color_adjustment_hue = Float(placeboColorAdjustmentHue)
		p.placebo_color_adjustment_gamma = Float(placeboColorAdjustmentGamma)
		p.placebo_color_adjustment_temperature = Float(placeboColorAdjustmentTemperature)
		p.placebo_peak_detection_enabled = placeboPeakDetectionEnabled
		p.placebo_peak_detection_preset = placeboPeakDetectionPreset.index
		p.placebo_peak_detection_peak_smoothing_period = Float(placeboPeakDetectionPeakSmoothingPeriod)
		p.placebo_peak_detection_scene_threshold_low = Float(placeboPeakDetectionSceneThresholdLow)
		p.placebo_peak_detection_scene_threshold_high = Float(placeboPeakDetectionSceneThresholdHigh)
		p.placebo_peak_detection_peak_percentile = Float(placeboPeakDetectionPeakPercentile)
		p.placebo_peak_detection_black_cutoff = Float(placeboPeakDetectionBlackCutoff)
		p.placebo_peak_detection_allow_delayed_peak = placeboPeakDetectionAllowDelayedPeak
		p.placebo_color_mapping_enabled = placeboColorMappingEnabled
		p.placebo_color_mapping_preset = placeboColorMappingPreset.index
		p.placebo_gamut_mapping_function = placeboGamutMappingFunction.index
		p.placebo_gamut_mapping_perceptual_deadzone = Float(placeboGamutMappingPerceptualDeadzone)
		p.placebo_gamut_mapping_perceptual_strength = Float(placeboGamutMappingPerceptualStrength)
		p.placebo_gamut_mapping_colorimetric_gamma = Float(placeboGamutMappingColorimetricGamma)
		p.placebo_gamut_mapping_soft_clip_knee = Float(placeboGamutMappingSoftClipKnee)
		p.placebo_gamut_mapping_soft_clip_desat = Float(placeboGamutMappingSoftClipDesat)
		p.placebo_gamut_mapping_lut3d_size_i = Int32(clamping: placeboGamutMappingLut3dSizeI)
		p.placebo_gamut_mapping_lut3d_size_c = Int32(clamping: placeboGamutMappingLut3dSizeC)
		p.placebo_gamut_mapping_lut3d_size_h = Int32(clamping: placeboGamutMappingLut3dSizeH)
		p.placebo_gamut_mapping_lut3d_tricubic_enabled = placeboGamutMappingLut3dTricubicEnabled
		p.placebo_gamut_mapping_gamut_expansion_enabled = placeboGamutMappingGamutExpansionEnabled
		p.placebo_tone_mapping_function = placeboToneMappingFunction.index
		p.placebo_tone_mapping_knee_adaptation = Float(placeboToneMappingKneeAdaptation)
		p.placebo_tone_mapping_knee_minimum = Float(placeboToneMappingKneeMinimum)
		p.placebo_tone_mapping_knee_maximum = Float(placeboToneMappingKneeMaximum)
		p.placebo_tone_mapping_knee_default = Float(placeboToneMappingKneeDefault)
		p.placebo_tone_mapping_knee_offset = Float(placeboToneMappingKneeOffset)
		p.placebo_tone_mapping_slope_tuning = Float(placeboToneMappingSlopeTuning)
		p.placebo_tone_mapping_slope_offset = Float(placeboToneMappingSlopeOffset)
		p.placebo_tone_mapping_spline_contrast = Float(placeboToneMappingSplineContrast)
		p.placebo_tone_mapping_reinhard_contrast = Float(placeboToneMappingReinhardContrast)
		p.placebo_tone_mapping_linear_knee = Float(placeboToneMappingLinearKnee)
		p.placebo_tone_mapping_exposure = Float(placeboToneMappingExposure)
		p.placebo_tone_mapping_inverse_tone_mapping_enabled = placeboToneMappingInverseToneMappingEnabled
		p.placebo_tone_mapping_metadata = placeboToneMappingMetadata.index
		p.placebo_tone_mapping_tone_lut_size = Int32(clamping: placeboToneMappingToneLutSize)
		p.placebo_tone_mapping_contrast_recovery = Float(placeboToneMappingContrastRecovery)
		p.placebo_tone_mapping_contrast_smoothness = Float(placeboToneMappingContrastSmoothness)
		p.video_preset = videoPreset.index
		p.vsync_enabled = vSyncEnabled
		p.direct_frame_mapping = directFrameMapping
		p.vulkan_deferred_swap = vulkanDeferredSwap
		p.zoom_factor = Float(sZoomFactor)
		return p
	}
}
