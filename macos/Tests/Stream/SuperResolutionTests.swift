// Tests of the VideoToolbox super resolution stage of the Metal renderer
// (docs/super-resolution/, task SR).
//
// The renderer loads its shaders from <folder of chiaki-macos-tests>/metal, as in
// StreamViewTests. The tests draw synthetic frames with the offscreen renderer and the upscaler
// CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION, so the frames take the same path as in a stream:
// super resolution on the pixel buffer, then the YUV pass and MetalFX. They print the output
// size and the median processing time of 30 frames. They skip when VideoToolbox cannot run
// the scaler (always in the iOS Simulator, whose SDK does not have it).
//
// The test runner (Tests/Runner/main.swift) is not part of task SR: MetalSettingsTests.all
// adds SuperResolutionTests.all.

import CoreVideo
import Foundation
import CChiaki
import CChiakiMetalRender
@testable import ChiakiMacCore

// The test hooks of RenderMetal/src/metal_render_internal.h. The internal header is not in the
// CChiakiMetalRender module, so the test declares the C functions here.
@_silgen_name("chiaki_mtl_renderer_create_offscreen")
private func chiakiMtlRendererCreateOffscreen(_ p: UnsafePointer<ChiakiMtlRenderParams>?,
	_ log: UnsafeMutablePointer<ChiakiLog>?) -> OpaquePointer?

@_silgen_name("chiaki_mtl_renderer_render_offscreen")
private func chiakiMtlRendererRenderOffscreen(_ r: OpaquePointer?, _ frame: UnsafeMutablePointer<ChiakiVideoFrame>?,
	_ width: UInt32, _ height: UInt32, _ rgba: UnsafeMutablePointer<Float>?) -> Bool

@_silgen_name("chiaki_mtl_super_resolution_supported")
private func chiakiMtlSuperResolutionSupported() -> Bool

@_silgen_name("chiaki_mtl_renderer_last_super_resolution")
private func chiakiMtlRendererLastSuperResolution(_ r: OpaquePointer?, _ outW: UnsafeMutablePointer<UInt32>?,
	_ outH: UnsafeMutablePointer<UInt32>?, _ ms: UnsafeMutablePointer<Double>?) -> Bool

/// A ChiakiLog that keeps every line.
fileprivate final class SRLogCapture: @unchecked Sendable {
	private let lock = NSLock()
	private var lines: [String] = []
	let pointer: UnsafeMutablePointer<ChiakiLog>

	init() {
		pointer = .allocate(capacity: 1)
		chiaki_log_init(pointer, ChiakiLogBridge.allLevels, srLogCaptureCallback,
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

private let srLogCaptureCallback: ChiakiLogCb = { _, msg, user in
	guard let msg, let user else { return }
	Unmanaged<SRLogCapture>.fromOpaque(user).takeUnretainedValue().append(String(cString: msg))
}

enum SuperResolutionTests {
	static let all: [TestCase] = [
		TestCase("super resolution: 1280x720 (factor 1.5) and 640x352 (factor 2) in a 1080p view, size and median time",
			upscale),
		TestCase("super resolution: 1920x1080, 960x540 and 10-bit frames fall back to MetalFX, logged once", fallback),
	]

	/// The view of the tests: a 1080p window.
	static let viewW: UInt32 = 1920
	static let viewH: UInt32 = 1080

	/// Skips where VideoToolbox cannot run the scaler.
	static func requireSupport() throws {
		#if targetEnvironment(simulator)
		throw TestSkipped(reason: "the iOS Simulator SDK has no VideoToolbox super resolution")
		#else
		if !chiakiMtlSuperResolutionSupported() {
			throw TestSkipped(reason: "VTLowLatencySuperResolutionScalerConfiguration is not supported here")
		}
		#endif
	}

	/// A grey ramp in an IOSurface-backed NV12 (8 bit) or P010 (10 bit) pixel buffer.
	static func syntheticFrame(width: Int, height: Int, tenBit: Bool) throws -> ChiakiVideoFrame {
		let pb = try StreamViewTests.pixelBuffer(width: width, height: height, tenBit: tenBit)
		CVPixelBufferLockBaseAddress(pb, [])
		for plane in 0..<2 {
			guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, plane) else { continue }
			let rows = CVPixelBufferGetHeightOfPlane(pb, plane)
			let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, plane)
			for y in 0..<rows {
				let row = base.advanced(by: y * stride)
				if tenBit {
					let px = row.assumingMemoryBound(to: UInt16.self)
					for x in 0..<(stride / 2) {
						px[x] = plane == 0 ? UInt16((64 + (x * 876) / max(width, 1)) << 6) : UInt16(512 << 6)
					}
				} else {
					let px = row.assumingMemoryBound(to: UInt8.self)
					for x in 0..<stride {
						px[x] = plane == 0 ? UInt8(16 + (x * 219) / max(width, 1) % 220) : 128
					}
				}
			}
		}
		CVPixelBufferUnlockBaseAddress(pb, [])
		return tenBit
			? StreamViewTests.frame(pb, primaries: 9, transfer: 16, matrix: 9)
			: StreamViewTests.frame(pb)
	}

	fileprivate static func makeRenderer(_ log: SRLogCapture) throws -> OpaquePointer {
		var p = StreamViewTests.params(upscaler: CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION)
		guard let r = chiakiMtlRendererCreateOffscreen(&p, log.pointer) else {
			throw TestFailure(description: "chiaki_mtl_renderer_create_offscreen failed: \(log.all)")
		}
		return r
	}

	/// Draws one new frame to the view size. Returns (applied, output w, output h, ms).
	static func draw(_ r: OpaquePointer, width: Int, height: Int, tenBit: Bool = false) throws
		-> (applied: Bool, w: UInt32, h: UInt32, ms: Double) {
		var vf = try syntheticFrame(width: width, height: height, tenBit: tenBit)
		guard chiakiMtlRendererRenderOffscreen(r, &vf, viewW, viewH, nil) else {
			throw TestFailure(description: "render_offscreen failed for \(width)x\(height)")
		}
		var w: UInt32 = 0, h: UInt32 = 0, ms = 0.0
		let applied = chiakiMtlRendererLastSuperResolution(r, &w, &h, &ms)
		return (applied, w, h, ms)
	}

	/// Sources that the scaler takes, in the 1080p view: 1280x720 at factor 1.5 fills it;
	/// 640x352 needs 3, so it gets the largest factor (2, 1280x704) and MetalFX does the rest.
	/// 30 frames each; prints the median time.
	@MainActor
	static func upscale() throws {
		try requireSupport()
		let log = SRLogCapture()
		let r = try makeRenderer(log)
		defer { chiaki_mtl_renderer_destroy(r) }
		for (w, h, factor, ow, oh) in [(1280, 720, "1.5", viewW, viewH), (640, 352, "2", UInt32(1280), UInt32(704))] {
			// The session starts on its queue (the model can take 500 ms): MetalFX until then
			let end = Date().addingTimeInterval(10)
			var first = try draw(r, width: w, height: h)
			while !first.applied && Date() < end {
				if log.count("super resolution off") > 0 { break }
				Thread.sleep(forTimeInterval: 0.02)
				first = try draw(r, width: w, height: h)
			}
			try expect(first.applied, "\(w)x\(h): no super resolution: \(log.all)")
			try expectEqual(first.w, ow, "\(w)x\(h): output width")
			try expectEqual(first.h, oh, "\(w)x\(h): output height")
			var times: [Double] = []
			for _ in 0..<30 {
				let d = try draw(r, width: w, height: h)
				try expect(d.applied && d.w == ow && d.h == oh, "\(w)x\(h): \(d)")
				times.append(d.ms)
			}
			times.sort()
			let median = (times[14] + times[15]) / 2
			print(String(format: "      super resolution %dx%d to %ux%u (factor %@, 8 bit): median %.2f ms of 30 frames "
				+ "(min %.2f, max %.2f)", w, h, first.w, first.h, factor, median, times.first!, times.last!))
			try expect(log.count("Metal renderer: super resolution \(w)x\(h) to \(ow)x\(oh) factor \(factor), 420v") == 1,
				"\(log.all)")
		}
		// The stats line comes every 5 s with super resolution
		Thread.sleep(forTimeInterval: 5.1)
		_ = try draw(r, width: 640, height: 352)
		let stats = log.all.filter { $0.contains("Metal renderer: stats sr ") }
		try expectEqual(stats.count, 1, "\(log.all)")
		print("      \(stats[0])")
		try expect(log.count("super resolution off") == 0, "\(log.all)")
		withExtendedLifetime(log) {}
	}

	/// 1920x1080 is over the scaler's maximum here, 960x540 is not a multiple of 16, and
	/// 10-bit (P010, HDR) is not a format it takes: the frames go through MetalFX at their own
	/// size, nothing is dropped, and each reason is in the log once.
	@MainActor
	static func fallback() throws {
		try requireSupport()
		let log = SRLogCapture()
		let r = try makeRenderer(log)
		defer { chiaki_mtl_renderer_destroy(r) }
		for _ in 0..<3 {
			let d = try draw(r, width: 1920, height: 1080)
			try expect(!d.applied && d.w == 1920 && d.h == 1080, "1080p: \(d)")
		}
		let size = "super resolution off: source 1920x1080 is outside the supported sizes"
		try expectEqual(log.count(size), 1, "\(log.all)")
		print("      \(log.all.first { $0.contains(size) } ?? "")")

		for _ in 0..<3 {
			let d = try draw(r, width: 1280, height: 720, tenBit: true)
			try expect(!d.applied && d.w == 1280 && d.h == 720, "10 bit: \(d)")
		}
		for _ in 0..<3 {
			let d = try draw(r, width: 960, height: 540)
			try expect(!d.applied && d.w == 960 && d.h == 540, "540p: \(d)")
		}
		let align = "super resolution off: source 960x540: the scaler takes only widths and heights that are multiples of 16"
		try expectEqual(log.count(align), 1, "\(log.all)")
		print("      \(log.all.first { $0.contains(align) } ?? "")")

		let format = "super resolution off: pixel format x420 (10 bit 4:2:0 video range) is not supported"
		try expectEqual(log.count(format), 1, "\(log.all)")
		print("      \(log.all.first { $0.contains(format) } ?? "")")
		try expect(log.count("cannot") == 0 && log.count("failed") == 0, "\(log.all)")
		withExtendedLifetime(log) {}
	}
}
