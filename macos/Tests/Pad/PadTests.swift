// Tests of the iPad app flows: manual hosts, unicast discovery, import, life cycle (docs/ipados/README.md). Task TSK-606 fills this suite.
//
// The code under test is in Sources/Platform/iOS/Hosts, which builds only on iOS. On macOS
// each test throws TestSkipped.

import Foundation
import SwiftUI
import CChiaki
@testable import ChiakiMacCore

enum PadTests {
	static let all: [TestCase] = [
		TestCase("unicast probe list: every manual host, trimmed, no duplicates, sorted") { try probeList() },
		TestCase("registration on iPadOS: unicast addresses only") { try unicastRegistHost() },
		TestCase("Documents import: a good profile imports and its file is deleted") { try documentsImportGood() },
		TestCase("Documents import: a bad file is not imported and stays") { try documentsImportBad() },
		TestCase("background: the stream stops with endStream(sleep: false)") { try backgroundStop() },
	]

	#if os(iOS)
	@MainActor private static func probeList() throws {
		let manual = [
			ManualHost(id: 0, host: "192.168.1.20"),
			ManualHost(id: 1, host: " 192.168.1.10 ", registered: true, registeredMac: Data([1, 2, 3, 4, 5, 6])),
			ManualHost(id: 2, host: "192.168.1.20"),
			ManualHost(id: 3, host: "   "),
			ManualHost(id: 4, host: "ps5.local"),
		]
		try expectEqual(Hosts.unicastProbeAddresses(manual: manual), ["192.168.1.10", "192.168.1.20", "ps5.local"])
		try expectEqual(Hosts.unicastProbeAddresses(manual: []), [])
		try expect(Hosts.unicastPingMs >= 1000, "a probe every few seconds")
	}

	@MainActor private static func unicastRegistHost() throws {
		try expect(Hosts.isUnicastRegistHost("192.168.1.20"))
		try expect(Hosts.isUnicastRegistHost(" ps5.local "))
		try expect(!Hosts.isUnicastRegistHost("255.255.255.255"), "broadcast needs an entitlement")
		try expect(!Hosts.isUnicastRegistHost(""))
		try expect(!Hosts.isUnicastRegistHost("192.168.1.300"))
	}

	/// A new empty folder in the temporary directory; the caller removes it.
	private static func makeDocuments() throws -> URL {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("chiaki-pad-tests-\(UUID().uuidString)",
			isDirectory: true)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}

	/// A profile as the Mac app exports it: one manual host at a test address (RFC 5737).
	nonisolated(unsafe) private static let profile: [String: Any] = [
		"settings.this_profile": "",
		"manual_hosts.size": 1,
		"manual_hosts.1.id": 0,
		"manual_hosts.1.host": "192.0.2.1",
		"manual_hosts.1.registered": false,
		"manual_hosts.1.registered_mac": Data(count: 6),
	]

	@MainActor private static func documentsImportGood() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let documents = try makeDocuments()
		defer { try? FileManager.default.removeItem(at: documents) }
		let file = documents.appendingPathComponent("chiaki-ng-Default.plist")
		try SettingsUI.SettingsTransfer.write(profile, to: file)
		// Not a profile file: the import leaves it alone
		let other = documents.appendingPathComponent("notes.txt")
		try Data("x".utf8).write(to: other)

		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		let outcomes = SettingsUI.PadProfileFiles.importFromDocuments(directory: documents, into: settings)
		try expectEqual(outcomes, [.imported(name: "chiaki-ng-Default.plist", deleted: true)])
		try expect(!FileManager.default.fileExists(atPath: file.path), "the imported file is deleted (it holds keys)")
		try expect(FileManager.default.fileExists(atPath: other.path))
		try expectEqual(settings.manualHosts.map(\.host), ["192.0.2.1"])
		try expectEqual(SettingsUI.PadProfileFiles.message(for: outcomes)?.title, "Profile Imported")
		// Nothing left: a second run imports nothing
		try expectEqual(SettingsUI.PadProfileFiles.importFromDocuments(directory: documents, into: settings), [])
	}

	@MainActor private static func documentsImportBad() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let documents = try makeDocuments()
		defer { try? FileManager.default.removeItem(at: documents) }
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		settings.setManualHost(ManualHost(host: "192.0.2.7"))

		// A property list without profile keys: importProfile would only delete the hosts
		let noKeys = documents.appendingPathComponent("a-other.plist")
		try SettingsUI.SettingsTransfer.write(["other": "x"], to: noKeys)
		// Not a property list
		let broken = documents.appendingPathComponent("b-broken.plist")
		try Data("not a plist".utf8).write(to: broken)

		let outcomes = SettingsUI.PadProfileFiles.importFromDocuments(directory: documents, into: settings)
		try expectEqual(outcomes.count, 2)
		for outcome in outcomes {
			guard case .failed = outcome else { throw TestFailure(description: "expected a failure, got \(outcome)") }
		}
		try expect(FileManager.default.fileExists(atPath: noKeys.path), "a bad file stays")
		try expect(FileManager.default.fileExists(atPath: broken.path), "a bad file stays")
		try expectEqual(settings.manualHosts.map(\.host), ["192.0.2.7"], "the settings are unchanged")
		try expectEqual(SettingsUI.PadProfileFiles.message(for: outcomes)?.title, "Profile Import Failed")
	}

	private final class FakeFeedback: ControllerFeedbackSink, Sendable {
		func rumble(left: UInt8, right: UInt8) {}
		func triggerEffects(_ effects: TriggerEffects) {}
		func haptics(_ samples: UnsafeBufferPointer<Int16>) {}
	}

	@MainActor
	private final class FakeInput: ControllerStateSource {
		var onStateChanged: ((ChiakiControllerState) -> Void)?
		let feedback: ControllerFeedbackSink = FakeFeedback()
		var streamMenuRequested: (() -> Void)?
		func setStreaming(_ streaming: Bool, isPS5: Bool) {}
	}

	@MainActor
	private final class FakeNavigator: AppNavigating {
		var isStreaming: Bool
		var endStreamCalls: [Bool] = []
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		let input: ControllerStateSource = FakeInput()

		init(streaming: Bool) {
			isStreaming = streaming
		}

		func startStream(_ info: StreamConnectInfo) {}
		func endStream(sleep: Bool) {
			endStreamCalls.append(sleep)
			isStreaming = false
		}
		func openSettings() {}
	}

	@MainActor private static func backgroundStop() throws {
		let streaming = FakeNavigator(streaming: true)
		try expect(!Session.stopStreamInBackground(.inactive, navigator: streaming), "inactive does not stop")
		try expect(!Session.stopStreamInBackground(.active, navigator: streaming))
		try expectEqual(streaming.endStreamCalls, [])
		try expect(Session.stopStreamInBackground(.background, navigator: streaming))
		try expectEqual(streaming.endStreamCalls, [false], "endStream(sleep: false)")

		let idle = FakeNavigator(streaming: false)
		try expect(!Session.stopStreamInBackground(.background, navigator: idle))
		try expectEqual(idle.endStreamCalls, [], "no stream, nothing to stop")
	}
	#else
	private static func skip() throws -> Never {
		throw TestSkipped(reason: "the iPad flows (Platform/iOS/Hosts) build only on iOS")
	}
	private static func probeList() throws { try skip() }
	private static func unicastRegistHost() throws { try skip() }
	private static func documentsImportGood() throws { try skip() }
	private static func documentsImportBad() throws { try skip() }
	private static func backgroundStop() throws { try skip() }
	#endif
}
