// Tests of the iOS Metal stream view and the renderer's iOS branch (docs/ipados/README.md,
// task TSK-603).
//
// The renderer tests start the real Metal renderer on a CAMetalLayer that is not in a window.
// It loads its shaders from <folder of chiaki-macos-tests>/metal (macos/CMakeLists.txt copies
// them there). They run on macOS and in the iOS Simulator. The StreamUIView test and the
// MetalFX fallback test run on iOS only.

import CoreGraphics
import CoreVideo
import Foundation
import QuartzCore
#if os(iOS)
import UIKit
#endif
import CChiaki
import CChiakiMetalRender
@testable import ChiakiMacCore

/// The renderer's output log text (RenderMetal/src/metal_render_internal.h). The internal
/// header is not in the CChiakiMetalRender module, so the test declares the C function here.
@_silgen_name("chiaki_mtl_output_describe")
private func chiakiMtlOutputDescribe(_ kind: UInt32, _ hasHdrMetadata: Bool, _ headroomCurrent: Float,
	_ headroomPotential: Float, _ buf: UnsafeMutablePointer<CChar>?, _ size: Int) -> UnsafePointer<CChar>?

/// ChiakiMtlOutputKind (metal_render_internal.h)
private enum OutputKind: UInt32 {
	case sdr709 = 0, sdr2020 = 1, pq = 2, hlg = 3
}

/// A ChiakiLog that keeps every line, for the checks of the renderer's log.
private final class LogCapture: @unchecked Sendable {
	private let lock = NSLock()
	private var lines: [String] = []
	let pointer: UnsafeMutablePointer<ChiakiLog>

	init() {
		pointer = .allocate(capacity: 1)
		chiaki_log_init(pointer, ChiakiLogBridge.allLevels, logCaptureCallback,
			Unmanaged.passUnretained(self).toOpaque())
	}

	deinit {
		pointer.deallocate()
	}

	func append(_ line: String) {
		lock.withLock { lines.append(line) }
	}

	func count(_ text: String) -> Int {
		lock.withLock { lines.filter { $0.contains(text) }.count }
	}

	var all: [String] { lock.withLock { lines } }
}

private let logCaptureCallback: ChiakiLogCb = { _, msg, user in
	guard let msg, let user else { return }
	Unmanaged<LogCapture>.fromOpaque(user).takeUnretainedValue().append(String(cString: msg))
}

enum StreamViewTests {
	static let all: [TestCase] = [
		TestCase("renderer on a CAMetalLayer: create, resize, set mode, destroy; the slot is empty", rendererLifecycle),
		TestCase("stream view (iOS): StreamUIView starts the renderer, resizes with the scale, two-finger tap", streamUIView),
		TestCase("renderer (iOS Simulator): MetalFX falls back to Lanczos and logs it once", metalFXFallback),
		TestCase("renderer: HDR PQ and HLG output with EDR; the output text for a given headroom", hdrOutput),
	]

	// MARK: Helpers

	/// The defaults of ChiakiMtlRenderParams (chiaki_metal_render.h), with deband and the
	/// colour adjustment off.
	static func params(upscaler: ChiakiMtlUpscaler = CHIAKI_MTL_UPSCALER_METALFX) -> ChiakiMtlRenderParams {
		var p = ChiakiMtlRenderParams()
		p.upscaler = Int32(upscaler.rawValue)
		p.downscaler = Int32(CHIAKI_MTL_DOWNSCALER_LANCZOS.rawValue)
		p.deband_enabled = false
		p.color_adjustment_enabled = false
		p.contrast = 1
		p.saturation = 1
		p.gamma = 1
		p.vsync_enabled = false
		p.zoom_factor = -1
		return p
	}

	/// An IOSurface-backed NV12 (8 bit) or P010 (10 bit) pixel buffer, as VideoToolbox gives.
	static func pixelBuffer(width: Int, height: Int, tenBit: Bool) throws -> CVPixelBuffer {
		let format = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
		let attributes: [CFString: Any] = [
			kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]() as CFDictionary,
			kCVPixelBufferMetalCompatibilityKey: true,
		]
		var pb: CVPixelBuffer?
		let status = CVPixelBufferCreate(nil, width, height, format, attributes as CFDictionary, &pb)
		guard status == kCVReturnSuccess, let pb else {
			throw TestFailure(description: "CVPixelBufferCreate failed: \(status)")
		}
		return pb
	}

	/// A frame that holds one reference to pb.
	static func frame(_ pb: CVPixelBuffer, primaries: UInt8 = 1, transfer: UInt8 = 1, matrix: UInt8 = 1,
		hdrMetadata: Bool = false) -> ChiakiVideoFrame {
		var vf = ChiakiVideoFrame()
		vf.pixel_buffer = Unmanaged.passRetained(pb)
		vf.pts = 1
		vf.color.color_primaries = primaries
		vf.color.transfer_characteristics = transfer
		vf.color.matrix_coefficients = matrix
		vf.color.has_hdr_metadata = hdrMetadata
		if hdrMetadata {
			vf.color.hdr_metadata.max_display_mastering_luminance = 10_000_000
			vf.color.hdr_metadata.min_display_mastering_luminance = 50
			vf.color.hdr_metadata.max_cll = 1000
			vf.color.hdr_metadata.max_fall = 400
		}
		return vf
	}

	/// Runs the main run loop until cond is true or the timeout ends. Returns cond.
	@MainActor
	static func wait(_ timeout: TimeInterval = 3, _ cond: () -> Bool) -> Bool {
		let end = Date().addingTimeInterval(timeout)
		while Date() < end {
			if cond() { return true }
			RunLoop.current.run(until: Date().addingTimeInterval(0.01))
		}
		return cond()
	}

	static func makeLayer() -> CAMetalLayer {
		let layer = CAMetalLayer()
		layer.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
		return layer
	}

	/// A controller source that does nothing (the stream view only reads streamMenuRequested).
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

	// MARK: Tests

	/// The renderer starts on a CAMetalLayer, takes a resize, a mode and a frame through the
	/// slot, and stops. The slot is empty after, and the frame's pixel buffer is released.
	@MainActor
	static func rendererLifecycle() throws {
		let log = LogCapture()
		let layer = makeLayer()
		let slot = Session.RendererSlot()
		var p = params()
		guard let r = chiaki_mtl_renderer_create(Unmanaged.passUnretained(layer).toOpaque(), &p, log.pointer) else {
			throw TestFailure(description: "chiaki_mtl_renderer_create failed: \(log.all)")
		}
		slot.set(r)
		try expect(!slot.isEmpty)
		try expect(log.count("Metal renderer: started on") == 1, "\(log.all)")

		chiaki_mtl_renderer_resize(r, 640, 360)
		chiaki_mtl_renderer_set_mode(r, Session.DisplayMode.zoom.renderMode)
		let pb = try pixelBuffer(width: 320, height: 180, tenBit: false)
		let baseline = CFGetRetainCount(pb)
		var vf = frame(pb)
		try expect(slot.present(&vf), "the renderer queued the frame")
		try expect(wait { layer.drawableSize == CGSize(width: 640, height: 360) },
			"drawable size \(layer.drawableSize)")
		try expect(wait { log.count("Metal renderer: output SDR BT.709") == 1 }, "\(log.all)")

		slot.set(nil)
		chiaki_mtl_renderer_destroy(r)
		try expect(slot.isEmpty, "the slot is empty after destroy")
		try expect(wait { CFGetRetainCount(pb) == baseline },
			"the renderer released the pixel buffer (\(CFGetRetainCount(pb)) != \(baseline))")
		try expect(log.count("Metal renderer: no") == 0 && log.count("cannot") == 0, "\(log.all)")
		withExtendedLifetime(log) {}
	}

	/// StreamUIView (iOS): the renderer on its own CAMetalLayer, the pixel size from the scale,
	/// the live mode, the two-finger tap, and the slot after dismantle and after deinit.
	@MainActor
	static func streamUIView() throws {
		#if os(iOS)
		let slot = Session.RendererSlot()
		let input = IdleInput()
		var menuRequests = 0
		input.streamMenuRequested = { menuRequests += 1 }
		let view = Session.StreamUIView(slot: slot, input: input, metalParams: params(), mode: .normal)
		try expect(view.layer is CAMetalLayer, "the layer is a CAMetalLayer")
		view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
		view.createRendererIfNeeded()
		try expect(view.metalRenderer != nil, "the renderer started")
		try expect(!slot.isEmpty, "the view put the renderer into the slot")

		let scale = view.contentScaleFactor
		try expect(scale >= 1, "scale \(scale)")
		try expect(view.lastPixelSize == (UInt32(200 * scale), UInt32(100 * scale)), "\(view.lastPixelSize)")
		view.frame = CGRect(x: 0, y: 0, width: 300, height: 150)
		view.layoutIfNeeded()
		try expect(view.lastPixelSize == (UInt32(300 * scale), UInt32(150 * scale)), "after layout: \(view.lastPixelSize)")
		try expect(wait { view.metalLayer.drawableSize == CGSize(width: 300 * scale, height: 150 * scale) },
			"drawable size \(view.metalLayer.drawableSize)")
		view.apply(metalParams: params(upscaler: CHIAKI_MTL_UPSCALER_LANCZOS), mode: .stretch)

		try expectEqual(view.menuTap?.numberOfTouchesRequired, 2)
		try expectEqual(view.gestureRecognizers?.count, 1, "the two-finger tap is the only gesture")
		view.twoFingerTap()
		try expectEqual(menuRequests, 1, "the two-finger tap requests the stream menu")

		view.destroyRenderer()
		try expect(view.metalRenderer == nil)
		try expect(slot.isEmpty, "dismantle clears the slot")

		// A view that goes away without dismantle clears the slot in deinit
		let slot2 = Session.RendererSlot()
		autoreleasepool {
			let view2 = Session.StreamUIView(slot: slot2, input: input, metalParams: params(), mode: .normal)
			view2.frame = CGRect(x: 0, y: 0, width: 64, height: 36)
			view2.createRendererIfNeeded()
		}
		try expect(slot2.isEmpty, "deinit clears the slot")
		#else
		throw TestSkipped(reason: "StreamUIView is the iOS stream view")
		#endif
	}

	/// The iOS Simulator SDK has no MetalFX: an upscale with the MetalFX upscaler uses Lanczos
	/// and logs it once.
	@MainActor
	static func metalFXFallback() throws {
		#if os(iOS) && targetEnvironment(simulator)
		let log = LogCapture()
		let layer = makeLayer()
		var p = params(upscaler: CHIAKI_MTL_UPSCALER_METALFX)
		guard let r = chiaki_mtl_renderer_create(Unmanaged.passUnretained(layer).toOpaque(), &p, log.pointer) else {
			throw TestFailure(description: "chiaki_mtl_renderer_create failed: \(log.all)")
		}
		defer { chiaki_mtl_renderer_destroy(r) }
		chiaki_mtl_renderer_resize(r, 1280, 720)
		let message = "MetalFX is not in this SDK; using Lanczos"
		for _ in 0..<3 {
			var vf = frame(try pixelBuffer(width: 320, height: 180, tenBit: false))
			try expect(chiaki_mtl_renderer_present_frame(r, &vf))
			try expect(wait { log.count(message) >= 1 }, "\(log.all)")
		}
		// Let the last frames draw: the line must stay one
		_ = wait(0.3) { false }
		try expectEqual(log.count(message), 1, "\(log.all)")
		withExtendedLifetime(log) {}
		#elseif os(iOS)
		throw TestSkipped(reason: "the device SDK has MetalFX")
		#else
		throw TestSkipped(reason: "the macOS SDK has MetalFX")
		#endif
	}

	/// HDR frames give EDR output on the layer (PQ with HDR10 metadata, HLG), as on the Mac.
	/// The output kind does not depend on the headroom; the log text states the headroom when
	/// it is known (iOS) and says so when the display has no EDR headroom.
	@MainActor
	static func hdrOutput() throws {
		let log = LogCapture()
		let layer = makeLayer()
		var p = params()
		guard let r = chiaki_mtl_renderer_create(Unmanaged.passUnretained(layer).toOpaque(), &p, log.pointer) else {
			throw TestFailure(description: "chiaki_mtl_renderer_create failed: \(log.all)")
		}
		chiaki_mtl_renderer_resize(r, 320, 180)

		var pq = frame(try pixelBuffer(width: 320, height: 180, tenBit: true), primaries: 9, transfer: 16, matrix: 9,
			hdrMetadata: true)
		try expect(chiaki_mtl_renderer_present_frame(r, &pq))
		try expect(wait { log.count("Metal renderer: output HDR PQ (EDR), HDR10 metadata") == 1 }, "\(log.all)")
		// The iOS Simulator has no EDR metadata (CAEDRMetadata.isAvailable is false): the layer
		// keeps nil there.
		try expect(wait { layer.wantsExtendedDynamicRangeContent && (layer.edrMetadata != nil || !CAEDRMetadata.isAvailable) },
			"PQ: EDR on the layer (wantsEDR \(layer.wantsExtendedDynamicRangeContent), metadata \(layer.edrMetadata != nil), "
			+ "available \(CAEDRMetadata.isAvailable))")
		try expectEqual(layer.pixelFormat, .rgba16Float)
		try expectEqual(layer.colorspace?.name as String?, CGColorSpace.itur_2100_PQ as String)

		var hlg = frame(try pixelBuffer(width: 320, height: 180, tenBit: true), primaries: 9, transfer: 18, matrix: 9)
		try expect(chiaki_mtl_renderer_present_frame(r, &hlg))
		try expect(wait { log.count("Metal renderer: output HDR HLG (EDR)") == 1 }, "\(log.all)")
		try expect(wait { layer.colorspace?.name as String? == CGColorSpace.itur_2100_HLG as String }, "HLG colour space")
		try expect(layer.wantsExtendedDynamicRangeContent)
		try expectEqual(layer.pixelFormat, .rgba16Float)
		chiaki_mtl_renderer_destroy(r)
		withExtendedLifetime(log) {}

		// The output text for a given headroom
		func describe(_ kind: OutputKind, meta: Bool = false, current: Float, potential: Float) -> String {
			var buf = [CChar](repeating: 0, count: 192)
			_ = chiakiMtlOutputDescribe(kind.rawValue, meta, current, potential, &buf, buf.count)
			let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
			return String(decoding: bytes, as: UTF8.self)
		}
		// Unknown headroom (macOS, or a layer outside a window): the line as before
		try expectEqual(describe(.pq, meta: true, current: 0, potential: 0), "HDR PQ (EDR), HDR10 metadata")
		try expectEqual(describe(.sdr709, current: 0, potential: 0), "SDR BT.709")
		// An XDR display (iPad Pro M4: potential headroom well above 1): HDR with EDR
		try expectEqual(describe(.pq, meta: true, current: 1, potential: 16),
			"HDR PQ (EDR), HDR10 metadata, display EDR headroom 16.00 (now 1.00)")
		try expectEqual(describe(.hlg, current: 2, potential: 8), "HDR HLG (EDR), display EDR headroom 8.00 (now 2.00)")
		// A display without EDR headroom: still EDR output; the system tone maps to SDR
		try expectEqual(describe(.pq, current: 1, potential: 1),
			"HDR PQ (EDR), display EDR headroom 1.00 (now 1.00), no EDR on this display: the system tone maps to SDR")
		try expectEqual(describe(.sdr2020, current: 1, potential: 1), "SDR BT.2020, display EDR headroom 1.00 (now 1.00)")
	}
}
