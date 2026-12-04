// The video path (contract C4 of docs/native-macos-ui/README.md; C2 and C3 of
// docs/native-video/README.md).
//
// One pipeline: the VideoToolbox decoder (lib/src/vtdecoder.c) hands each frame to the Metal
// renderer (macos/RenderMetal/). Task X removed the switch (C5) and the old path.
//
// Frames never go through the main actor (contract C6). The frame callback presents on the
// decoder's thread.

import Foundation
import CChiaki
import CChiakiMetalRender

// MARK: - Pipeline name

extension Session {
	/// The pipeline of a run. Only `native` is left; `Session.Config` still records it.
	@MainActor
	static func requestedVideoPipeline(settings: SettingsStore) -> SettingsStore.VideoPipeline {
		.native
	}

	/// The log line of each stream (task F): the pipeline that runs.
	static let videoPipelineLogLine = "Video pipeline: \(SettingsStore.VideoPipeline.native.rawValue)"
}

// MARK: - Renderer slot and decoder

extension Session {
	/// The Metal renderer of the stream view, shared by the view (main actor) and the frame
	/// callback (VideoToolbox threads). Contract C6: final, `@unchecked Sendable`, the pointer
	/// behind a lock.
	final class RendererSlot: @unchecked Sendable {
		private let lock = NSLock()
		private var renderer: OpaquePointer?

		/// The view sets the renderer after `chiaki_mtl_renderer_create`, and clears it (nil)
		/// before `chiaki_mtl_renderer_destroy`.
		func set(_ renderer: OpaquePointer?) {
			lock.withLock { self.renderer = renderer }
		}

		var isEmpty: Bool { lock.withLock { renderer == nil } }

		/// Hands a frame to the renderer, which takes ownership. Without a renderer the frame
		/// is released here. Returns true if the renderer queued it.
		@discardableResult
		func present(_ frame: UnsafeMutablePointer<ChiakiVideoFrame>) -> Bool {
			lock.lock()
			defer { lock.unlock() }
			guard let renderer else {
				chiaki_video_frame_release(frame)
				return false
			}
			return chiaki_mtl_renderer_present_frame(renderer, frame)
		}

		/// The stats of the renderer, else zeros.
		func stats() -> ChiakiRenderStats {
			lock.withLock {
				var out = ChiakiRenderStats()
				if let renderer {
					chiaki_mtl_renderer_get_stats(renderer, &out)
				}
				return out
			}
		}
	}

	/// The VideoToolbox decoder of one run. The session passes `sampleCallback` and
	/// `sampleUser` to `chiaki_session_set_video_sample_cb`.
	final class VideoDecoder: @unchecked Sendable {
		let decoder: UnsafeMutablePointer<ChiakiVtDecoder>
		let slot: RendererSlot

		/// - Parameter user: the run, for the frame callback.
		init(config: Config, log: ChiakiLogBridge, slot: RendererSlot, user: UnsafeMutableRawPointer) throws {
			self.slot = slot
			let d = UnsafeMutablePointer<ChiakiVtDecoder>.allocate(capacity: 1)
			let err = chiaki_vt_decoder_init(d, log.pointer, config.decoderCodec, config.videoProfile.max_fps,
				vtFrameCallback, user)
			guard err == CHIAKI_ERR_SUCCESS else {
				d.deallocate()
				throw StartError.decoderInit(err)
			}
			decoder = d
		}

		/// The sample callback for `chiaki_session_set_video_sample_cb`.
		var sampleCallback: ChiakiVideoSampleCallback { chiaki_vt_decoder_video_sample_cb }

		/// The user pointer that goes with `sampleCallback`.
		var sampleUser: UnsafeMutableRawPointer { UnsafeMutableRawPointer(decoder) }

		/// Call after the session is joined: no more samples arrive.
		func fini() {
			chiaki_vt_decoder_fini(decoder)
			decoder.deallocate()
		}
	}
}

/// `ChiakiVtFrameCallback`: runs on a VideoToolbox thread and owns the frame. No main actor.
private let vtFrameCallback: ChiakiVtFrameCallback = { frame, user in
	guard let frame else { return }
	guard let run = CallbackBox.object(user, as: Session.Run.self), let video = run.video else {
		chiaki_video_frame_release(frame)
		return
	}
	video.slot.present(frame)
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
