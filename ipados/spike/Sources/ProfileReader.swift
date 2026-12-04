// Reads a profile exported by the Mac app (Settings > Config > Export) from the app's
// Documents folder. docs/ipados/S-spike.md, step 5.
//
// The file is a property list with the Mac app's flat setting keys, for example
// `registered_hosts.1.rp_key` (macos/Sources/SettingsUI/ConfigTab.swift, SettingsTransfer).
// The reader never logs a key: only the nickname, the MAC and the address.

import Foundation

struct SpikeHost: Sendable {
	var nickname: String
	var mac: Data
	var address: String
	/// Where the address came from, for the log.
	var addressSource: String
	var isPS5: Bool
	/// `rp_regist_key`, 16 bytes.
	var registKey: Data
	/// `rp_key` (`morning`), 16 bytes.
	var morning: Data
}

enum ProfileError: Error, CustomStringConvertible {
	case noProfile(folder: String)
	case unreadable(file: String, reason: String)
	case noPS5Host(file: String)
	case noAddress(nickname: String)

	var description: String {
		switch self {
		case .noProfile(let folder):
			"no profile: copy the .plist exported by the Mac app (Settings > Config > Export) into \(folder) with Finder"
		case .unreadable(let file, let reason):
			"cannot read \(file): \(reason)"
		case .noPS5Host(let file):
			"\(file) has no registered PS5 host"
		case .noAddress(let nickname):
			"no address for \(nickname): the profile has no manual host for it. "
				+ "Put the PS5's IP address in a file host.txt in Documents."
		}
	}
}

enum ProfileReader {
	/// `CHIAKI_TARGET_PS5_UNKNOWN` (lib/include/chiaki/common.h): targets from here up are PS5.
	static let ps5TargetMinimum = 1_000_000

	static var documents: URL {
		FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
	}

	/// The first `.plist` in Documents (by name), its first registered PS5 host, and that
	/// host's address: the manual host registered to its MAC, or the first line of host.txt.
	static func load() throws -> (file: String, host: SpikeHost) {
		let folder = documents
		let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
		guard let name = names.filter({ $0.lowercased().hasSuffix(".plist") }).sorted().first else {
			throw ProfileError.noProfile(folder: "the ChiakiSpike Documents folder")
		}
		let url = folder.appendingPathComponent(name)
		let values: [String: Any]
		do {
			let data = try Data(contentsOf: url)
			guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
				throw ProfileError.unreadable(file: name, reason: "not a dictionary")
			}
			values = dict
		} catch let error as ProfileError {
			throw error
		} catch {
			throw ProfileError.unreadable(file: name, reason: error.localizedDescription)
		}

		guard var host = firstPS5Host(values) else { throw ProfileError.noPS5Host(file: name) }
		if let address = manualAddress(values, mac: host.mac) {
			host.address = address
			host.addressSource = "manual host in the profile"
		} else if let address = hostFile() {
			host.address = address
			host.addressSource = "host.txt"
		} else {
			throw ProfileError.noAddress(nickname: host.nickname)
		}
		return (name, host)
	}

	/// The fields of `name.i.*`, without the prefix, for i in 1...`name.size`.
	static func array(_ values: [String: Any], _ name: String) -> [[String: Any]] {
		let size = int(values["\(name).size"]) ?? 0
		guard size > 0 else { return [] }
		return (1...size).map { i in
			let prefix = "\(name).\(i)."
			var fields: [String: Any] = [:]
			for (key, value) in values where key.hasPrefix(prefix) {
				fields[String(key.dropFirst(prefix.count))] = value
			}
			return fields
		}
	}

	static func firstPS5Host(_ values: [String: Any]) -> SpikeHost? {
		for f in array(values, "registered_hosts") {
			guard let target = int(f["target"]), target >= ps5TargetMinimum,
				let registKey = data(f["rp_regist_key"]), let morning = data(f["rp_key"]) else { continue }
			return SpikeHost(nickname: string(f["server_nickname"]) ?? "PS5", mac: data(f["server_mac"]) ?? Data(),
				address: "", addressSource: "", isPS5: true, registKey: registKey, morning: morning)
		}
		return nil
	}

	static func manualAddress(_ values: [String: Any], mac: Data) -> String? {
		for f in array(values, "manual_hosts") {
			guard bool(f["registered"]) == true, data(f["registered_mac"]) == mac,
				let host = string(f["host"]), !host.isEmpty else { continue }
			return host
		}
		return nil
	}

	static func hostFile() -> String? {
		let url = documents.appendingPathComponent("host.txt")
		guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
		let line = text.split(whereSeparator: \.isNewline).first.map {
			$0.trimmingCharacters(in: .whitespaces)
		}
		return (line?.isEmpty ?? true) ? nil : line
	}

	// The value forms of macos/Sources/Core/SettingsStore.swift (SettingsValue)

	static func int(_ v: Any?) -> Int? {
		switch v {
		case let n as NSNumber: n.intValue
		case let s as String: Int(s.trimmingCharacters(in: .whitespaces))
		default: nil
		}
	}

	static func bool(_ v: Any?) -> Bool? {
		switch v {
		case let b as Bool: b
		case let n as NSNumber: n.boolValue
		case let s as String: ["true", "1", "yes"].contains(s.lowercased())
		default: nil
		}
	}

	static func string(_ v: Any?) -> String? {
		switch v {
		case let s as String: s
		case let n as NSNumber: n.stringValue
		default: nil
		}
	}

	/// `Data`, or the `@ByteArray(...)` string of the old Qt app (Latin-1).
	static func data(_ v: Any?) -> Data? {
		switch v {
		case let d as Data: return d
		case let s as String:
			guard s.hasPrefix("@ByteArray("), s.hasSuffix(")") else { return nil }
			return String(s.dropFirst("@ByteArray(".count).dropLast()).data(using: .isoLatin1)
		default: return nil
		}
	}
}
