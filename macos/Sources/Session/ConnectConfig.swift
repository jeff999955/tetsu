// The settings of one stream, read once from SettingsStore at `start`
// (StreamSessionConnectInfo, gui/src/streamsession.cpp:63-131).
//
// SettingsStore is @MainActor. lib/ threads read this Sendable snapshot instead.

import Foundation
import CChiaki

extension Session {
	/// `GetAudioBufferSizeDefault` (gui/src/settings.cpp:646): a stored 0 means this value.
	static let defaultAudioBufferSize = 9600

	/// `isLocalAddress` (streamsession.cpp:38): private IPv4 ranges and IPv6 ULA (fc/fd).
	static func isLocalAddress(_ host: String) -> Bool {
		if host.contains(".") {
			if host.hasPrefix("10.") || host.hasPrefix("192.168.") {
				return true
			}
			for j in 16..<32 where host.hasPrefix("172.\(j).") {
				return true
			}
		} else if host.contains(":") {
			let prefix = host.prefix(2).lowercased()
			if prefix == "fc" || prefix == "fd" {
				return true
			}
		}
		return false
	}

	/// `Settings::GetVideoProfile{Local,Remote}{PS4,PS5}` (gui/src/settings.cpp:1030-1072).
	@MainActor
	static func videoProfile(settings: SettingsStore, isPS5: Bool, local: Bool) -> ChiakiConnectVideoProfile {
		let resolution: SettingsStore.Resolution
		let fps: SettingsStore.FPS
		let bitrate: Int
		let codec: SettingsStore.Codec
		switch (isPS5, local) {
		case (true, true):
			resolution = settings.resolutionLocalPS5
			fps = settings.fpsLocalPS5
			bitrate = settings.bitrateLocalPS5
			codec = settings.codecLocalPS5
		case (true, false):
			resolution = settings.resolutionRemotePS5
			fps = settings.fpsRemotePS5
			bitrate = settings.bitrateRemotePS5
			codec = settings.codecRemotePS5
		case (false, true):
			resolution = settings.resolutionLocalPS4
			fps = settings.fpsLocalPS4
			bitrate = settings.bitrateLocalPS4
			codec = settings.codecPS4
		case (false, false):
			resolution = settings.resolutionRemotePS4
			fps = settings.fpsRemotePS4
			bitrate = settings.bitrateRemotePS4
			codec = settings.codecPS4
		}
		var profile = ChiakiConnectVideoProfile()
		chiaki_connect_video_profile_preset(&profile, resolution.chiakiPreset, fps.chiakiPreset)
		if bitrate > 0 {
			profile.bitrate = UInt32(bitrate)
		}
		profile.codec = codec.chiakiCodec
		return profile
	}

	/// The hardware decoder name for `chiaki_ffmpeg_decoder_init` (qmlbackend.cpp:678-727).
	/// A stored name that is not in `available` means "auto", as in Qt. "auto" means
	/// videotoolbox if it is available. "vulkan" needs a Vulkan device context that the
	/// renderer API (contract C4) does not give, so it also means videotoolbox. "none" or an
	/// empty value means the software decoder (nil).
	static func hardwareDecoderName(_ setting: String,
		available: [String] = SettingsStore.availableDecoders) -> String? {
		var name = setting
		if !name.isEmpty && name != "auto" && name != "none" && !available.contains(name) {
			name = "auto"
		}
		switch name {
		case "", "none": return nil
		case "auto", "vulkan": return available.contains("videotoolbox") ? "videotoolbox" : nil
		default: return name
		}
	}

	/// Everything a run needs from SettingsStore.
	struct Config: Sendable {
		var videoProfile: ChiakiConnectVideoProfile
		/// The codec of the decoder: the profile's codec on PS5, always H264 on PS4.
		var decoderCodec: ChiakiCodec
		var hardwareDecoder: String?
		/// The requested video path: `settings.video_pipeline` or `CHIAKI_MAC_VIDEO_PIPELINE`
		/// (docs/native-video/README.md, C5). `VideoDecoder` checks it and may fall back.
		var videoPipeline: SettingsStore.VideoPipeline
		var enableIDROnFECFailure: Bool
		var enableDualSense: Bool
		var packetLossMax: Double
		var audioVideoDisabled: Int
		var logVerbose: Bool

		var audioOutDevice: String
		var audioInDevice: String
		/// Bytes. Never 0.
		var audioBufferSize: Int
		var audioVolume: Int

		var startMicUnmuted: Bool
		var speechProcessing: Bool
		var noiseSuppressLevel: Int
		var echoSuppressLevel: Int

		@MainActor
		init(settings: SettingsStore, info: StreamConnectInfo) {
			let local = Session.isLocalAddress(info.host)
			videoProfile = Session.videoProfile(settings: settings, isPS5: info.isPS5, local: local)
			decoderCodec = info.isPS5 ? videoProfile.codec : CHIAKI_CODEC_H264
			hardwareDecoder = Session.hardwareDecoderName(settings.decoder)
			videoPipeline = Session.requestedVideoPipeline(settings: settings)
			enableIDROnFECFailure = settings.iDROnFECFailureEnabled
			enableDualSense = true
			packetLossMax = settings.packetLossReportedMax
			audioVideoDisabled = settings.audioVideoDisabled
			logVerbose = settings.logVerbose
			audioOutDevice = settings.audioOutDevice
			audioInDevice = settings.audioInDevice
			let size = settings.audioBufferSize
			audioBufferSize = size > 0 ? size : Session.defaultAudioBufferSize
			audioVolume = settings.audioVolume
			startMicUnmuted = settings.startMicUnmuted
			speechProcessing = settings.speechProcessing
			noiseSuppressLevel = settings.noiseSuppressLevel
			echoSuppressLevel = settings.echoSuppressLevel
		}
	}
}
