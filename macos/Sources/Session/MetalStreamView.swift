// The video surface: a layer-backed NSView with a CAMetalLayer, and the renderer on it
// (contract C4). Every key and mouse event goes to ControllerStateSource.handle (contract C5).
//
// The renderer is the libplacebo one (placebo pipeline) or the Metal one (ffmpeg-metal and
// native, docs/native-video/README.md C3 and C5). The decoder chose the pipeline before the
// view exists (`RendererSlot.wantsMetal`). If the Metal renderer fails here, the view uses
// the libplacebo renderer.

import AppKit
import QuartzCore
import SwiftUI
import CChiaki
import CChiakiRender
import CChiakiMetalRender

extension Session {
	/// How the video fills the view (`ChiakiWindow.VideoMode`).
	enum DisplayMode: Sendable, Equatable, CaseIterable {
		case normal, zoom, stretch

		var renderMode: ChiakiRenderMode {
			switch self {
			case .normal: CHIAKI_RENDER_MODE_NORMAL
			case .zoom: CHIAKI_RENDER_MODE_ZOOM
			case .stretch: CHIAKI_RENDER_MODE_STRETCH
			}
		}

		var title: String {
			switch self {
			case .normal: "Normal"
			case .zoom: "Zoom"
			case .stretch: "Stretch"
			}
		}
	}

	/// True if the stream view hides the cursor: the `hideCursor` setting is on and the stream
	/// menu is closed. The menu needs the cursor for its controls (D17, task F5.3).
	static func hidesCursor(setting hideCursor: Bool, menuOpen: Bool) -> Bool {
		hideCursor && !menuOpen
	}

	/// The stream surface for SwiftUI.
	struct MetalStreamView: NSViewRepresentable {
		let slot: RendererSlot
		let input: any ControllerStateSource
		let params: ChiakiRenderParams
		let metalParams: ChiakiMtlRenderParams
		let mode: DisplayMode
		let hideCursor: Bool
		let fullscreenDoubleClick: Bool
		let startFullscreen: Bool

		func makeNSView(context: Context) -> StreamNSView {
			let view = StreamNSView(slot: slot, input: input, params: params, metalParams: metalParams, mode: mode)
			view.startFullscreen = startFullscreen
			update(view)
			return view
		}

		func updateNSView(_ view: StreamNSView, context: Context) {
			update(view)
		}

		static func dismantleNSView(_ view: StreamNSView, coordinator: ()) {
			view.destroyRenderer()
			view.leaveFullscreenIfEntered()
		}

		private func update(_ view: StreamNSView) {
			view.input = input
			view.hideCursor = hideCursor
			view.fullscreenDoubleClick = fullscreenDoubleClick
			view.apply(params: params, metalParams: metalParams, mode: mode)
		}
	}

	/// The layer-backed view that owns the renderer.
	final class StreamNSView: NSView {
		private let slot: RendererSlot
		private let metalLayer = CAMetalLayer()
		private let log = ChiakiLogBridge()
		/// The libplacebo renderer, or nil.
		private var renderer: OpaquePointer?
		/// The Metal renderer, or nil. At most one of the two exists.
		private var metalRenderer: OpaquePointer?
		private var params: ChiakiRenderParams
		private var metalParams: ChiakiMtlRenderParams
		private var mode: DisplayMode
		private var lastPixelSize: (UInt32, UInt32) = (0, 0)
		private var trackingArea: NSTrackingArea?
		private var enteredFullscreen = false

		var input: any ControllerStateSource
		var startFullscreen = false
		var fullscreenDoubleClick = false
		/// False while the stream menu is open (`Session.hidesCursor`).
		var hideCursor = false {
			didSet {
				guard hideCursor != oldValue, let window else { return }
				window.invalidateCursorRects(for: self)
				// Cursor rects apply at the next mouse move. Set the cursor now, so that it
				// shows (or hides) as soon as Command+O or Escape changes the menu.
				let mouse = convert(window.mouseLocationOutsideOfEventStream, from: nil)
				if window.isKeyWindow, bounds.contains(mouse) {
					(hideCursor ? Self.invisibleCursor : NSCursor.arrow).set()
				}
			}
		}

		private static let invisibleCursor = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)

		init(slot: RendererSlot, input: any ControllerStateSource, params: ChiakiRenderParams,
			metalParams: ChiakiMtlRenderParams, mode: DisplayMode) {
			self.slot = slot
			self.input = input
			self.params = params
			self.metalParams = metalParams
			self.mode = mode
			super.init(frame: .zero)
			wantsLayer = true
			layerContentsRedrawPolicy = .never
		}

		@available(*, unavailable)
		required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

		override func makeBackingLayer() -> CALayer {
			metalLayer.isOpaque = true
			metalLayer.backgroundColor = NSColor.black.cgColor
			metalLayer.framebufferOnly = true
			return metalLayer
		}

		override var acceptsFirstResponder: Bool { true }
		override var isOpaque: Bool { true }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			guard let window else { return }
			window.makeFirstResponder(self)
			updateScale()
			createRendererIfNeeded()
			if startFullscreen, !window.styleMask.contains(.fullScreen) {
				startFullscreen = false
				enteredFullscreen = true
				window.toggleFullScreen(nil)
			}
		}

		override func viewDidChangeBackingProperties() {
			super.viewDidChangeBackingProperties()
			updateScale()
		}

		override func layout() {
			super.layout()
			updateScale()
		}

		/// The Metal renderer if the decoder chose a Metal pipeline and it starts, else
		/// `chiaki_renderer_create` on the layer, with the bundle's Resources/shaders folder.
		private func createRendererIfNeeded() {
			guard renderer == nil, metalRenderer == nil else { return }
			if slot.wantsMetal {
				var mp = metalParams
				let layerPointer = Unmanaged.passUnretained(metalLayer).toOpaque()
				if let r = chiaki_mtl_renderer_create(layerPointer, &mp, log.pointer) {
					metalRenderer = r
					chiaki_mtl_renderer_set_mode(r, mode.renderMode)
					lastPixelSize = (0, 0)
					updateScale()
					slot.setMetal(r)
					AppLog.app.info("Stream view: Metal renderer (\(self.slot.currentPipeline.rawValue, privacy: .public))")
					return
				}
				// ffmpeg-metal frames then go to the libplacebo renderer; native frames are lost
				AppLog.app.error("chiaki_mtl_renderer_create failed; using the libplacebo renderer (pipeline \(self.slot.currentPipeline.rawValue, privacy: .public))")
			}
			let shaderDir = Bundle.main.resourceURL?.appendingPathComponent("shaders", isDirectory: true).path ?? ""
			let layerPointer = Unmanaged.passUnretained(metalLayer).toOpaque()
			var p = params
			let r = shaderDir.withCString { dir in
				chiaki_renderer_create(layerPointer, dir, &p, log.pointer)
			}
			guard let r else {
				AppLog.app.error("chiaki_renderer_create failed")
				return
			}
			renderer = r
			chiaki_renderer_set_mode(r, mode.renderMode)
			lastPixelSize = (0, 0)
			updateScale()
			slot.set(r)
		}

		/// Clears the slot first (no frame callback holds the renderer after that), then destroys.
		func destroyRenderer() {
			if let r = metalRenderer {
				slot.setMetal(nil)
				metalRenderer = nil
				chiaki_mtl_renderer_destroy(r)
			}
			guard let r = renderer else { return }
			slot.set(nil)
			renderer = nil
			chiaki_renderer_destroy(r)
		}

		func leaveFullscreenIfEntered() {
			if enteredFullscreen, let window, window.styleMask.contains(.fullScreen) {
				window.toggleFullScreen(nil)
			}
			enteredFullscreen = false
		}

		isolated deinit {
			if let r = metalRenderer {
				slot.setMetal(nil)
				chiaki_mtl_renderer_destroy(r)
			}
			if let r = renderer {
				slot.set(nil)
				chiaki_renderer_destroy(r)
			}
		}

		func apply(params: ChiakiRenderParams, metalParams: ChiakiMtlRenderParams, mode: DisplayMode) {
			self.params = params
			self.metalParams = metalParams
			let modeChanged = mode != self.mode
			self.mode = mode
			if let r = metalRenderer {
				var mp = metalParams
				chiaki_mtl_renderer_set_params(r, &mp)
				if modeChanged {
					chiaki_mtl_renderer_set_mode(r, mode.renderMode)
				}
				return
			}
			guard let r = renderer else { return }
			var p = params
			chiaki_renderer_set_params(r, &p)
			if modeChanged {
				chiaki_renderer_set_mode(r, mode.renderMode)
			}
		}

		/// `chiaki_renderer_resize` on each size or backing-scale change, in pixels.
		private func updateScale() {
			let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
			metalLayer.contentsScale = scale
			let w = UInt32(max(0, (bounds.width * scale).rounded()))
			let h = UInt32(max(0, (bounds.height * scale).rounded()))
			guard w > 0, h > 0, (w, h) != lastPixelSize else { return }
			if let r = metalRenderer {
				lastPixelSize = (w, h)
				chiaki_mtl_renderer_resize(r, w, h)
			} else if let r = renderer {
				lastPixelSize = (w, h)
				chiaki_renderer_resize(r, w, h)
			}
		}

		// MARK: Cursor

		override func resetCursorRects() {
			if hideCursor {
				addCursorRect(bounds, cursor: Self.invisibleCursor)
			} else {
				super.resetCursorRects()
			}
		}

		// MARK: Events: everything goes to Input (contract C5). Session does no key mapping.

		override func updateTrackingAreas() {
			super.updateTrackingAreas()
			if let trackingArea { removeTrackingArea(trackingArea) }
			let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self)
			addTrackingArea(area)
			trackingArea = area
		}

		private func send(_ event: NSEvent) -> Bool {
			input.handle(event, in: bounds.size)
		}

		override func keyDown(with event: NSEvent) {
			if !send(event) { super.keyDown(with: event) }
		}

		override func keyUp(with event: NSEvent) {
			if !send(event) { super.keyUp(with: event) }
		}

		override func flagsChanged(with event: NSEvent) {
			if !send(event) { super.flagsChanged(with: event) }
		}

		override func mouseDown(with event: NSEvent) {
			window?.makeFirstResponder(self)
			let used = send(event)
			if event.clickCount == 2, fullscreenDoubleClick {
				window?.toggleFullScreen(nil)
			} else if !used {
				super.mouseDown(with: event)
			}
		}

		override func mouseUp(with event: NSEvent) {
			if !send(event) { super.mouseUp(with: event) }
		}

		override func mouseDragged(with event: NSEvent) {
			if !send(event) { super.mouseDragged(with: event) }
		}

		override func mouseMoved(with event: NSEvent) {
			if !send(event) { super.mouseMoved(with: event) }
		}

		override func rightMouseDown(with event: NSEvent) {
			if !send(event) { super.rightMouseDown(with: event) }
		}

		override func rightMouseUp(with event: NSEvent) {
			if !send(event) { super.rightMouseUp(with: event) }
		}

		override func rightMouseDragged(with event: NSEvent) {
			if !send(event) { super.rightMouseDragged(with: event) }
		}

		override func otherMouseDown(with event: NSEvent) {
			if !send(event) { super.otherMouseDown(with: event) }
		}

		override func otherMouseUp(with event: NSEvent) {
			if !send(event) { super.otherMouseUp(with: event) }
		}

		override func otherMouseDragged(with event: NSEvent) {
			if !send(event) { super.otherMouseDragged(with: event) }
		}

		override func scrollWheel(with event: NSEvent) {
			if !send(event) { super.scrollWheel(with: event) }
		}
	}
}
