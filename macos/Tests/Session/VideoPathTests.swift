// Tests of the video path (docs/native-video/README.md, CON-402 and CON-403): the VideoToolbox decoder
// of a run, the renderer slot and the wiring. No console, no stream.

import CoreVideo
import Foundation
import CChiaki
import CChiakiMetalRender
@testable import ChiakiMacCore

enum VideoPathTests {
	static let all: [TestCase] = [
		TestCase("video decoder: VideoToolbox init, sample callback and fini", videoDecoder),
		TestCase("renderer slot: frames without a renderer are released", slotWithoutRenderer),
		TestCase("wiring: log line is native; old pipeline key unused", wiring),
	]

	@MainActor
	static func makeConfig(_ settings: SettingsStore) -> Session.Config {
		let info = StreamConnectInfo(target: CHIAKI_TARGET_PS5_1, host: "192.168.1.2", nickname: "Test",
			registKey: Data(count: 16), morning: Data(count: 16))
		return Session.Config(settings: settings, info: info)
	}

	@MainActor
	static func videoDecoder() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let config = makeConfig(SettingsStore(suiteName: TestEnvironment.scratchSuite))
		let log = ChiakiLogBridge()
		let slot = Session.RendererSlot()
		let user = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
		defer { user.deallocate() }

		let video = try Session.VideoDecoder(config: config, log: log, slot: slot, user: user)
		try expect(video.slot === slot)
		try expect(video.sampleUser == UnsafeMutableRawPointer(video.decoder), "samples go to the VT decoder")
		video.fini()
	}

	static func makePixelBuffer() throws -> CVPixelBuffer {
		var pb: CVPixelBuffer?
		let status = CVPixelBufferCreate(nil, 64, 32, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, nil, &pb)
		guard status == kCVReturnSuccess, let pb else {
			throw TestFailure(description: "CVPixelBufferCreate failed: \(status)")
		}
		return pb
	}

	static func slotWithoutRenderer() throws {
		let slot = Session.RendererSlot()
		try expect(slot.isEmpty)
		let pb = try makePixelBuffer()
		let before = CFGetRetainCount(pb)
		var vf = ChiakiVideoFrame()
		vf.pixel_buffer = Unmanaged.passRetained(pb)
		vf.pts = 2
		try expectEqual(CFGetRetainCount(pb), before + 1)
		try expect(!slot.present(&vf), "no renderer: not queued")
		try expectEqual(CFGetRetainCount(pb), before, "the slot released the frame")
		try expect(vf.pixel_buffer == nil)
		let stats = slot.stats()
		try expectEqual(stats.render_fps, 0)
	}

	@MainActor
	static func wiring() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		// An old stored value of the removed switch changes nothing (DEC-409)
		settings.setRawValue("old-value", "settings.video_pipeline")
		_ = makeConfig(settings)
		try expectEqual(settings.rawValue("settings.video_pipeline") as? String, "old-value")
		try expectEqual(Session.videoPipelineLogLine, "Video pipeline: native")
	}
}
