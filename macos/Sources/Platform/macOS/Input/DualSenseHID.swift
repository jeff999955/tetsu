// DualSense output over IOKit HID (task TSK-610, decision DEC-607): the 47-byte effect of
// `Input.DualSenseEffect` in a USB or Bluetooth output report. GameController keeps the
// input; this file opens the same device shared (not seized) and only writes reports.
//
// The report framing follows SDL's SDL_hidapi_ps5.c
// (HIDAPI_DriverPS5_InternalSendJoystickEffect and the firmware read in
// HIDAPI_DriverPS5_IsSupportedDevice). SDL: Copyright (C) 1997-2026 Sam Lantinga, zlib
// licence: "This software is provided 'as-is' ... Altered source versions must be plainly
// marked as such". This is an altered Swift port.
//
// macOS only (docs/ipados/README.md, CON-604).

import Foundation
import GameController
import IOKit
import IOKit.hid

extension Input {
	// MARK: - Report framing (pure, tested)

	enum DualSenseHIDReport {
		static let sonyVendorID = 0x054C
		static let dualSenseProductID = 0x0CE6
		static let dualSenseEdgeProductID = 0x0DF2

		static let usbReportID: UInt8 = 0x02
		static let usbReportSize = 48
		static let bluetoothReportID: UInt8 = 0x31
		static let bluetoothReportSize = 78
		/// SDL's "magic value": the output tag.
		static let bluetoothTag: UInt8 = 0x10
		/// The HIDP header byte of a Bluetooth output report. The CRC covers it.
		static let bluetoothHIDPHeader: UInt8 = 0xA2
		static let firmwareFeatureReportID: UInt8 = 0x20

		/// The USB output report: report ID 0x02, then the effect.
		static func usb(_ effect: [UInt8]) -> [UInt8] {
			var data = [UInt8](repeating: 0, count: usbReportSize)
			data[0] = usbReportID
			for i in 0..<min(effect.count, usbReportSize - 1) { data[1 + i] = effect[i] }
			return data
		}

		/// The Bluetooth output report: report ID 0x31, the sequence (high nibble), the tag,
		/// the effect, then the CRC-32 of the HIDP header and bytes 0...73 (little endian).
		/// SDL always sends sequence 0; the Linux driver counts 0...15.
		static func bluetooth(_ effect: [UInt8], sequence: UInt8) -> [UInt8] {
			var data = [UInt8](repeating: 0, count: bluetoothReportSize)
			data[0] = bluetoothReportID
			data[1] = (sequence & 0x0F) << 4
			data[2] = bluetoothTag
			for i in 0..<min(effect.count, bluetoothReportSize - 3 - 4) { data[3 + i] = effect[i] }
			let crc = crc32(data[0..<(bluetoothReportSize - 4)], seed: crc32([bluetoothHIDPHeader]))
			for i in 0..<4 {
				data[bluetoothReportSize - 4 + i] = UInt8(truncatingIfNeeded: crc >> (8 * UInt32(i)))
			}
			return data
		}

		/// zlib's CRC-32 (the one SDL_crc32 computes). `seed` is the CRC of the bytes before.
		static func crc32<C: Collection>(_ bytes: C, seed: UInt32 = 0) -> UInt32 where C.Element == UInt8 {
			var crc = ~seed
			for b in bytes {
				crc = crcTable[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
			}
			return ~crc
		}

		private static let crcTable: [UInt32] = (0..<256).map { n in
			var c = UInt32(n)
			for _ in 0..<8 {
				c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1
			}
			return c
		}

		/// The firmware version in feature report 0x20 (bytes 44 and 45), or 0 if too short.
		/// SDL treats 0 as new firmware.
		static func firmware(fromFeatureReport data: [UInt8]) -> UInt16 {
			data.count >= 46 ? UInt16(data[44]) | UInt16(data[45]) << 8 : 0
		}
	}

	// MARK: - Device match (pure, tested)

	/// A DualSense HID device as IOKit lists it.
	struct DualSenseHIDCandidate: Equatable {
		var productID: Int
		var locationID: Int
		var transport: String
	}

	enum DualSenseHIDMatch {
		/// The candidate for the controller at `index` among the connected GameController
		/// DualSenses of the same kind (Edge or not), in GameController's order. One
		/// candidate of the kind: it. As many candidates as controllers: the one at the same
		/// position in location ID order. Else nil (the caller uses GameController).
		static func match(isEdge: Bool, index: Int, controllersOfKind: Int,
			candidates: [DualSenseHIDCandidate]) -> DualSenseHIDCandidate? {
			let product = isEdge ? DualSenseHIDReport.dualSenseEdgeProductID : DualSenseHIDReport.dualSenseProductID
			let ofKind = candidates.filter { $0.productID == product }.sorted { $0.locationID < $1.locationID }
			if ofKind.count == 1 { return ofKind[0] }
			if ofKind.count == controllersOfKind, index >= 0, index < ofKind.count { return ofKind[index] }
			return nil
		}

		/// True if GameController calls the controller a DualSense Edge.
		@MainActor
		static func isEdge(_ controller: GCController) -> Bool {
			controller.productCategory.localizedCaseInsensitiveContains("edge")
		}
	}

	// MARK: - Device

	/// One DualSense opened through IOKit HID for output. Main actor only.
	@MainActor
	final class DualSenseHIDDevice {
		let candidate: DualSenseHIDCandidate
		/// From feature report 0x20; 0 if it could not be read.
		let firmware: UInt16
		var isBluetooth: Bool { candidate.transport.localizedCaseInsensitiveContains("bluetooth") }
		var isEdge: Bool { candidate.productID == DualSenseHIDReport.dualSenseEdgeProductID }

		private let manager: IOHIDManager
		private let device: IOHIDDevice
		private var isOpen = true

		private init(manager: IOHIDManager, device: IOHIDDevice, candidate: DualSenseHIDCandidate, firmware: UInt16) {
			self.manager = manager
			self.device = device
			self.candidate = candidate
			self.firmware = firmware
		}

		/// Why `open` gave no device.
		enum OpenFailure: Error, CustomStringConvertible {
			case notFound(candidates: Int)
			case open(IOReturn)

			var description: String {
				switch self {
				case .notFound(let n): "no matching HID device (\(n) DualSense HID devices)"
				case .open(let r): String(format: "IOHIDDeviceOpen failed, IOReturn 0x%08x", UInt32(bitPattern: r))
				}
			}
		}

		/// Finds and opens (shared) the HID device of a GameController DualSense.
		static func open(for controller: GCController) -> Result<DualSenseHIDDevice, OpenFailure> {
			let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
			let matches = [DualSenseHIDReport.dualSenseProductID, DualSenseHIDReport.dualSenseEdgeProductID].map {
				[kIOHIDVendorIDKey: DualSenseHIDReport.sonyVendorID, kIOHIDProductIDKey: $0] as CFDictionary
			}
			IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
			// As the probe: open the manager (shared), then the device
			_ = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
			let devices = Array((IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? [])
			let listed = devices.map { (device: $0, candidate: candidate(of: $0)) }
			let edge = DualSenseHIDMatch.isEdge(controller)
			let sameKind = GCController.controllers().filter {
				$0.extendedGamepad is GCDualSenseGamepad && DualSenseHIDMatch.isEdge($0) == edge
			}
			let index = sameKind.firstIndex { $0 === controller } ?? 0
			guard let chosen = DualSenseHIDMatch.match(isEdge: edge, index: index, controllersOfKind: sameKind.count,
				candidates: listed.map(\.candidate)),
				let device = listed.first(where: { $0.candidate == chosen })?.device else {
				return .failure(.notFound(candidates: listed.count))
			}
			let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
			guard result == kIOReturnSuccess else { return .failure(.open(result)) }
			return .success(DualSenseHIDDevice(manager: manager, device: device, candidate: chosen,
				firmware: readFirmware(device)))
		}

		private static func candidate(of device: IOHIDDevice) -> DualSenseHIDCandidate {
			func property(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
			return DualSenseHIDCandidate(productID: property(kIOHIDProductIDKey) as? Int ?? 0,
				locationID: property(kIOHIDLocationIDKey) as? Int ?? 0,
				transport: property(kIOHIDTransportKey) as? String ?? "")
		}

		private static func readFirmware(_ device: IOHIDDevice) -> UInt16 {
			var data = [UInt8](repeating: 0, count: 64)
			data[0] = DualSenseHIDReport.firmwareFeatureReportID
			var length = data.count
			let result = data.withUnsafeMutableBufferPointer {
				IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(DualSenseHIDReport.firmwareFeatureReportID),
					$0.baseAddress!, &length)
			}
			guard result == kIOReturnSuccess else { return 0 }
			return DualSenseHIDReport.firmware(fromFeatureReport: Array(data.prefix(length)))
		}

		/// Sends one 47-byte effect (`Input.DualSenseEffect`). Returns the IOReturn.
		@discardableResult
		func send(_ effect: [UInt8]) -> IOReturn {
			guard isOpen else { return kIOReturnNotOpen }
			let report: [UInt8]
			if isBluetooth {
				// Sequence 0 always, as SDL (the path that works on this Mac today)
				report = DualSenseHIDReport.bluetooth(effect, sequence: 0)
			} else {
				report = DualSenseHIDReport.usb(effect)
			}
			return report.withUnsafeBufferPointer {
				IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]), $0.baseAddress!, report.count)
			}
		}

		/// Closes the device. The owner calls it when the controller goes away.
		func close() {
			guard isOpen else { return }
			isOpen = false
			IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
			IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
		}
	}
}
