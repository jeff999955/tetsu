// The video path (contract C4 of docs/native-macos-ui/README.md; C4 and C5 of
// docs/native-video/README.md).
//
// Three pipelines (C5), chosen by `settings.video_pipeline` or `CHIAKI_MAC_VIDEO_PIPELINE`:
// - placebo:      FFmpeg decoder (lib/src/ffmpegdecoder.c) to the libplacebo renderer;
// - ffmpeg-metal: FFmpeg decoder, the adapter (`Session.videoFrame(from:framesLost:)`), then
//                 the Metal renderer;
// - native:       VideoToolbox decoder (lib/src/vtdecoder.c) to the Metal renderer.
// If the Metal renderer or the VideoToolbox decoder fails, the run falls back to placebo
// and logs one line.
//
// Frames never go through the main actor (contract C6). The frame callbacks present on the
// decoder's thread.

import Foundation
import Metal
import QuartzCore
import CChiaki
import CChiakiRender
import CChiakiMetalRender

// MARK: - Pipeline choice (C5)

extension Session {
	typealias VideoPipeline = SettingsStore.VideoPipeline

	/// Overrides `settings.video_pipeline` for A/B tests (C5).
	static let videoPipelineEnvironmentVariable = "CHIAKI_MAC_VIDEO_PIPELINE"

	/// The pipeline the user asks for: `CHIAKI_MAC_VIDEO_PIPELINE` if it holds a known value,
	/// else the setting. An unknown environment value is logged and ignored.
	static func requestedVideoPipeline(setting: VideoPipeline,
		environment: [String: String] = ProcessInfo.processInfo.environment) -> VideoPipeline {
		guard let raw = environment[videoPipelineEnvironmentVariable], !raw.isEmpty else { return setting }
		guard let value = VideoPipeline(rawValue: raw.lowercased()) else {
			AppLog.app.warning("\(videoPipelineEnvironmentVariable, privacy: .public)=\(raw, privacy: .public) is unknown; using \(setting.rawValue, privacy: .public)")
			return setting
		}
		return value
	}

	/// `requestedVideoPipeline(setting:environment:)` with the stored setting.
	@MainActor
	static func requestedVideoPipeline(settings: SettingsStore,
		environment: [String: String] = ProcessInfo.processInfo.environment) -> VideoPipeline {
		requestedVideoPipeline(setting: settings.videoPipeline, environment: environment)
	}

	/// The part of the new path that failed.
	enum VideoPipelineFailure: Equatable, Sendable {
		case metalRenderer
		case vtDecoder
		/// ffmpeg-metal needs FFmpeg's VideoToolbox frames; the decoder setting is "none".
		case softwareDecoder

		var description: String {
			switch self {
			case .metalRenderer: "the Metal renderer failed to start"
			case .vtDecoder: "the VideoToolbox decoder failed to start"
			case .softwareDecoder: "the software decoder does not feed the Metal renderer"
			}
		}
	}

	/// The result of `resolveVideoPipeline`.
	struct VideoPipelineChoice: Equatable, Sendable {
		let requested: VideoPipeline
		let pipeline: VideoPipeline
		let failure: VideoPipelineFailure?

		/// The log line of a fallback, nil without one.
		var fallbackMessage: String? {
			guard let failure else { return nil }
			return "Video pipeline \(requested.rawValue): \(failure.description); falling back to \(pipeline.rawValue)"
		}
	}

	/// Chooses the pipeline. The checks run only when the requested pipeline needs them, in
	/// this order: a hardware FFmpeg decoder (ffmpeg-metal, C4), the Metal renderer
	/// (ffmpeg-metal, native), then the VideoToolbox decoder (native). A failed check gives
	/// placebo.
	static func resolveVideoPipeline(_ requested: VideoPipeline, hardwareDecoder: Bool = true,
		metalRendererWorks: () -> Bool, vtDecoderWorks: () -> Bool) -> VideoPipelineChoice {
		switch requested {
		case .placebo:
			return VideoPipelineChoice(requested: requested, pipeline: .placebo, failure: nil)
		case .ffmpegMetal, .native:
			if requested == .ffmpegMetal && !hardwareDecoder {
				return VideoPipelineChoice(requested: requested, pipeline: .placebo, failure: .softwareDecoder)
			}
			guard metalRendererWorks() else {
				return VideoPipelineChoice(requested: requested, pipeline: .placebo, failure: .metalRenderer)
			}
			if requested == .native && !vtDecoderWorks() {
				return VideoPipelineChoice(requested: requested, pipeline: .placebo, failure: .vtDecoder)
			}
			return VideoPipelineChoice(requested: requested, pipeline: requested, failure: nil)
		}
	}

	/// Logs the choice: one warning line on a fallback, else one info line.
	static func log(_ choice: VideoPipelineChoice) {
		if let message = choice.fallbackMessage {
			AppLog.app.warning("\(message, privacy: .public)")
			FileHandle.standardError.write(Data("[ChiakiMac] [W] \(message)\n".utf8))
		} else {
			AppLog.app.info("Video pipeline: \(choice.pipeline.rawValue, privacy: .public)")
		}
	}

	/// True if `chiaki_mtl_renderer_create` works on a new `CAMetalLayer`. The probe renderer
	/// is destroyed at once.
	static func probeMetalRenderer(params: ChiakiMtlRenderParams = ChiakiMtlRenderParams(),
		log: ChiakiLogBridge = ChiakiLogBridge()) -> Bool {
		guard let device = MTLCreateSystemDefaultDevice() else { return false }
		let layer = CAMetalLayer()
		layer.device = device
		var p = params
		let pointer = Unmanaged.passUnretained(layer).toOpaque()
		guard let r = chiaki_mtl_renderer_create(pointer, &p, log.pointer) else { return false }
		chiaki_mtl_renderer_destroy(r)
		return true
	}
}

// MARK: - Adapter: FFmpeg frame to ChiakiVideoFrame (C4)

extension Session {
	/// H.273 value of an FFmpeg colour enum. Values that do not fit give 2 (unspecified).
	private static func cicp(_ raw: UInt32) -> UInt8 {
		raw <= 255 ? UInt8(raw) : 2
	}

	/// A `ChiakiVideoFrame` for a VideoToolbox `AVFrame` (`AV_PIX_FMT_VIDEOTOOLBOX`): retains
	/// the `CVPixelBuffer` of `data[3]` and copies the timing, the loss count and the colour.
	/// Returns nil for every other format (the software decoder does not feed the Metal path).
	/// The `AVFrame` stays with the caller.
	static func videoFrame(from frame: ChiakiFfmpegFrame, framesLost: Int32) -> ChiakiVideoFrame? {
		guard let av = frame.frame,
			av.pointee.format == AV_PIX_FMT_VIDEOTOOLBOX.rawValue,
			let raw = av.pointee.data.3 else { return nil }
		var out = ChiakiVideoFrame()
		out.pixel_buffer = Unmanaged<CVPixelBuffer>.fromOpaque(UnsafeRawPointer(raw)).retain()
		out.pts = frame.pts
		out.duration = frame.duration
		out.frames_lost = framesLost
		out.recovered = frame.recovered
		out.color = videoColor(of: av)
		return out
	}

	/// The colour description and the HDR10 metadata of an `AVFrame`.
	static func videoColor(of av: UnsafePointer<AVFrame>) -> ChiakiVideoColor {
		var c = ChiakiVideoColor()
		c.color_primaries = cicp(av.pointee.color_primaries.rawValue)
		c.transfer_characteristics = cicp(av.pointee.color_trc.rawValue)
		c.matrix_coefficients = cicp(av.pointee.colorspace.rawValue)
		c.full_range = av.pointee.color_range == AVCOL_RANGE_JPEG

		let mutableAV = UnsafeMutablePointer(mutating: av)
		var hdr = ChiakiVideoHdrMetadata()
		var hasHDR = false
		if let sd = av_frame_get_side_data(mutableAV, AV_FRAME_DATA_MASTERING_DISPLAY_METADATA),
			let data = sd.pointee.data {
			let md = UnsafeRawPointer(data).assumingMemoryBound(to: AVMasteringDisplayMetadata.self).pointee
			func chroma(_ q: AVRational) -> UInt16 { UInt16(clamping: Int((av_q2d(q) * 50000).rounded())) }
			func luminance(_ q: AVRational) -> UInt32 { UInt32(clamping: Int((av_q2d(q) * 10000).rounded())) }
			if md.has_primaries != 0 {
				// FFmpeg stores the primaries in the order red, green, blue
				let p = md.display_primaries
				hdr.display_primaries_x = (chroma(p.0.0), chroma(p.1.0), chroma(p.2.0))
				hdr.display_primaries_y = (chroma(p.0.1), chroma(p.1.1), chroma(p.2.1))
				hdr.white_point_x = chroma(md.white_point.0)
				hdr.white_point_y = chroma(md.white_point.1)
				hasHDR = true
			}
			if md.has_luminance != 0 {
				hdr.max_display_mastering_luminance = luminance(md.max_luminance)
				hdr.min_display_mastering_luminance = luminance(md.min_luminance)
				hasHDR = true
			}
		}
		if let sd = av_frame_get_side_data(mutableAV, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL),
			let data = sd.pointee.data {
			let cll = UnsafeRawPointer(data).assumingMemoryBound(to: AVContentLightMetadata.self).pointee
			hdr.max_cll = UInt16(clamping: cll.MaxCLL)
			hdr.max_fall = UInt16(clamping: cll.MaxFALL)
			hasHDR = true
		}
		c.has_hdr_metadata = hasHDR
		c.hdr_metadata = hdr
		return c
	}
}

// MARK: - Renderer slot and decoder

extension Session {
	/// The renderers of the stream view, shared by the view (main actor) and the frame
	/// callbacks (lib/ and VideoToolbox threads). Contract C6: final, `@unchecked Sendable`,
	/// pointers behind a lock.
	///
	/// The decoder records its pipeline (`setPipeline`). The view reads `wantsMetal` and sets
	/// the placebo renderer (`set`) or the Metal renderer (`setMetal`). A frame goes to the
	/// renderer that is set; with both set, the Metal renderer wins.
	final class RendererSlot: @unchecked Sendable {
		private let lock = NSLock()
		private var renderer: OpaquePointer?
		private var metalRenderer: OpaquePointer?
		private var pipeline: VideoPipeline = .placebo

		/// `VideoDecoder` records the pipeline it chose, before the view makes its renderer.
		func setPipeline(_ pipeline: VideoPipeline) {
			lock.withLock { self.pipeline = pipeline }
		}

		/// True if the view must make the Metal renderer (ffmpeg-metal, native).
		var wantsMetal: Bool { lock.withLock { pipeline != .placebo } }

		/// The pipeline the decoder chose.
		var currentPipeline: VideoPipeline { lock.withLock { pipeline } }

		/// The view sets the renderer after `chiaki_renderer_create`, and clears it (nil)
		/// before `chiaki_renderer_destroy`.
		func set(_ renderer: OpaquePointer?) {
			lock.withLock { self.renderer = renderer }
		}

		/// The view sets the Metal renderer after `chiaki_mtl_renderer_create`, and clears it
		/// (nil) before `chiaki_mtl_renderer_destroy`.
		func setMetal(_ renderer: OpaquePointer?) {
			lock.withLock { self.metalRenderer = renderer }
		}

		var isEmpty: Bool { lock.withLock { renderer == nil && metalRenderer == nil } }
		var hasMetalRenderer: Bool { lock.withLock { metalRenderer != nil } }

		/// Hands an FFmpeg frame to a renderer, which takes ownership. With the Metal renderer
		/// the adapter wraps a VideoToolbox frame (C4). Without a matching renderer the frame
		/// is freed here. Returns true if a renderer queued it.
		@discardableResult
		func present(_ frame: ChiakiFfmpegFrame, framesLost: Int32) -> Bool {
			lock.lock()
			defer { lock.unlock() }
			if let metalRenderer, var vf = Session.videoFrame(from: frame, framesLost: framesLost) {
				var f = frame.frame
				av_frame_free(&f)
				return chiaki_mtl_renderer_present_frame(metalRenderer, &vf)
			}
			guard let renderer else {
				var f = frame.frame
				av_frame_free(&f)
				return false
			}
			return chiaki_renderer_present_frame(renderer, frame, framesLost)
		}

		/// Hands a frame of the native path to the Metal renderer, which takes ownership.
		/// Without one the frame is released here. Returns true if the renderer queued it.
		@discardableResult
		func presentMetal(_ frame: UnsafeMutablePointer<ChiakiVideoFrame>) -> Bool {
			lock.lock()
			defer { lock.unlock() }
			guard let metalRenderer else {
				chiaki_video_frame_release(frame)
				return false
			}
			return chiaki_mtl_renderer_present_frame(metalRenderer, frame)
		}

		/// The stats of the Metal renderer, else of the placebo renderer, else zeros.
		func stats() -> ChiakiRenderStats {
			lock.withLock {
				var out = ChiakiRenderStats()
				if let metalRenderer {
					chiaki_mtl_renderer_get_stats(metalRenderer, &out)
				} else if let renderer {
					chiaki_renderer_get_stats(renderer, &out)
				}
				return out
			}
		}

		/// Runs `body` with the placebo renderer under the lock (main actor calls: resize,
		/// params, mode).
		func withRenderer(_ body: (OpaquePointer) -> Void) {
			lock.withLock {
				if let renderer { body(renderer) }
			}
		}

		/// Runs `body` with the Metal renderer under the lock (main actor calls).
		func withMetalRenderer(_ body: (OpaquePointer) -> Void) {
			lock.withLock {
				if let metalRenderer { body(metalRenderer) }
			}
		}
	}

	/// The decoders of one run.
	///
	/// The FFmpeg decoder always starts, so `decoder` is always valid. With the native
	/// pipeline the VideoToolbox decoder starts too; then `sampleCallback` and `sampleUser`
	/// name it, and the session must pass those to `chiaki_session_set_video_sample_cb`.
	final class VideoDecoder: @unchecked Sendable {
		let decoder: UnsafeMutablePointer<ChiakiFfmpegDecoder>
		/// The VideoToolbox decoder; set only with the native pipeline.
		let vtDecoder: UnsafeMutablePointer<ChiakiVtDecoder>?
		let slot: RendererSlot
		/// The pipeline after the fallback checks.
		let choice: VideoPipelineChoice

		/// - Parameters:
		///   - pipeline: the requested pipeline; nil uses `config.videoPipeline`.
		///   - metalRendererWorks: the Metal renderer check; nil uses `probeMetalRenderer`.
		///   - user: the run, for the frame callbacks.
		init(config: Config, log: ChiakiLogBridge, slot: RendererSlot, user: UnsafeMutableRawPointer,
			pipeline: VideoPipeline? = nil, metalRendererWorks: (() -> Bool)? = nil) throws {
			self.slot = slot
			let ffmpeg = UnsafeMutablePointer<ChiakiFfmpegDecoder>.allocate(capacity: 1)
			let err: ChiakiErrorCode
			if let hw = config.hardwareDecoder {
				err = hw.withCString { name in
					chiaki_ffmpeg_decoder_init(ffmpeg, log.pointer, config.decoderCodec, config.videoProfile.max_fps,
						name, nil, videoFrameAvailableCallback, user)
				}
			} else {
				err = chiaki_ffmpeg_decoder_init(ffmpeg, log.pointer, config.decoderCodec, config.videoProfile.max_fps,
					nil, nil, videoFrameAvailableCallback, user)
			}
			guard err == CHIAKI_ERR_SUCCESS else {
				ffmpeg.deallocate()
				throw StartError.decoderInit(err)
			}
			decoder = ffmpeg

			var vt: UnsafeMutablePointer<ChiakiVtDecoder>?
			let requested = pipeline ?? config.videoPipeline
			let choice = Session.resolveVideoPipeline(requested, hardwareDecoder: config.hardwareDecoder != nil,
				metalRendererWorks: metalRendererWorks ?? { Session.probeMetalRenderer(log: log) },
				vtDecoderWorks: {
					let d = UnsafeMutablePointer<ChiakiVtDecoder>.allocate(capacity: 1)
					let err = chiaki_vt_decoder_init(d, log.pointer, config.decoderCodec, config.videoProfile.max_fps,
						vtFrameCallback, user)
					guard err == CHIAKI_ERR_SUCCESS else {
						d.deallocate()
						return false
					}
					vt = d
					return true
				})
			vtDecoder = vt
			self.choice = choice
			slot.setPipeline(choice.pipeline)
			Session.log(choice)
		}

		/// The sample callback of the chosen decoder, for `chiaki_session_set_video_sample_cb`.
		var sampleCallback: ChiakiVideoSampleCallback {
			vtDecoder != nil ? chiaki_vt_decoder_video_sample_cb : chiaki_ffmpeg_decoder_video_sample_cb
		}

		/// The user pointer that goes with `sampleCallback`.
		var sampleUser: UnsafeMutableRawPointer {
			if let vtDecoder { return UnsafeMutableRawPointer(vtDecoder) }
			return UnsafeMutableRawPointer(decoder)
		}

		/// Call after the session is joined: no more samples arrive.
		func fini() {
			if let vtDecoder {
				chiaki_vt_decoder_fini(vtDecoder)
				vtDecoder.deallocate()
			}
			chiaki_ffmpeg_decoder_fini(decoder)
			decoder.deallocate()
		}

		/// Pulls the next frame and presents it (on the decoder's thread).
		func frameAvailable() {
			var framesLost: Int32 = 0
			let frame = chiaki_ffmpeg_decoder_pull_frame(decoder, &framesLost)
			guard frame.frame != nil else { return }
			slot.present(frame, framesLost: framesLost)
		}
	}
}

/// `FfmpegFrameCb`: runs on the decoder's thread. No main actor (contract C6).
private let videoFrameAvailableCallback: ChiakiFfmpegFrameAvailable = { _, user in
	guard let run = CallbackBox.object(user, as: Session.Run.self) else { return }
	run.video?.frameAvailable()
}

/// `ChiakiVtFrameCallback`: runs on a VideoToolbox thread and owns the frame. No main actor.
private let vtFrameCallback: ChiakiVtFrameCallback = { frame, user in
	guard let frame else { return }
	guard let run = CallbackBox.object(user, as: Session.Run.self), let video = run.video else {
		chiaki_video_frame_release(frame)
		return
	}
	video.slot.presentMetal(frame)
}

extension Session {
	/// `CantDisplayCb`: the console shows content that Remote Play can't display.
	static let cantDisplayCallback: ChiakiCantDisplayCb = { user, cantDisplay in
		guard let run = CallbackBox.object(user, as: Session.Run.self) else { return }
		Session.StreamSession.post(run) { owner in
			owner.setCantDisplay(cantDisplay)
		}
	}
}
