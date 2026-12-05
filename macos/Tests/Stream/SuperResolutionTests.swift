// Tests of the VideoToolbox super resolution stage of the Metal renderer
// (docs/super-resolution/, task TSK-501).
//
// The renderer loads its shaders from <folder of chiaki-macos-tests>/metal, as in
// StreamViewTests. The tests draw synthetic frames with the offscreen renderer and the upscaler
// CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION, so the frames take the same path as in a stream:
// super resolution on the pixel buffer, then the YUV pass and MetalFX. They print the output
// size and the median processing time of 30 frames. They skip when VideoToolbox cannot run
// the scaler (always in the iOS Simulator, whose SDK does not have it).
//
// The test runner (Tests/Runner/main.swift) is not part of task TSK-501: MetalSettingsTests.all
// adds SuperResolutionTests.all.

import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox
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
	_ outH: UnsafeMutablePointer<UInt32>?, _ ms: UnsafeMutablePointer<Double>?,
	_ padMs: UnsafeMutablePointer<Double>?) -> Bool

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
		TestCase("super resolution: 1280x720 stays on MetalFX (no 1.5x); 640x352 (factor 2) in a 1080p view, size and median time",
			upscale),
		TestCase("super resolution: 960x540 and 640x360 through a padded copy, cropped; size, crop and median time",
			paddedSources),
		TestCase("super resolution: 1920x1080 and 10-bit frames fall back to MetalFX, logged once", fallback),
		TestCase("super resolution: measure the full VTSuperResolutionScaler at 1920x1080 and 1280x720 (task TSK-502)",
			measureFullScaler),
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

	/// A grey ramp in an IOSurface-backed NV12 (8 bit) or P010 (10 bit) pixel buffer. With
	/// bottomBand > 0 (8 bit only), the ramp stays below luma 120 and the last bottomBand rows
	/// are white (luma 235).
	static func syntheticFrame(width: Int, height: Int, tenBit: Bool, bottomBand: Int = 0) throws -> ChiakiVideoFrame {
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
					let band = bottomBand > 0 && plane == 0 && y >= rows - bottomBand
					for x in 0..<stride {
						if plane != 0 {
							px[x] = 128
						} else if band {
							px[x] = 235
						} else if bottomBand > 0 {
							px[x] = UInt8(16 + (x * 100) / max(width, 1) % 101)
						} else {
							px[x] = UInt8(16 + (x * 219) / max(width, 1) % 220)
						}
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

	/// Draws one new frame to the view size. Returns (applied, output w, output h, ms, pad ms).
	/// rgba (viewW * viewH * 4 floats) gets the view if given.
	static func draw(_ r: OpaquePointer, width: Int, height: Int, tenBit: Bool = false, bottomBand: Int = 0,
		rgba: UnsafeMutablePointer<Float>? = nil) throws -> (applied: Bool, w: UInt32, h: UInt32, ms: Double, padMs: Double) {
		var vf = try syntheticFrame(width: width, height: height, tenBit: tenBit, bottomBand: bottomBand)
		guard chiakiMtlRendererRenderOffscreen(r, &vf, viewW, viewH, rgba) else {
			throw TestFailure(description: "render_offscreen failed for \(width)x\(height)")
		}
		var w: UInt32 = 0, h: UInt32 = 0, ms = 0.0, padMs = 0.0
		let applied = chiakiMtlRendererLastSuperResolution(r, &w, &h, &ms, &padMs)
		return (applied, w, h, ms, padMs)
	}

	/// Draws until the session is ready (the model loads on a queue; MetalFX until then).
	fileprivate static func drawUntilApplied(_ r: OpaquePointer, _ log: SRLogCapture, width: Int, height: Int) throws
		-> (applied: Bool, w: UInt32, h: UInt32, ms: Double, padMs: Double) {
		let end = Date().addingTimeInterval(10)
		var d = try draw(r, width: width, height: height)
		while !d.applied && Date() < end {
			if log.count("super resolution off") > 0 { break }
			Thread.sleep(forTimeInterval: 0.02)
			d = try draw(r, width: width, height: height)
		}
		return d
	}

	/// In the 1080p view: 1280x720 has only factor 1.5, which the renderer does not use (softer
	/// than MetalFX, owner test 2026-12-05): MetalFX, one log line. 640x352 needs 3, so it gets
	/// the largest factor (2, 1280x704) and MetalFX does the rest. 30 frames; prints the median.
	@MainActor
	static func upscale() throws {
		try requireSupport()
		let log = SRLogCapture()
		let r = try makeRenderer(log)
		defer { chiaki_mtl_renderer_destroy(r) }
		for _ in 0..<3 {
			let d = try draw(r, width: 1280, height: 720)
			try expect(!d.applied && d.w == 1280 && d.h == 720, "720p: \(d)")
		}
		let no15 = "super resolution off: no whole-number factor for 1280x720"
		try expectEqual(log.count(no15), 1, "\(log.all)")
		print("      \(log.all.first { $0.contains(no15) } ?? "")")
		for (w, h, factor, ow, oh) in [(640, 352, "2", UInt32(1280), UInt32(704))] {
			// The session starts on its queue (the model can take 500 ms): MetalFX until then
			let end = Date().addingTimeInterval(10)
			let offBefore = log.count("super resolution off")
			var first = try draw(r, width: w, height: h)
			while !first.applied && Date() < end {
				if log.count("super resolution off") > offBefore { break }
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
		try expect(log.count("super resolution off") == 1, "\(log.all)")
		withExtendedLifetime(log) {}
	}

	/// 1920x1080 is over the scaler's maximum here, and 10-bit (P010, HDR) is not a format it
	/// takes: the frames go through MetalFX at their own size, nothing is dropped, and each
	/// reason is in the log once.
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
			// 640x352: factor 2, so the format check decides (1280x720 stops at the factor rule)
			let d = try draw(r, width: 640, height: 352, tenBit: true)
			try expect(!d.applied && d.w == 640 && d.h == 352, "10 bit: \(d)")
		}
		let format = "super resolution off: pixel format x420 (10 bit 4:2:0 video range) is not supported"
		try expectEqual(log.count(format), 1, "\(log.all)")
		print("      \(log.all.first { $0.contains(format) } ?? "")")
		try expect(log.count("cannot") == 0 && log.count("failed") == 0, "\(log.all)")
		withExtendedLifetime(log) {}
	}

	/// Task TSK-502, step 3: the PS5 sizes 960x540 and 640x360 are not multiples of 16, which the
	/// scaler rejects. The renderer copies them into a buffer padded to 960x544 and 640x368 and
	/// crops the output. In the 1080p view: 960x540 at factor 2 gives 1920x1080; 640x360 needs
	/// 3 and gets the largest factor, 2 (1280x720). Prints the median of 30 frames with and
	/// without the copy. The crop check: a white band in the last 8 source rows of 640x360 must
	/// start at view row 1056 (8 * 2 * 1.5 rows from the bottom); a wrong crop moves it up.
	@MainActor
	static func paddedSources() throws {
		try requireSupport()
		let log = SRLogCapture()
		let r = try makeRenderer(log)
		defer { chiaki_mtl_renderer_destroy(r) }
		for (w, h, ow, oh, padded) in [(960, 540, UInt32(1920), UInt32(1080), "960x544 and cropped from 1920x1088"),
			(640, 360, UInt32(1280), UInt32(720), "640x368 and cropped from 1280x736")] {
			let first = try drawUntilApplied(r, log, width: w, height: h)
			try expect(first.applied, "\(w)x\(h): no super resolution: \(log.all)")
			try expect(first.w == ow && first.h == oh, "\(w)x\(h): output \(first.w)x\(first.h)")
			var total: [Double] = [], pad: [Double] = []
			for _ in 0..<30 {
				let d = try draw(r, width: w, height: h)
				try expect(d.applied && d.w == ow && d.h == oh, "\(w)x\(h): \(d)")
				total.append(d.ms)
				pad.append(d.padMs)
			}
			total.sort()
			pad.sort()
			print(String(format: "      super resolution %dx%d (padded) to %ux%u (factor 2, 8 bit): median %.2f ms of 30 "
				+ "frames (min %.2f, max %.2f), of which the padding copy median %.2f ms (max %.2f)", w, h, ow, oh,
				(total[14] + total[15]) / 2, total.first!, total.last!, (pad[14] + pad[15]) / 2, pad.last!))
			try expect(log.count("Metal renderer: super resolution \(w)x\(h) to \(ow)x\(oh) factor 2, 420v "
				+ "(8 bit 4:2:0 video range), padded to \(padded)") == 1, "\(log.all)")
		}

		// The crop: 640x360 with a white band in its last 8 rows
		let n = Int(viewW * viewH)
		let rgba = UnsafeMutablePointer<Float>.allocate(capacity: n * 4)
		defer { rgba.deallocate() }
		let d = try draw(r, width: 640, height: 360, bottomBand: 8, rgba: rgba)
		try expect(d.applied, "band frame: \(d)")
		func rowLuma(_ y: Int) -> Float {
			var sum: Float = 0
			let x0 = Int(viewW) / 4, x1 = Int(viewW) * 3 / 4
			for x in x0..<x1 {
				let p = (y * Int(viewW) + x) * 4
				sum += (rgba[p] + rgba[p + 1] + rgba[p + 2]) / 3
			}
			return sum / Float(x1 - x0)
		}
		let inside = rowLuma(1070), above = rowLuma(1045), top = rowLuma(500)
		print(String(format: "      crop check (640x360, white band in the last 8 rows): view row 1070 %.2f, row 1045 %.2f, "
			+ "row 500 %.2f", inside, above, top))
		try expect(inside > 0.8, "the band is not at the bottom: \(inside)")
		try expect(above < 0.6, "the band starts too high (wrong crop): \(above)")
		try expect(log.count("super resolution off") == 0, "\(log.all)")
		withExtendedLifetime(log) {}
	}

	// MARK: Full scaler measurement (task TSK-502)

	/// Task TSK-502, step 1: the speed of the full scaler (VTSuperResolutionScalerConfiguration) for
	/// live video. For 1920x1080 and 1280x720, every supported factor, input type video, every
	/// quality prioritization, no precomputed flow: prints the supported pixel formats, the
	/// model status, the session start time and the median, min and max time of 60 frames. It
	/// downloads the model if the system needs it (the system does the download). The frames
	/// feed the previous source and output frame, as in a stream.
	@MainActor
	static func measureFullScaler() throws {
		#if targetEnvironment(simulator)
		throw TestSkipped(reason: "the iOS Simulator SDK has no VideoToolbox super resolution")
		#else
		// About 20 s and the result is known (174 ms a frame at 1080p): run it on request only
		guard ProcessInfo.processInfo.environment["CHIAKI_SR_MEASURE_FULL_SCALER"] == "1" else {
			throw TestSkipped(reason: "set CHIAKI_SR_MEASURE_FULL_SCALER=1 to measure the full scaler")
		}
		guard VTSuperResolutionScalerConfiguration.isSupported else {
			throw TestSkipped(reason: "VTSuperResolutionScalerConfiguration is not supported here")
		}
		let factors = VTSuperResolutionScalerConfiguration.supportedScaleFactors
		print("      full scaler: supported factors \(factors), revisions "
			+ "\(Array(VTSuperResolutionScalerConfiguration.supportedRevisions)), default revision "
			+ "\(VTSuperResolutionScalerConfiguration.defaultRevision.rawValue)")
		try expect(!factors.isEmpty, "no supported scale factor")
		let qualities: [VTSuperResolutionScalerConfiguration.QualityPrioritization] = [.normal]
		var measured = 0
		for (w, h) in [(1920, 1080), (1280, 720)] {
			for factor in factors {
				for quality in qualities {
					if try measureFull(width: w, height: h, factor: factor, quality: quality) {
						measured += 1
					}
				}
			}
		}
		try expect(measured > 0, "no configuration could be measured")
		#endif
	}

	#if !targetEnvironment(simulator)
	/// The four-character code of a pixel format.
	static func fourCC(_ v: OSType) -> String {
		let bytes = [24, 16, 8, 0].map { UInt8((v >> $0) & 0xff) }
		return String(decoding: bytes, as: UTF8.self)
	}

	/// Waits until the model of config is ready; downloads it if needed. Returns the text for
	/// the table.
	static func ensureModel(_ config: VTSuperResolutionScalerConfiguration) throws -> String {
		let before = config.configurationModelStatus
		if before == .ready {
			return "ready"
		}
		let t0 = Date()
		if before == .downloadRequired {
			let done = DispatchSemaphore(value: 0)
			nonisolated(unsafe) var failure: Error?
			config.downloadConfigurationModel { error in
				failure = error
				done.signal()
			}
			_ = done.wait(timeout: .now() + 600)
			if let failure, config.configurationModelStatus != .ready {
				throw TestFailure(description: "model download failed: \(failure)")
			}
		}
		// Downloading (here or by another process): wait for ready
		let end = Date().addingTimeInterval(600)
		while config.configurationModelStatus != .ready && Date() < end {
			Thread.sleep(forTimeInterval: 0.2)
		}
		try expect(config.configurationModelStatus == .ready, "model status \(config.configurationModelStatus.rawValue)")
		let status = before == .downloadRequired ? "download required" : "downloading"
		return "\(status), ready after \(Int(Date().timeIntervalSince(t0) * 1000)) ms"
	}

	/// One measurement. Returns false (and prints why) if the configuration does not exist.
	static func measureFull(width: Int, height: Int, factor: Int,
		quality: VTSuperResolutionScalerConfiguration.QualityPrioritization) throws -> Bool {
		let name = "\(width)x\(height) factor \(factor) quality \(quality.rawValue)"
		guard let config = VTSuperResolutionScalerConfiguration(frameWidth: width, frameHeight: height,
			scaleFactor: factor, inputType: .video, usePrecomputedFlow: false, qualityPrioritization: quality,
			revision: VTSuperResolutionScalerConfiguration.defaultRevision) else {
			print("      full scaler \(name): no configuration")
			return false
		}
		let formats = config.__frameSupportedPixelFormats.map { $0.uint32Value }
		let formatText = formats.map { fourCC($0) }.joined(separator: ", ")
		let has420v = formats.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
		let has10Bit = formats.contains(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
		let model = try ensureModel(config)
		guard let format = formats.first else {
			throw TestFailure(description: "\(name): no supported pixel format")
		}
		let dst = config.destinationPixelBufferAttributes
		let outW = (dst[kCVPixelBufferWidthKey as String] as? Int) ?? width * factor
		let outH = (dst[kCVPixelBufferHeightKey as String] as? Int) ?? height * factor
		let outFormat = (dst[kCVPixelBufferPixelFormatTypeKey as String] as? OSType) ?? format

		let processor = VTFrameProcessor()
		var t0 = DispatchTime.now()
		try processor.startSession(configuration: config)
		defer { processor.endSession() }
		let startMs = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6

		func buffer(_ w: Int, _ h: Int, _ f: OSType) throws -> CVPixelBuffer {
			let attributes: [CFString: Any] = [
				kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]() as CFDictionary,
				kCVPixelBufferMetalCompatibilityKey: true,
			]
			var pb: CVPixelBuffer?
			let status = CVPixelBufferCreate(nil, w, h, f, attributes as CFDictionary, &pb)
			guard status == kCVReturnSuccess, let pb else {
				throw TestFailure(description: "CVPixelBufferCreate \(w)x\(h) \(fourCC(f)): \(status)")
			}
			return pb
		}
		let inputs = [try buffer(width, height, format), try buffer(width, height, format)]
		let outputs = [try buffer(outW, outH, outFormat), try buffer(outW, outH, outFormat)]

		var previousIn: VTFrameProcessorFrame?
		var previousOut: VTFrameProcessorFrame?
		var times: [Double] = []
		// 2 warm-up frames, then 60 measured frames
		for k in 0..<62 {
			let pts = CMTime(value: CMTimeValue(k), timescale: 60)
			guard let src = VTFrameProcessorFrame(buffer: inputs[k & 1], presentationTimeStamp: pts),
				let out = VTFrameProcessorFrame(buffer: outputs[k & 1], presentationTimeStamp: pts),
				let params = VTSuperResolutionScalerParameters(sourceFrame: src, previousFrame: previousIn,
					previousOutputFrame: previousOut, opticalFlow: nil,
					submissionMode: k == 0 ? .random : .sequential, destinationFrame: out) else {
				throw TestFailure(description: "\(name): no frame or parameters")
			}
			let done = DispatchSemaphore(value: 0)
			nonisolated(unsafe) var failure: Error?
			t0 = DispatchTime.now()
			processor.process(parameters: params) { _, error in
				failure = error
				done.signal()
			}
			done.wait()
			let ms = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6
			if let failure {
				throw TestFailure(description: "\(name): frame \(k) failed: \(failure)")
			}
			if k >= 2 { times.append(ms) }
			previousIn = src
			previousOut = out
		}
		times.sort()
		let median = (times[29] + times[30]) / 2
		print(String(format: "      full scaler %@ to %dx%d: formats %@ (420v %@, 10 bit %@); model %@; "
			+ "session start %.0f ms; 60 frames median %.1f ms, min %.1f, max %.1f",
			name, outW, outH, formatText, has420v ? "yes" : "no", has10Bit ? "yes" : "no", model, startMs,
			median, times.first!, times.last!))
		return true
	}
	#endif
}
