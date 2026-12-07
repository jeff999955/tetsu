// Tests of task TSK-203: the connect info, the audio ring buffer, the packet-loss average and the
// quick-retry decision. None of them opens a device or connects to a console.

#if os(macOS)
import AppKit
#endif
import Foundation
import SwiftUI
import CChiaki
@testable import ChiakiMacCore

enum SessionTests {
	static let all: [TestCase] = [
		TestCase("local address: private IPv4, IPv6 ULA, names", localAddress),
		TestCase("connect info: PS5 local profile from settings", ps5LocalProfile),
		TestCase("connect info: PS5 remote profile with bitrate", ps5RemoteProfile),
		TestCase("connect info: PS4 profile and H264 decoder", ps4ProfileAndDecoder),
		TestCase("connect info: audio buffer, volume", configValues),
		TestCase("audio ring: no loss and order across the wrap", ringOrder),
		TestCase("audio ring: overflow drops the oldest bytes", ringOverflow),
		TestCase("audio ring: data larger than the ring keeps its tail", ringOversize),
		TestCase("packet loss: average and Qt window of 11 samples", packetLossAverage),
		TestCase("quick retry: early error quit only, within 20 s", retryDecision),
		TestCase("quick retry: none when the PS5 is not ready (TSK-901)", retryNotReady),
		TestCase("stream screen: host hiding and PIN check", screenHelpers),
		TestCase("stream menu: fits 640, 900 and 1400 pt wide windows (TSK-211 step 2)", streamMenuFits),
		TestCase("stream view: the cursor shows while the menu is open (TSK-211 step 3)", cursorWithMenu),
		TestCase("stream menu: × closes the menu and does not disconnect (TSK-211 step 4)", closeButtonClosesMenu),
	]

	// MARK: Helpers

	@MainActor
	static func withScratchStore(_ body: (SettingsStore) throws -> Void) throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		try body(SettingsStore(suiteName: TestEnvironment.scratchSuite))
	}

	static func info(_ target: ChiakiTarget, host: String) -> StreamConnectInfo {
		StreamConnectInfo(target: target, host: host, nickname: "Test", registKey: Data(count: 16), morning: Data(count: 16))
	}

	static func preset(_ r: ChiakiVideoResolutionPreset, _ f: ChiakiVideoFPSPreset) -> ChiakiConnectVideoProfile {
		var p = ChiakiConnectVideoProfile()
		chiaki_connect_video_profile_preset(&p, r, f)
		return p
	}

	static func bytes(_ range: Range<Int>) -> [UInt8] {
		range.map { UInt8(truncatingIfNeeded: $0) }
	}

	static func drain(_ ring: inout Session.ByteRing, chunk: Int = .max) -> [UInt8] {
		var out: [UInt8] = []
		while !ring.isEmpty {
			out += ring.readChunk(max: chunk)
		}
		return out
	}

	// MARK: Connect info

	static func localAddress() throws {
		for host in ["10.0.0.5", "192.168.1.20", "172.16.0.1", "172.31.255.1", "fd00::1", "FC12::3"] {
			try expect(Session.isLocalAddress(host), "\(host) is local")
		}
		for host in ["172.15.0.1", "172.32.0.1", "8.8.8.8", "2001:db8::1", "ps5.local", "my-ps5"] {
			try expect(!Session.isLocalAddress(host), "\(host) is not local")
		}
	}

	@MainActor
	static func ps5LocalProfile() throws {
		try withScratchStore { s in
			s.resolutionLocalPS5 = .p1080
			s.fpsLocalPS5 = .fps60
			s.bitrateLocalPS5 = 0
			s.codecLocalPS5 = .h265HDR
			// The remote values must not be used for a local address
			s.resolutionRemotePS5 = .p360
			let config = Session.Config(settings: s, info: info(CHIAKI_TARGET_PS5_1, host: "192.168.1.2"))
			let p = config.videoProfile
			let expected = preset(CHIAKI_VIDEO_RESOLUTION_PRESET_1080p, CHIAKI_VIDEO_FPS_PRESET_60)
			try expectEqual(p.width, 1920)
			try expectEqual(p.height, 1080)
			try expectEqual(p.max_fps, 60)
			try expectEqual(p.bitrate, expected.bitrate, "bitrate 0 keeps the preset bitrate")
			try expectEqual(p.codec, CHIAKI_CODEC_H265_HDR)
			try expectEqual(config.decoderCodec, CHIAKI_CODEC_H265_HDR, "PS5 decodes the profile codec")
		}
	}

	@MainActor
	static func ps5RemoteProfile() throws {
		try withScratchStore { s in
			s.resolutionRemotePS5 = .p720
			s.fpsRemotePS5 = .fps30
			s.bitrateRemotePS5 = 12000
			s.codecRemotePS5 = .h264
			s.resolutionLocalPS5 = .p1080
			let config = Session.Config(settings: s, info: info(CHIAKI_TARGET_PS5_1, host: "203.0.113.7"))
			let p = config.videoProfile
			try expectEqual(p.width, 1280)
			try expectEqual(p.height, 720)
			try expectEqual(p.max_fps, 30)
			try expectEqual(p.bitrate, 12000)
			try expectEqual(p.codec, CHIAKI_CODEC_H264)
		}
	}

	@MainActor
	static func ps4ProfileAndDecoder() throws {
		try withScratchStore { s in
			s.resolutionLocalPS4 = .p540
			s.fpsLocalPS4 = .fps30
			s.bitrateLocalPS4 = 6000
			s.codecPS4 = .h265
			let config = Session.Config(settings: s, info: info(CHIAKI_TARGET_PS4_10, host: "10.1.2.3"))
			let p = config.videoProfile
			try expectEqual(p.width, 960)
			try expectEqual(p.height, 540)
			try expectEqual(p.max_fps, 30)
			try expectEqual(p.bitrate, 6000)
			try expectEqual(p.codec, CHIAKI_CODEC_H265)
			try expectEqual(config.decoderCodec, CHIAKI_CODEC_H264, "PS4 always decodes H264")
		}
	}

	@MainActor
	static func configValues() throws {
		try withScratchStore { s in
			let defaults = Session.Config(settings: s, info: info(CHIAKI_TARGET_PS5_1, host: "192.168.1.2"))
			try expectEqual(defaults.audioBufferSize, 9600, "a stored 0 means 9600")
			try expectEqual(defaults.audioVolume, 128)
			try expect(defaults.enableDualSense)
			s.audioBufferSize = 4800
			let changed = Session.Config(settings: s, info: info(CHIAKI_TARGET_PS5_1, host: "192.168.1.2"))
			try expectEqual(changed.audioBufferSize, 4800)
		}
	}

	// MARK: Audio ring buffer

	static func ringOrder() throws {
		var ring = Session.ByteRing(capacity: 16)
		try expect(!ring.write(bytes(0..<10)))
		try expectEqual(ring.readChunk(max: 6), bytes(0..<6))
		// Wraps around the end of the storage
		try expect(!ring.write(bytes(10..<22)))
		try expectEqual(ring.fill, 16)
		try expectEqual(drain(&ring, chunk: 5), bytes(6..<22), "no byte lost, order kept")
		try expect(ring.isEmpty)
	}

	static func ringOverflow() throws {
		var ring = Session.ByteRing(capacity: 8)
		try expect(!ring.write(bytes(0..<6)))
		try expect(ring.write(bytes(6..<11)), "overflow is reported")
		try expectEqual(ring.fill, 8)
		try expectEqual(drain(&ring), bytes(3..<11), "the 3 oldest bytes are dropped")
	}

	static func ringOversize() throws {
		var ring = Session.ByteRing(capacity: 8)
		_ = ring.write(bytes(0..<3))
		try expect(ring.write(bytes(100..<120)))
		try expectEqual(drain(&ring), bytes(112..<120), "only the newest capacity bytes stay")
		var empty = Session.ByteRing(capacity: 0)
		try expect(!empty.write(bytes(0..<4)))
		try expect(empty.isEmpty, "a ring without capacity drops all data")
	}

	// MARK: Packet loss

	static func packetLossAverage() throws {
		var avg = Session.PacketLossAverager()
		try expectEqual(avg.add(0.1), 0.1)
		try expect(abs(avg.add(0.3) - 0.2) < 1e-12)
		var steady = Session.PacketLossAverager()
		for _ in 0..<50 { _ = steady.add(0.05) }
		try expect(abs(steady.average - 0.05) < 1e-12, "steady state")
		try expectEqual(steady.history.count, 11, "Qt keeps up to 11 samples")
		// One spike is diluted over the window, then leaves it after 11 samples
		var spike = Session.PacketLossAverager()
		for _ in 0..<11 { _ = spike.add(0) }
		try expect(abs(spike.add(1.1) - 0.1) < 1e-12)
		for _ in 0..<10 { _ = spike.add(0) }
		try expect(spike.average > 0)
		try expectEqual(spike.add(0), 0)
		try expectEqual(Session.PacketLossAverager.interval, 0.2)
	}

	// MARK: Quick retry

	static func retryDecision() throws {
		let error = CHIAKI_QUIT_REASON_SESSION_REQUEST_CONNECTION_REFUSED
		try expect(Session.RetryPolicy.shouldRetry(connected: false, reason: error, elapsed: 1))
		try expect(!Session.RetryPolicy.shouldRetry(connected: true, reason: error, elapsed: 1), "not after connect")
		try expect(!Session.RetryPolicy.shouldRetry(connected: false, reason: error, elapsed: 20), "not after 20 s")
		try expect(!Session.RetryPolicy.shouldRetry(connected: false, reason: CHIAKI_QUIT_REASON_STOPPED, elapsed: 1), "not on a stop")
		try expect(!Session.RetryPolicy.shouldRetry(connected: false, reason: CHIAKI_QUIT_REASON_STREAM_CONNECTION_REMOTE_SHUTDOWN, elapsed: 1))
		try expectEqual(Session.RetryPolicy.retryDelay, 1)
		try expectEqual(Session.RetryPolicy.retrySeconds, 20)
	}

	@MainActor
	static func retryNotReady() throws {
		let notReady = CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY
		try expect(chiaki_quit_reason_is_error(notReady), "it is an error")
		try expect(!Session.RetryPolicy.shouldRetry(connected: false, reason: notReady, elapsed: 1), "no retry")
		try expect(Session.RetryPolicy.shouldRetry(connected: false, reason: CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN,
			elapsed: 1), "other errors still retry within 20 s")
		let text = StreamQuitReason(code: notReady).description
		try expectEqual(text, "The PS5 did not start Remote Play. If it shows the user screen, select your user on the PS5, then connect again.")
		try expect(Session.QuitAlert.message(for: StreamQuitReason(code: notReady)).contains(text), "the alert shows the text")
	}

	// MARK: Screen helpers

	static func screenHelpers() throws {
		try expectEqual(Session.displayedHost("192.168.1.2", streamerMode: true), "hidden")
		try expectEqual(Session.displayedHost("192.168.1.2", streamerMode: false), "192.168.1.2")
		try expect(Session.LoginPinView.isValid("0123"))
		try expect(!Session.LoginPinView.isValid("123"))
		try expect(!Session.LoginPinView.isValid("12a4"))
		try expect(!Session.LoginPinView.isValid("12345"))
		try expectEqual(Session.zoomFactorText(-1), "No Black Bars")
		try expectEqual(Session.zoomFactorText(0.5), "1.50 x")
		try expectEqual(Session.percentText(0.0123), "1.2%")
		try expect(Session.showsNetworkWarning(packetLoss: 0.04, wifiDroppedNotif: 3))
		try expect(!Session.showsNetworkWarning(packetLoss: 0.02, wifiDroppedNotif: 3))
	}

	// MARK: Stream menu (task TSK-211)

	/// A controller source that does nothing: the stream menu tests start no stream.
	@MainActor
	private final class IdleInput: ControllerStateSource {
		final class Feedback: ControllerFeedbackSink {
			func rumble(left: UInt8, right: UInt8) {}
			func triggerEffects(_ effects: TriggerEffects) {}
			nonisolated func haptics(_ samples: UnsafeBufferPointer<Int16>) {}
		}
		var onStateChanged: ((ChiakiControllerState) -> Void)?
		let feedback: ControllerFeedbackSink = Feedback()
		var streamMenuRequested: (() -> Void)?
		func setStreaming(_ streaming: Bool, isPS5: Bool) {}
	}

	/// TSK-211 step 2: the owner's 900 pt window cut the menu off, and the menu covered most of the
	/// window. In its widest state (zoom slider shown) the menu must fit
	/// the window width and stay a bar at the bottom.
	@MainActor
	static func streamMenuFits() throws {
		#if os(macOS)
		try withScratchStore { settings in
			let session = Session.StreamSession(settings: settings, input: IdleInput())
			session.displayMode = .zoom
			let menu = Session.StreamMenuView(session: session, settings: settings,
				disconnect: {}, sleep: {}, openSettings: {})
			// The content without the full-width background: it must fit the width
			// that the window leaves.
			let content = NSHostingController(rootView: menu.layouts)
			let bar = NSHostingController(rootView: menu)
			for width in [640.0, 900.0, 1400.0] {
				let room = width - 2 * Session.StreamMenuView.horizontalPadding
				let size = content.sizeThatFits(in: CGSize(width: room, height: 10_000))
				try expect(size.width <= room + 0.5, "menu content is \(size.width) pt wide, \(room) pt free in a \(width) pt window")
				let barSize = bar.sizeThatFits(in: CGSize(width: width, height: 10_000))
				try expect(barSize.height <= 220, "menu is \(barSize.height) pt high in a \(width) pt window")
			}
		}
		#else
		throw TestSkipped(reason: "NSHostingController (macOS only)")
		#endif
	}

	/// TSK-211 step 3 (DEC-217): the cursor shows while the stream menu is open, also with `hideCursor` on.
	@MainActor
	static func cursorWithMenu() throws {
		try expect(Session.hidesCursor(setting: true, menuOpen: false), "hidden in the stream")
		try expect(!Session.hidesCursor(setting: true, menuOpen: true), "shown with the menu")
		try expect(!Session.hidesCursor(setting: false, menuOpen: false), "setting off")
		try expect(!Session.hidesCursor(setting: false, menuOpen: true), "setting off, menu open")
	}

	/// TSK-211 step 4 (DEC-216): × closes the menu. Only the "Disconnect" button disconnects.
	@MainActor
	static func closeButtonClosesMenu() throws {
		try withScratchStore { settings in
			let session = Session.StreamSession(settings: settings, input: IdleInput())
			var disconnects = 0
			let menu = Session.StreamMenuView(session: session, settings: settings,
				disconnect: { disconnects += 1 }, sleep: {}, openSettings: {})
			session.menuOpen = true
			menu.closeMenu()
			try expect(!session.menuOpen, "menu closed")
			try expectEqual(disconnects, 0, "× does not disconnect")
		}
	}
}
