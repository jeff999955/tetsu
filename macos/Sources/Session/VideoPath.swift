// The video path: FFmpeg decoder (lib/src/ffmpegdecoder.c) to the renderer (contract C4).
//
// The frame-available callback pulls the frame and calls chiaki_renderer_present_frame on
// the decoder's thread. Frames never go through the main actor (contract C6).

import Foundation
import CChiaki
import CChiakiRender

extension Session {
	/// The renderer of the stream view, shared by the view (main actor) and the frame
	/// callback (a lib/ thread). Contract C6: final, `@unchecked Sendable`, pointer behind a lock.
	final class RendererSlot: @unchecked Sendable {
		private let lock = NSLock()
		private var renderer: OpaquePointer?

		/// The view sets the renderer after `chiaki_renderer_create`, and clears it (nil)
		/// before `chiaki_renderer_destroy`.
		func set(_ renderer: OpaquePointer?) {
			lock.withLock { self.renderer = renderer }
		}

		var isEmpty: Bool { lock.withLock { renderer == nil } }

		/// Hands the frame to the renderer, which takes ownership. Without a renderer the frame
		/// is freed here. Returns true if the renderer queued it.
		@discardableResult
		func present(_ frame: ChiakiFfmpegFrame, framesLost: Int32) -> Bool {
			lock.lock()
			defer { lock.unlock() }
			guard let renderer else {
				var f = frame.frame
				av_frame_free(&f)
				return false
			}
			return chiaki_renderer_present_frame(renderer, frame, framesLost)
		}

		/// `chiaki_renderer_get_stats`, or zeros without a renderer.
		func stats() -> ChiakiRenderStats {
			lock.withLock {
				var out = ChiakiRenderStats()
				if let renderer {
					chiaki_renderer_get_stats(renderer, &out)
				}
				return out
			}
		}

		/// Runs `body` with the renderer under the lock (main actor calls: resize, params, mode).
		func withRenderer(_ body: (OpaquePointer) -> Void) {
			lock.withLock {
				if let renderer { body(renderer) }
			}
		}
	}

	/// The FFmpeg decoder of one run.
	final class VideoDecoder: @unchecked Sendable {
		let decoder: UnsafeMutablePointer<ChiakiFfmpegDecoder>
		let slot: RendererSlot

		/// `chiaki_ffmpeg_decoder_init` with the `hw_decoder` setting. `user` is the run.
		init(config: Config, log: ChiakiLogBridge, slot: RendererSlot, user: UnsafeMutableRawPointer) throws {
			self.slot = slot
			decoder = .allocate(capacity: 1)
			let err: ChiakiErrorCode
			if let hw = config.hardwareDecoder {
				err = hw.withCString { name in
					chiaki_ffmpeg_decoder_init(decoder, log.pointer, config.decoderCodec, config.videoProfile.max_fps,
						name, nil, videoFrameAvailableCallback, user)
				}
			} else {
				err = chiaki_ffmpeg_decoder_init(decoder, log.pointer, config.decoderCodec, config.videoProfile.max_fps,
					nil, nil, videoFrameAvailableCallback, user)
			}
			guard err == CHIAKI_ERR_SUCCESS else {
				decoder.deallocate()
				throw StartError.decoderInit(err)
			}
		}

		/// Call after the session is joined: no more samples arrive.
		func fini() {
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

extension Session {
	/// `CantDisplayCb`: the console shows content that Remote Play can't display.
	static let cantDisplayCallback: ChiakiCantDisplayCb = { user, cantDisplay in
		guard let run = CallbackBox.object(user, as: Session.Run.self) else { return }
		Session.StreamSession.post(run) { owner in
			owner.setCantDisplay(cantDisplay)
		}
	}
}
