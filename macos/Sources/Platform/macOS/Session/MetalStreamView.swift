// The video surface: a layer-backed NSView with a CAMetalLayer, and the renderer on it
// (contract C4). Every key and mouse event goes to KeyboardMouseEventHandling.handle (contract C5).
//
// The renderer is the Metal one (docs/native-video/README.md C3). If it fails to start, the
// view stays black and the log has one error line.
//
// macOS only (docs/ipados/README.md, C4). On iOS, Platform/iOS/Stream/ has a
// `Session.MetalStreamView` with the same initializer (task V). `DisplayMode` and
// `hidesCursor` are shared: Session/StreamDisplayMode.swift.

import AppKit
import QuartzCore
import SwiftUI
import CChiaki
import CChiakiMetalRender

extension Session {
	/// The stream surface for SwiftUI.
	struct MetalStreamView: NSViewRepresentable {
		let slot: RendererSlot
		let input: any ControllerStateSource
		let metalParams: ChiakiMtlRenderParams
		let mode: DisplayMode
		let hideCursor: Bool
		let fullscreenDoubleClick: Bool
		let startFullscreen: Bool

		func makeNSView(context: Context) -> StreamNSView {
			let view = StreamNSView(slot: slot, input: input, metalParams: metalParams, mode: mode)
			view.startFullscreen = startFullscreen
			update(view)
			return view
		}

		func updateNSView(_ view: StreamNSView, context: Context) {
			update(view)
		}

		static func dismantleNSView(_ view: StreamNSView, coordinator: ()) {
			view.removeMenuKeyMonitorForDismantle()
			view.destroyRenderer()
			view.leaveFullscreenIfEntered()
		}

		private func update(_ view: StreamNSView) {
			view.input = input
			view.hideCursor = hideCursor
			view.fullscreenDoubleClick = fullscreenDoubleClick
			view.apply(metalParams: metalParams, mode: mode)
		}
	}

	/// The layer-backed view that owns the renderer.
	final class StreamNSView: NSView {
		private let slot: RendererSlot
		private let metalLayer = CAMetalLayer()
		private let log = ChiakiLogBridge()
		/// The Metal renderer, or nil.
		private var metalRenderer: OpaquePointer?
		private var metalParams: ChiakiMtlRenderParams
		private var mode: DisplayMode
		private var lastPixelSize: (UInt32, UInt32) = (0, 0)
		private var trackingArea: NSTrackingArea?
		private var enteredFullscreen = false
		private var menuKeyMonitor: Any?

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

		init(slot: RendererSlot, input: any ControllerStateSource, metalParams: ChiakiMtlRenderParams,
			mode: DisplayMode) {
			self.slot = slot
			self.input = input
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
			guard let window else {
				removeMenuKeyMonitor()
				return
			}
			installMenuKeyMonitor()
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

		/// `chiaki_mtl_renderer_create` on the layer.
		private func createRendererIfNeeded() {
			guard metalRenderer == nil else { return }
			var mp = metalParams
			let layerPointer = Unmanaged.passUnretained(metalLayer).toOpaque()
			guard let r = chiaki_mtl_renderer_create(layerPointer, &mp, log.pointer) else {
				AppLog.app.error("chiaki_mtl_renderer_create failed")
				FileHandle.standardError.write(Data("[ChiakiMac] [E] chiaki_mtl_renderer_create failed\n".utf8))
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

		func leaveFullscreenIfEntered() {
			if enteredFullscreen, let window, window.styleMask.contains(.fullScreen) {
				window.toggleFullScreen(nil)
			}
			enteredFullscreen = false
		}

		isolated deinit {
			if let r = metalRenderer {
				slot.set(nil)
				chiaki_mtl_renderer_destroy(r)
			}
		}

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

		/// `chiaki_mtl_renderer_resize` on each size or backing-scale change, in pixels.
		private func updateScale() {
			let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
			metalLayer.contentsScale = scale
			let w = UInt32(max(0, (bounds.width * scale).rounded()))
			let h = UInt32(max(0, (bounds.height * scale).rounded()))
			guard w > 0, h > 0, (w, h) != lastPixelSize else { return }
			if let r = metalRenderer {
				lastPixelSize = (w, h)
				chiaki_mtl_renderer_resize(r, w, h)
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
			// A cast to the concrete macOS class: in the app, the run-time cast
			// `input as? KeyboardMouseEventHandling` failed (owner log, 2026-12-05), so no key or
			// mouse event reached Input since task K. Input.Manager is in this module.
			(input as? Input.Manager)?.handle(event, in: bounds.size) ?? false
		}

		override func keyDown(with event: NSEvent) {
			if !send(event) { super.keyDown(with: event) }
		}

		/// Command+O and Control+O (the stream menu) go through an app-level key monitor: the
		/// SwiftUI hosting view and the first responder chain do not always pass Command keys
		/// to this view (focus on an overlay, key equivalents kept by the hosting view).
		private func installMenuKeyMonitor() {
			guard menuKeyMonitor == nil else { return }
			menuKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
				guard let self, Self.isMenuShortcut(event) else { return event }
				guard let window = self.window, event.window === window else {
					Input.log.info("Stream menu key: not for the stream window")
					return event
				}
				let used = self.send(event)
				Input.log.info("Stream menu key: sent to Input, used \(used)")
				return used ? nil : event
			}
		}

		private func removeMenuKeyMonitor() {
			if let menuKeyMonitor { NSEvent.removeMonitor(menuKeyMonitor) }
			menuKeyMonitor = nil
		}

		func removeMenuKeyMonitorForDismantle() { removeMenuKeyMonitor() }

		static func isMenuShortcut(_ event: NSEvent) -> Bool {
			let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
			return (flags.contains(.command) || flags.contains(.control))
				&& event.charactersIgnoringModifiers?.lowercased() == "o"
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
