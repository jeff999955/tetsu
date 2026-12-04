// Tests of the video path switch (docs/native-video/README.md, C4 and C5): the pipeline
// choice, the fallback checks, the FFmpeg frame adapter and the renderer slot.
// No console, no stream. The decoder test opens FFmpeg's VideoToolbox device only.

import CoreVideo
import Foundation
import CChiaki
import CChiakiMetalRender
@testable import ChiakiMacCore

enum VideoPathTests {
	static let all: [TestCase] = [
		TestCase("video pipeline: environment overrides the setting", environmentOverride),
		TestCase("video pipeline: fallback order and checks", resolveOrder),
		TestCase("video pipeline: the fallback log line", fallbackMessage),
		TestCase("video pipeline: renderer probe and decoder init are consistent", stubsFallBack),
		TestCase("video pipeline: decoder init falls back, FFmpeg decoder stays", decoderFallback),
		TestCase("adapter: VideoToolbox AVFrame to ChiakiVideoFrame", adapterVideoToolbox),
		TestCase("adapter: other formats give nil", adapterOtherFormat),
		TestCase("renderer slot: frames without a renderer are released", slotWithoutRenderer),
		TestCase("video pipeline: ffmpeg-metal needs a hardware decoder", softwareDecoderRule),
		TestCase("wiring: config pipeline, slot flag and sample callback", wiring),
	]

	typealias Pipeline = SettingsStore.VideoPipeline

	static func environmentOverride() throws {
		let key = Session.videoPipelineEnvironmentVariable
		try expectEqual(key, "CHIAKI_MAC_VIDEO_PIPELINE")
		try expectEqual(Session.requestedVideoPipeline(setting: .placebo, environment: [:]), .placebo)
		try expectEqual(Session.requestedVideoPipeline(setting: .ffmpegMetal, environment: [:]), .ffmpegMetal)
		try expectEqual(Session.requestedVideoPipeline(setting: .placebo, environment: [key: "native"]), .native)
		try expectEqual(Session.requestedVideoPipeline(setting: .native, environment: [key: "ffmpeg-metal"]), .ffmpegMetal)
		try expectEqual(Session.requestedVideoPipeline(setting: .native, environment: [key: "PLACEBO"]), .placebo)
		try expectEqual(Session.requestedVideoPipeline(setting: .ffmpegMetal, environment: [key: "vulkan"]), .ffmpegMetal,
			"an unknown value keeps the setting")
		try expectEqual(Session.requestedVideoPipeline(setting: .native, environment: [key: ""]), .native)
	}

	static func resolveOrder() throws {
		var metalCalls = 0
		var vtCalls = 0
		func resolve(_ p: Pipeline, metal: Bool, vt: Bool) -> Session.VideoPipelineChoice {
			Session.resolveVideoPipeline(p,
				metalRendererWorks: { metalCalls += 1; return metal },
				vtDecoderWorks: { vtCalls += 1; return vt })
		}

		var c = resolve(.placebo, metal: false, vt: false)
		try expectEqual(c.pipeline, .placebo)
		try expectEqual(c.failure, nil)
		try expectEqual(metalCalls + vtCalls, 0, "placebo checks nothing")

		c = resolve(.ffmpegMetal, metal: true, vt: false)
		try expectEqual(c.pipeline, .ffmpegMetal)
		try expectEqual(c.failure, nil)
		try expectEqual(vtCalls, 0, "ffmpeg-metal does not start the VideoToolbox decoder")

		c = resolve(.ffmpegMetal, metal: false, vt: true)
		try expectEqual(c.pipeline, .placebo)
		try expectEqual(c.failure, .metalRenderer)

		metalCalls = 0; vtCalls = 0
		c = resolve(.native, metal: false, vt: true)
		try expectEqual(c.pipeline, .placebo)
		try expectEqual(c.failure, .metalRenderer)
		try expectEqual(vtCalls, 0, "no decoder check after the renderer failed")

		c = resolve(.native, metal: true, vt: false)
		try expectEqual(c.pipeline, .placebo)
		try expectEqual(c.failure, .vtDecoder)
		try expectEqual(c.requested, .native)

		c = resolve(.native, metal: true, vt: true)
		try expectEqual(c.pipeline, .native)
		try expectEqual(c.failure, nil)
	}

	static func fallbackMessage() throws {
		let ok = Session.VideoPipelineChoice(requested: .native, pipeline: .native, failure: nil)
		try expectEqual(ok.fallbackMessage, nil)
		let vt = Session.VideoPipelineChoice(requested: .native, pipeline: .placebo, failure: .vtDecoder)
		try expectEqual(vt.fallbackMessage,
			"Video pipeline native: the VideoToolbox decoder failed to start; falling back to placebo")
		let mtl = Session.VideoPipelineChoice(requested: .ffmpegMetal, pipeline: .placebo, failure: .metalRenderer)
		try expectEqual(mtl.fallbackMessage,
			"Video pipeline ffmpeg-metal: the Metal renderer failed to start; falling back to placebo")
	}

	/// True for the V0 stubs and for the real decoder and renderer: the probe result decides
	/// the ffmpeg-metal choice, and the decoder init either works or fails without a crash.
	static func stubsFallBack() throws {
		let works = Session.probeMetalRenderer()
		let c = Session.resolveVideoPipeline(.ffmpegMetal, metalRendererWorks: { works }, vtDecoderWorks: { false })
		if works {
			try expectEqual(c, Session.VideoPipelineChoice(requested: .ffmpegMetal, pipeline: .ffmpegMetal, failure: nil))
		} else {
			try expectEqual(c, Session.VideoPipelineChoice(requested: .ffmpegMetal, pipeline: .placebo,
				failure: .metalRenderer))
		}

		let log = ChiakiLogBridge()
		var d = ChiakiVtDecoder()
		let err = chiaki_vt_decoder_init(&d, log.pointer, CHIAKI_CODEC_H265, 60, nil, nil)
		if err == CHIAKI_ERR_SUCCESS {
			chiaki_vt_decoder_fini(&d)
		}
		// Success and an error code both pass: the init must only return.
	}

	@MainActor
	static func decoderFallback() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		let info = StreamConnectInfo(target: CHIAKI_TARGET_PS5_1, host: "192.168.1.2", nickname: "Test",
			registKey: Data(count: 16), morning: Data(count: 16))
		let config = Session.Config(settings: settings, info: info)
		let log = ChiakiLogBridge()
		let slot = Session.RendererSlot()
		let user = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
		defer { user.deallocate() }

		// native with a failed renderer: the renderer check fails first
		var video = try Session.VideoDecoder(config: config, log: log, slot: slot, user: user, pipeline: .native,
			metalRendererWorks: { false })
		try expectEqual(video.choice.pipeline, .placebo)
		try expectEqual(video.choice.failure, .metalRenderer)
		try expect(video.vtDecoder == nil)
		try expect(video.sampleUser == UnsafeMutableRawPointer(video.decoder), "samples go to the FFmpeg decoder")
		video.fini()

		// native with a working renderer: the real VideoToolbox decoder gives native, the stub
		// (or a failed init) gives placebo
		video = try Session.VideoDecoder(config: config, log: log, slot: slot, user: user, pipeline: .native,
			metalRendererWorks: { true })
		if video.choice.pipeline == .native {
			try expectEqual(video.choice.failure, nil)
			try expect(video.vtDecoder != nil)
			try expect(video.sampleUser == UnsafeMutableRawPointer(video.vtDecoder!), "samples go to the VT decoder")
		} else {
			try expectEqual(video.choice.pipeline, .placebo)
			try expectEqual(video.choice.failure, .vtDecoder)
			try expect(video.vtDecoder == nil)
			try expect(video.sampleUser == UnsafeMutableRawPointer(video.decoder), "samples go to the FFmpeg decoder")
		}
		video.fini()

		// placebo checks nothing
		video = try Session.VideoDecoder(config: config, log: log, slot: slot, user: user, pipeline: .placebo,
			metalRendererWorks: { throwAway() })
		try expectEqual(video.choice, Session.VideoPipelineChoice(requested: .placebo, pipeline: .placebo, failure: nil))
		video.fini()
	}

	/// A check that must not run.
	private static func throwAway() -> Bool {
		fatalError("placebo must not check the Metal renderer")
	}

	static func makePixelBuffer() throws -> CVPixelBuffer {
		var pb: CVPixelBuffer?
		let status = CVPixelBufferCreate(nil, 64, 32, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, nil, &pb)
		guard status == kCVReturnSuccess, let pb else {
			throw TestFailure(description: "CVPixelBufferCreate failed: \(status)")
		}
		return pb
	}

	static func adapterVideoToolbox() throws {
		let pb = try makePixelBuffer()
		let before = CFGetRetainCount(pb)
		guard let av = av_frame_alloc() else { throw TestFailure(description: "av_frame_alloc") }
		defer { var f: UnsafeMutablePointer<AVFrame>? = av; av_frame_free(&f) }
		av.pointee.format = AV_PIX_FMT_VIDEOTOOLBOX.rawValue
		av.pointee.data.3 = Unmanaged.passUnretained(pb).toOpaque().assumingMemoryBound(to: UInt8.self)
		av.pointee.color_primaries = AVCOL_PRI_BT2020
		av.pointee.color_trc = AVCOL_TRC_SMPTE2084
		av.pointee.colorspace = AVCOL_SPC_BT2020_NCL
		av.pointee.color_range = AVCOL_RANGE_MPEG
		guard let md = av_mastering_display_metadata_create_side_data(av) else {
			throw TestFailure(description: "mastering display side data")
		}
		// BT.2020 primaries and D65, 1000 / 0.005 cd/m²
		md.pointee.display_primaries = ((av_make_q(708, 1000), av_make_q(292, 1000)),
			(av_make_q(170, 1000), av_make_q(797, 1000)),
			(av_make_q(131, 1000), av_make_q(46, 1000)))
		md.pointee.white_point = (av_make_q(3127, 10000), av_make_q(3290, 10000))
		md.pointee.max_luminance = av_make_q(1000, 1)
		md.pointee.min_luminance = av_make_q(5, 1000)
		md.pointee.has_primaries = 1
		md.pointee.has_luminance = 1
		guard let cll = av_content_light_metadata_create_side_data(av) else {
			throw TestFailure(description: "content light side data")
		}
		cll.pointee.MaxCLL = 1000
		cll.pointee.MaxFALL = 400

		let ff = ChiakiFfmpegFrame(frame: av, pts: 1.5, duration: 1.0 / 60.0, recovered: true)
		guard var vf = Session.videoFrame(from: ff, framesLost: 3) else {
			throw TestFailure(description: "the adapter returned nil for a VideoToolbox frame")
		}
		try expectEqual(CFGetRetainCount(pb), before + 1, "the adapter retains the pixel buffer")
		try expect(vf.pixel_buffer?.takeUnretainedValue() === pb)
		try expectEqual(vf.pts, 1.5)
		try expectEqual(vf.duration, 1.0 / 60.0)
		try expectEqual(vf.frames_lost, 3)
		try expectEqual(vf.recovered, true)
		try expectEqual(vf.color.color_primaries, 9)
		try expectEqual(vf.color.transfer_characteristics, 16)
		try expectEqual(vf.color.matrix_coefficients, 9)
		try expectEqual(vf.color.full_range, false)
		try expectEqual(vf.color.has_hdr_metadata, true)
		let h = vf.color.hdr_metadata
		try expectEqual([h.display_primaries_x.0, h.display_primaries_x.1, h.display_primaries_x.2], [35400, 8500, 6550])
		try expectEqual([h.display_primaries_y.0, h.display_primaries_y.1, h.display_primaries_y.2], [14600, 39850, 2300])
		try expectEqual(h.white_point_x, 15635)
		try expectEqual(h.white_point_y, 16450)
		try expectEqual(h.max_display_mastering_luminance, 10_000_000)
		try expectEqual(h.min_display_mastering_luminance, 50)
		try expectEqual(h.max_cll, 1000)
		try expectEqual(h.max_fall, 400)

		chiaki_video_frame_release(&vf)
		try expectEqual(CFGetRetainCount(pb), before, "release gives the reference back")
		try expect(vf.pixel_buffer == nil && vf.pts == 0, "release zeroes the frame")

		// SDR, full range, no side data
		av_frame_remove_side_data(av, AV_FRAME_DATA_MASTERING_DISPLAY_METADATA)
		av_frame_remove_side_data(av, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL)
		av.pointee.color_primaries = AVCOL_PRI_BT709
		av.pointee.color_trc = AVCOL_TRC_BT709
		av.pointee.colorspace = AVCOL_SPC_BT709
		av.pointee.color_range = AVCOL_RANGE_JPEG
		guard var sdr = Session.videoFrame(from: ff, framesLost: 0) else {
			throw TestFailure(description: "nil for the SDR frame")
		}
		try expectEqual(sdr.color.color_primaries, 1)
		try expectEqual(sdr.color.transfer_characteristics, 1)
		try expectEqual(sdr.color.matrix_coefficients, 1)
		try expectEqual(sdr.color.full_range, true)
		try expectEqual(sdr.color.has_hdr_metadata, false)
		chiaki_video_frame_release(&sdr)
		try expectEqual(CFGetRetainCount(pb), before)
		av.pointee.data.3 = nil
	}

	static func adapterOtherFormat() throws {
		guard let av = av_frame_alloc() else { throw TestFailure(description: "av_frame_alloc") }
		defer { var f: UnsafeMutablePointer<AVFrame>? = av; av_frame_free(&f) }
		av.pointee.format = AV_PIX_FMT_NV12.rawValue
		let ff = ChiakiFfmpegFrame(frame: av, pts: 0, duration: 0, recovered: false)
		try expect(Session.videoFrame(from: ff, framesLost: 0) == nil, "NV12 software frame")
		let empty = ChiakiFfmpegFrame(frame: nil, pts: 0, duration: 0, recovered: false)
		try expect(Session.videoFrame(from: empty, framesLost: 0) == nil, "no AVFrame")
	}

	static func slotWithoutRenderer() throws {
		let slot = Session.RendererSlot()
		try expect(slot.isEmpty)
		try expect(!slot.hasMetalRenderer)
		let pb = try makePixelBuffer()
		let before = CFGetRetainCount(pb)
		var vf = ChiakiVideoFrame()
		vf.pixel_buffer = Unmanaged.passRetained(pb)
		vf.pts = 2
		try expectEqual(CFGetRetainCount(pb), before + 1)
		try expect(!slot.presentMetal(&vf), "no renderer: not queued")
		try expectEqual(CFGetRetainCount(pb), before, "the slot released the frame")
		try expect(vf.pixel_buffer == nil)

		guard let av = av_frame_alloc() else { throw TestFailure(description: "av_frame_alloc") }
		try expect(!slot.present(ChiakiFfmpegFrame(frame: av, pts: 0, duration: 0, recovered: false), framesLost: 0),
			"no renderer: the AVFrame is freed")
		let stats = slot.stats()
		try expectEqual(stats.render_fps, 0)
	}

	static func softwareDecoderRule() throws {
		var metalCalls = 0
		var c = Session.resolveVideoPipeline(.ffmpegMetal, hardwareDecoder: false,
			metalRendererWorks: { metalCalls += 1; return true }, vtDecoderWorks: { true })
		try expectEqual(c.pipeline, .placebo)
		try expectEqual(c.failure, .softwareDecoder)
		try expectEqual(metalCalls, 0, "no renderer check after the decoder check failed")
		// native does not use FFmpeg's frames, so the decoder setting does not matter
		c = Session.resolveVideoPipeline(.native, hardwareDecoder: false,
			metalRendererWorks: { true }, vtDecoderWorks: { true })
		try expectEqual(c.pipeline, .native)
	}

	@MainActor
	static func wiring() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		let info = StreamConnectInfo(target: CHIAKI_TARGET_PS5_1, host: "192.168.1.2", nickname: "Test",
			registKey: Data(count: 16), morning: Data(count: 16))
		try expectEqual(Session.Config(settings: settings, info: info).videoPipeline,
			Session.requestedVideoPipeline(setting: .placebo))
		settings.videoPipeline = .ffmpegMetal
		var config = Session.Config(settings: settings, info: info)
		try expectEqual(config.videoPipeline, Session.requestedVideoPipeline(setting: .ffmpegMetal))

		let slot = Session.RendererSlot()
		try expect(!slot.wantsMetal, "a new slot means placebo")
		slot.setPipeline(.native)
		try expect(slot.wantsMetal)
		try expectEqual(slot.currentPipeline, .native)

		let log = ChiakiLogBridge()
		let user = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
		defer { user.deallocate() }
		// ffmpeg-metal with a working renderer: the slot asks the view for Metal
		config.videoPipeline = .ffmpegMetal
		var video = try Session.VideoDecoder(config: config, log: log, slot: slot, user: user,
			metalRendererWorks: { true })
		try expectEqual(video.choice.pipeline, .ffmpegMetal)
		try expect(slot.wantsMetal)
		try expect(video.sampleUser == UnsafeMutableRawPointer(video.decoder))
		video.fini()
		// a failed renderer check: the slot goes back to placebo
		video = try Session.VideoDecoder(config: config, log: log, slot: slot, user: user,
			metalRendererWorks: { false })
		try expectEqual(video.choice.pipeline, .placebo)
		try expect(!slot.wantsMetal)
		video.fini()
	}
}
