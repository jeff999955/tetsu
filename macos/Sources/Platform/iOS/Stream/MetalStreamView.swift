// The video surface on iOS: a UIView whose layer is a CAMetalLayer, and the renderer on it
// (docs/ipados/README.md, CON-605). Same initializer as the macOS view
// (Platform/macOS/Session/MetalStreamView.swift), so the shared `StreamRootView` uses it.
//
// The renderer is the Metal one (docs/native-video/README.md CON-403). If it fails to start, the
// view stays black and the log has one error line.
//
// Input: the owner uses a DualSense only (PLAN §4). No keyboard, mouse or touch input goes
// to the stream. The one gesture is a two-finger tap: it opens the stream menu
// (`ControllerStateSource.streamMenuRequested`).
//
// `hideCursor` and `fullscreenDoubleClick` have no effect on iOS. The view always fills the
// screen and hides the status bar and the home indicator while it shows, so
// `startFullscreen` has no effect either.
//
// iOS only.

import QuartzCore
import SwiftUI
import UIKit
import CChiaki
import CChiakiMetalRender

extension Session {
	/// The stream surface for SwiftUI on iOS.
	struct MetalStreamView: View {
		let slot: RendererSlot
		let input: any ControllerStateSource
		let metalParams: ChiakiMtlRenderParams
		let mode: DisplayMode
		let hideCursor: Bool
		let fullscreenDoubleClick: Bool
		let startFullscreen: Bool

		var body: some View {
			StreamSurface(slot: slot, input: input, metalParams: metalParams, mode: mode)
				.ignoresSafeArea()
				.statusBarHidden(true)
				.persistentSystemOverlays(.hidden)
		}
	}

	/// The `UIViewRepresentable` around `StreamUIView`.
	struct StreamSurface: UIViewRepresentable {
		let slot: RendererSlot
		let input: any ControllerStateSource
		let metalParams: ChiakiMtlRenderParams
		let mode: DisplayMode

		func makeUIView(context: Context) -> StreamUIView {
			StreamUIView(slot: slot, input: input, metalParams: metalParams, mode: mode)
		}

		func updateUIView(_ view: StreamUIView, context: Context) {
			view.input = input
			view.apply(metalParams: metalParams, mode: mode)
		}

		static func dismantleUIView(_ view: StreamUIView, coordinator: ()) {
			view.destroyRenderer()
		}
	}

	/// The view that owns the renderer. Its layer is the CAMetalLayer.
	final class StreamUIView: UIView {
		private let slot: RendererSlot
		private let log = ChiakiLogBridge()
		/// The Metal renderer, or nil.
		private(set) var metalRenderer: OpaquePointer?
		private var metalParams: ChiakiMtlRenderParams
		private var mode: DisplayMode
		/// The last size given to `chiaki_mtl_renderer_resize`, in pixels.
		private(set) var lastPixelSize: (UInt32, UInt32) = (0, 0)

		var input: any ControllerStateSource

		override class var layerClass: AnyClass { CAMetalLayer.self }

		/// The layer (layerClass makes it a CAMetalLayer).
		var metalLayer: CAMetalLayer {
			guard let metal = layer as? CAMetalLayer else {
				preconditionFailure("StreamUIView.layerClass is CAMetalLayer")
			}
			return metal
		}

		/// The two-finger tap that opens the stream menu.
		private(set) var menuTap: UITapGestureRecognizer?

		init(slot: RendererSlot, input: any ControllerStateSource, metalParams: ChiakiMtlRenderParams,
			mode: DisplayMode) {
			self.slot = slot
			self.input = input
			self.metalParams = metalParams
			self.mode = mode
			super.init(frame: .zero)
			backgroundColor = .black
			isOpaque = true
			isMultipleTouchEnabled = true
			metalLayer.isOpaque = true
			metalLayer.framebufferOnly = true

			let menuTap = UITapGestureRecognizer(target: self, action: #selector(twoFingerTap))
			menuTap.numberOfTouchesRequired = 2
			addGestureRecognizer(menuTap)
			self.menuTap = menuTap

			registerForTraitChanges([UITraitDisplayScale.self]) { (view: StreamUIView, _: UITraitCollection) in
				view.updateScale()
			}
		}

		@available(*, unavailable)
		required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

		override func didMoveToWindow() {
			super.didMoveToWindow()
			guard window != nil else { return }
			updateScale()
			createRendererIfNeeded()
		}

		override func layoutSubviews() {
			super.layoutSubviews()
			updateScale()
		}

		/// `chiaki_mtl_renderer_create` on the layer. The view calls it when it enters a window.
		func createRendererIfNeeded() {
			guard metalRenderer == nil else { return }
			var mp = metalParams
			let layerPointer = Unmanaged.passUnretained(metalLayer).toOpaque()
			guard let r = chiaki_mtl_renderer_create(layerPointer, &mp, log.pointer) else {
				AppLog.app.error("chiaki_mtl_renderer_create failed")
				FileHandle.standardError.write(Data("[ChiakiPad] [E] chiaki_mtl_renderer_create failed\n".utf8))
				return
			}
			metalRenderer = r
			chiaki_mtl_renderer_set_mode(r, mode.renderMode)
			lastPixelSize = (0, 0)
			updateScale()
			slot.set(r)
			AppLog.app.info("Stream view: Metal renderer")
		}

		/// Clears the slot first (no frame callback holds the renderer after that), then destroys.
		func destroyRenderer() {
			guard let r = metalRenderer else { return }
			slot.set(nil)
			metalRenderer = nil
			chiaki_mtl_renderer_destroy(r)
		}

		isolated deinit {
			if let r = metalRenderer {
				slot.set(nil)
				chiaki_mtl_renderer_destroy(r)
			}
		}

		/// Applies the settings live: the render parameters always, the mode when it changes.
		func apply(metalParams: ChiakiMtlRenderParams, mode: DisplayMode) {
			self.metalParams = metalParams
			let modeChanged = mode != self.mode
			self.mode = mode
			guard let r = metalRenderer else { return }
			var mp = metalParams
			chiaki_mtl_renderer_set_params(r, &mp)
			if modeChanged {
				chiaki_mtl_renderer_set_mode(r, mode.renderMode)
			}
		}

		/// `chiaki_mtl_renderer_resize` on each size or scale change, in pixels.
		func updateScale() {
			let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2
			if contentScaleFactor != scale {
				contentScaleFactor = scale
			}
			let w = UInt32(max(0, (bounds.width * scale).rounded()))
			let h = UInt32(max(0, (bounds.height * scale).rounded()))
			guard w > 0, h > 0, (w, h) != lastPixelSize else { return }
			if let r = metalRenderer {
				lastPixelSize = (w, h)
				chiaki_mtl_renderer_resize(r, w, h)
			}
		}

		/// The one touch gesture: two fingers open the stream menu.
		@objc func twoFingerTap() {
			input.streamMenuRequested?()
		}
	}
}
