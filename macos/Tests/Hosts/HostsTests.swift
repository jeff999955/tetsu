// Tests of task TSK-205. The runner calls HostsTests.all.
// No test starts discovery or uses the network.

#if os(macOS)
import AppKit
#endif
import Foundation
import SwiftUI
import CChiaki
@testable import ChiakiMacCore

@MainActor
enum HostsTests {
	static let all: [TestCase] = [
		TestCase("merge: a discovered and registered host shows once, with both states", mergeDiscoveredRegistered),
		TestCase("merge: hidden hosts and unregistered manual hosts", mergeHiddenAndManual),
		TestCase("merge: one line per pairing, discovered or not, with the status", mergeOneLinePerPairing),
		TestCase("Remove Address on a paired line keeps the pairing", removeAddressKeepsPairing),
		TestCase("hidden hosts: a registered host is unhidden, a name is updated", hiddenHostsUpdate),
		TestCase("account ID: user_id 1234567890123456789 gives FYHpffQQIhE=", accountIdFromUserId),
		TestCase("account ID: Base64 must decode to exactly 8 bytes", accountIdDecode),
		TestCase("redirect: good URL gives the code, wrong prefix and missing code fail", redirectCheck),
		TestCase("login URL: client ID, redirect URI and a 48-character device ID", loginURL),
		TestCase("manual host address check", manualAddressCheck),
		TestCase("wake credential from the regist key", wakeCredential),
		TestCase("local network banner: a send error shows it only if no console answers in the wait", localNetworkGrace),
		TestCase("broadcast addresses: 169.254.0.0/16 is link-local", linkLocalBroadcast),
		TestCase("registered host from lib/ keeps all bytes", registeredHostConversion),
		TestCase("manual host is saved and read back", manualHostPersists),
		TestCase("auto-connect finds the discovered host by MAC", autoConnectTarget),
		TestCase("manual host sheet: Return adds the full typed address (TSK-211 step 1)", manualHostSheetKeepsAddress),
	]

	static let mac = Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55])

	static func registered(mac: Data = mac, name: String = "PS5-123") -> RegisteredHost {
		RegisteredHost(target: CHIAKI_TARGET_PS5_1, serverNickname: name, serverMac: mac,
			rpRegistKey: Data("1a2b3c4d".utf8) + Data(count: 8), rpKey: Data(repeating: 7, count: 16))
	}

	static func discovered(mac: String = "001122334455", address: String = "192.168.1.20", state: HostEntry.State = .ready,
		name: String = "PS5-123") -> Hosts.DiscoveredHost {
		Hosts.DiscoveredHost(state: state, isPS5: true, address: address, name: name, hostId: mac,
			runningAppTitleId: "PPSA01234", runningAppName: "Game")
	}

	static func mergeDiscoveredRegistered() throws {
		let manual = ManualHost(id: 3, host: "192.168.1.20", registered: true, registeredMac: mac)
		let items = Hosts.merge(discovered: [discovered()], manual: [manual], registered: [registered()], hidden: [])
		let shown = items.filter(\.display)
		try expectEqual(shown.count, 1, "one line for the host")
		let item = shown[0]
		try expect(item.isDiscovered && item.isManual, "discovered + manual")
		try expectEqual(item.originText, "discovered + manual")
		try expectEqual(item.entry.state, .ready)
		try expect(item.isRegistered, "registered")
		try expectEqual(item.entry.registered?.serverNickname, "PS5-123")
		try expectEqual(item.manualHost?.id, 3)
		try expectEqual(item.id, "001122334455")
		try expectEqual(item.statusText, "ready · discovered")
		try expectEqual(items.count, 1, "the linked manual host has no line of its own")
	}

	static func mergeHiddenAndManual() throws {
		let otherMac = Data([1, 2, 3, 4, 5, 6])
		let hidden = [HiddenHost(serverMac: otherMac, serverNickname: "Old"), HiddenHost(serverMac: mac, serverNickname: "PS5-123")]
		let items = Hosts.merge(
			discovered: [discovered(mac: "010203040506", address: "192.168.1.30", name: "PS4"), discovered()],
			manual: [ManualHost(id: 0, host: "ps5.example")], registered: [registered()], hidden: hidden)
		try expectEqual(items.count, 3)
		try expect(items[0].display && items[0].isRegistered, "the paired console comes first and is never hidden")
		try expect(!items[1].display && !items[1].isRegistered, "a hidden unpaired console is not displayed")
		try expectEqual(items[2].entry.name, "ps5.example")
		try expectEqual(items[2].entry.state, .unknown)
		try expect(items[2].display && !items[2].isRegistered, "an unregistered manual host shows")
		try expectEqual(items[2].originText, "manual")
	}

	/// One line per pairing, whether discovery finds the console or not.
	static func mergeOneLinePerPairing() throws {
		let otherMac = Data([1, 2, 3, 4, 5, 6])
		let regs = [registered(), registered(mac: otherMac, name: "PS5-Away")]
		// Not discovered, no address: the line still shows
		var items = Hosts.merge(discovered: [], manual: [], registered: regs, hidden: [])
		try expectEqual(items.map(\.id), ["001122334455", "010203040506"])
		try expect(items.allSatisfy { $0.display && !$0.isDiscovered }, "both shown, not discovered")
		try expectEqual(items[1].entry.name, "PS5-Away")
		try expectEqual(items[1].entry.address, "")
		try expectEqual(items[1].statusText, "not discovered")
		try expectEqual(items[1].originText, "paired")
		try expect(!Hosts.canWake(items[1]), "no address: no wake")
		// The last address that discovery saw
		items = Hosts.merge(discovered: [], manual: [], registered: regs, hidden: [], lastSeen: [otherMac: "192.168.1.31"])
		try expectEqual(items[1].entry.address, "192.168.1.31")
		try expect(Hosts.canWake(items[1]), "an address: wake")
		// One console seen at two addresses, with two manual hosts: still one line, the manual address wins
		let manual = [ManualHost(id: 1, host: "100.64.0.5", registered: true, registeredMac: mac),
			ManualHost(id: 2, host: "192.168.1.20", registered: true, registeredMac: mac)]
		items = Hosts.merge(discovered: [discovered(address: "192.168.1.99"), discovered(address: "192.168.1.20", state: .standby)],
			manual: manual, registered: [registered()], hidden: [])
		try expectEqual(items.count, 1)
		try expectEqual(items[0].entry.address, "192.168.1.20")
		try expectEqual(items[0].statusText, "standby · discovered")
		try expectEqual(items[0].manualHosts.map(\.id), [1, 2])
		// A manual host of a deleted pairing shows as an unpaired line
		items = Hosts.merge(discovered: [], manual: manual, registered: [], hidden: [])
		try expectEqual(items.map(\.id), ["manual-1", "manual-2"])
		try expect(items.allSatisfy { !$0.isRegistered })
	}

	/// "Remove Address" on a paired line removes all its manual hosts; the pairing stays.
	static func removeAddressKeepsPairing() throws {
		TestEnvironment.clearScratchSuite()
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		settings.registeredHosts = [registered()]
		settings.manualHosts = [ManualHost(id: 1, host: "100.64.0.5", registered: true, registeredMac: mac),
			ManualHost(id: 2, host: "ps4.example")]
		let model = Hosts.Model(settings: settings)
		let paired = try unwrap(model.items.first { $0.isRegistered })
		try expect(model.removeAction(paired) == .delete)
		model.delete(paired)
		try expectEqual(settings.manualHosts.map(\.id), [2])
		try expectEqual(settings.registeredHosts.count, 1)
		try expect(model.items.contains { $0.id == "001122334455" }, "the paired line stays")
		TestEnvironment.clearScratchSuite()
	}

	static func hiddenHostsUpdate() throws {
		let otherMac = Data([1, 2, 3, 4, 5, 6])
		let hidden = [HiddenHost(serverMac: otherMac, serverNickname: "Old"), HiddenHost(serverMac: mac, serverNickname: "PS5-123")]
		let result = Hosts.updatedHiddenHosts(
			discovered: [discovered(mac: "010203040506", name: "New"), discovered()], registered: [registered()], hidden: hidden)
		try expectEqual(result, [HiddenHost(serverMac: otherMac, serverNickname: "New")])
		try expect(Hosts.updatedHiddenHosts(discovered: [], registered: [], hidden: hidden) == nil, "no change gives nil")
	}

	static func accountIdFromUserId() throws {
		try expectEqual(Hosts.PSNAuth.accountId(fromUserId: "1234567890123456789"), "FYHpffQQIhE=")
		try expect(Hosts.PSNAuth.accountId(fromUserId: "abc") == nil)
	}

	static func accountIdDecode() throws {
		try expectEqual(Hosts.decodeAccountId("FYHpffQQIhE=")?.count, 8)
		try expect(Hosts.decodeAccountId("FYHpffQQIg==") == nil, "7 bytes")
		try expect(Hosts.decodeAccountId("not base64") == nil)
	}

	static func redirectCheck() throws {
		let good = "https://remoteplay.dl.playstation.net/remoteplay/redirect?code=AbC123&cid=x"
		try expectEqual(Hosts.PSNAuth.code(fromRedirect: good), .success("AbC123"))
		try expectEqual(Hosts.PSNAuth.code(fromRedirect: "https://example.com/redirect?code=AbC123"), .failure(.wrongPrefix))
		try expectEqual(Hosts.PSNAuth.code(fromRedirect: "https://remoteplay.dl.playstation.net/remoteplay/redirect?error=x"),
			.failure(.missingCode))
		try expectEqual(Hosts.PSNAuth.RedirectError.missingCode.description, "Redirect URL invalid")
	}

	static func loginURL() throws {
		let url = Hosts.PSNAuth.loginURL()
		let components = try unwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
		try expectEqual(components.host, "auth.api.sonyentertainmentnetwork.com")
		let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
		try expectEqual(query["client_id"], "ba495a24-818c-472b-b12d-ff231c1b5745")
		try expectEqual(query["redirect_uri"], "https://remoteplay.dl.playstation.net/remoteplay/redirect")
		try expectEqual(query["scope"], Hosts.PSNAuth.scope)
		let duid = query["duid"] ?? ""
		try expectEqual(duid.count, 48)
		try expect(duid.hasPrefix("0000000700410080"), "duid prefix")
		try expect(duid.allSatisfy { "0123456789abcdef".contains($0) }, "lowercase hex")
		try expect(url.absoluteString.contains("scope=psn:clientapp%20referenceDataService"), "spaces are %20")
		try expect(Hosts.PSNAuth.generateDeviceUid() != Hosts.PSNAuth.generateDeviceUid(), "a new device ID each time")
	}

	static func manualAddressCheck() throws {
		for good in ["192.168.1.20", " 10.0.0.1 ", "fd00::20", "fe80::1%en0", "::1", "ps5.local", "my-ps5", "PS5.home.arpa."] {
			try expect(Hosts.isValidManualAddress(good), "accepts \(good)")
		}
		for bad in ["", "   ", "192.168.1.300", "1.2.3", "-ps5", "ps5-.local", "ps 5", "ps5..local", "fd00::zz", "http://ps5"] {
			try expect(!Hosts.isValidManualAddress(bad), "rejects \(bad)")
		}
	}

	static func wakeCredential() throws {
		try expectEqual(Hosts.wakeCredential(fromRegistKey: Data("1a2b3c4d".utf8) + Data(count: 8)), 0x1a2b3c4d)
		try expect(Hosts.wakeCredential(fromRegistKey: Data("123456789".utf8)) == nil, "more than 8 characters")
		try expect(Hosts.wakeCredential(fromRegistKey: Data("zz".utf8)) == nil, "not hex")
		try expect(Hosts.wakeCredential(fromRegistKey: Data(count: 16)) == nil, "empty")
	}

	static func localNetworkGrace() throws {
		typealias D = Hosts.DiscoveryService
		let grace = D.localNetworkGraceSeconds
		try expect(D.isLocalNetworkError("Discovery failed to send: Host is down"), "Host is down")
		try expect(D.isLocalNetworkError("Discovery failed to send: No route to host"), "No route to host")
		try expect(D.shouldShowLocalNetworkProblem(secondsSinceError: grace, active: true, consoleAnswered: false),
			"no answer after the wait")
		try expect(!D.shouldShowLocalNetworkProblem(secondsSinceError: grace, active: true, consoleAnswered: true),
			"a console answered")
		try expect(!D.shouldShowLocalNetworkProblem(secondsSinceError: grace - 1, active: true, consoleAnswered: false),
			"still waiting")
		try expect(!D.shouldShowLocalNetworkProblem(secondsSinceError: grace, active: false, consoleAnswered: false),
			"discovery is off")
	}

	static func linkLocalBroadcast() throws {
		func address(_ text: String) -> in_addr_t { inet_addr(text) }
		try expect(Hosts.DiscoveryService.isLinkLocal(address("169.254.255.255")), "169.254.255.255")
		try expect(!Hosts.DiscoveryService.isLinkLocal(address("192.168.50.255")), "192.168.50.255")
		try expect(!Hosts.DiscoveryService.isLinkLocal(address("169.253.255.255")), "169.253.255.255")
	}

	static func registeredHostConversion() throws {
		var h = ChiakiRegisteredHost()
		h.target = CHIAKI_TARGET_PS5_1
		let nickname = String(repeating: "N", count: 32) // fills server_nickname[0x20], no NUL
		withUnsafeMutableBytes(of: &h.server_nickname) { $0.copyBytes(from: Array(nickname.utf8)) }
		withUnsafeMutableBytes(of: &h.server_mac) { $0.copyBytes(from: [1, 2, 3, 4, 5, 6]) }
		withUnsafeMutableBytes(of: &h.rp_regist_key) { $0.copyBytes(from: Array("abcdef01".utf8)) }
		withUnsafeMutableBytes(of: &h.rp_key) { $0.copyBytes(from: [UInt8](repeating: 9, count: 16)) }
		h.console_pin = 1234
		let r = Hosts.registeredHost(from: h)
		try expectEqual(r.serverNickname.count, 32, "bounded at the array size")
		try expectEqual(r.serverMac, Data([1, 2, 3, 4, 5, 6]))
		try expectEqual(r.rpRegistKey.count, 16, "all 16 bytes of rp_regist_key")
		try expectEqual(r.rpKey, Data(repeating: 9, count: 16))
		try expectEqual(r.consolePin, "1234")
		try expect(r.isPS5)
	}

	static func manualHostPersists() throws {
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		settings.registeredHosts = [registered()]
		let model = Hosts.Model(settings: settings)
		model.addManualHost(address: "192.168.1.40", registeredIndex: 5) // "Register on first Connection"
		model.addManualHost(address: "fd00::40", registeredIndex: 0)
		let reread = SettingsStore(suiteName: TestEnvironment.scratchSuite).manualHosts
		try expectEqual(reread.count, 2)
		try expectEqual(reread[0].host, "192.168.1.40")
		try expect(!reread[0].registered)
		try expectEqual(reread[1].host, "fd00::40")
		try expect(reread[1].registered && reread[1].registeredMac == mac, "linked to the registration")
		try expect(reread[0].id != reread[1].id, "own IDs")
		let unpaired = try unwrap(Hosts.merge(discovered: [], manual: reread, registered: [registered()], hidden: [])
			.first { !$0.isRegistered })
		model.delete(unpaired)
		try expectEqual(settings.manualHosts.map(\.host), ["fd00::40"])
	}

	static func autoConnectTarget() throws {
		let items = Hosts.merge(discovered: [discovered()], manual: [ManualHost(id: 0, host: "192.168.1.20")],
			registered: [registered()], hidden: [])
		try expectEqual(Hosts.autoConnectTarget(items, mac: mac)?.id, "001122334455")
		try expect(Hosts.autoConnectTarget(items, mac: Data()) == nil)
	}

	static func unwrap<T>(_ value: T?, file: StaticString = #fileID, line: UInt = #line) throws -> T {
		guard let value else { throw TestFailure(description: "\(file):\(line): unexpected nil") }
		return value
	}

	/// TSK-211 step 1: the owner typed 192.168.50.63 and pressed Return; the host list showed
	/// 192.168.50.6. The "Add" button becomes enabled at the first valid prefix
	/// (192.168.50.6), and the Return shortcut kept the action of that body run. This test
	/// types into the real sheet, one character per run-loop turn, then presses Return.
	/// The window is borderless and off screen, and the app never activates.
	static func manualHostSheetKeepsAddress() throws {
		#if os(macOS)
		TestEnvironment.clearScratchSuite()
		defer { TestEnvironment.clearScratchSuite() }
		let settings = SettingsStore(suiteName: TestEnvironment.scratchSuite)
		let model = Hosts.Model(settings: settings)

		let app = NSApplication.shared
		app.setActivationPolicy(.prohibited)
		let window = OffscreenKeyWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 640, height: 240),
			styleMask: [.borderless], backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		defer { window.orderOut(nil) }
		window.contentView = NSHostingView(rootView: Hosts.ManualHostView(model: model))
		window.makeKey()
		spinRunLoop()

		let field = try firstEditableTextField(in: try unwrap(window.contentView, "content view"))
		try expect(window.makeFirstResponder(field), "the host field takes the focus")
		spinRunLoop()
		let editor = try unwrap(window.firstResponder as? NSTextView, "field editor")
		for character in "192.168.50.63" {
			editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
			spinRunLoop()
		}
		let returnKey = try unwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
			windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
			isARepeat: false, keyCode: 36), "Return event")
		try expect(window.performKeyEquivalent(with: returnKey), "Return presses the default button")
		spinRunLoop()
		spinRunLoop()
		try expectEqual(settings.manualHosts.map(\.host), ["192.168.50.63"])
		#else
		throw TestSkipped(reason: "an AppKit window and NSEvent (macOS only)")
		#endif
	}

	#if os(macOS)
	private final class OffscreenKeyWindow: NSWindow {
		override var canBecomeKey: Bool { true }
	}

	private static func spinRunLoop() {
		RunLoop.main.run(until: Date().addingTimeInterval(0.05))
	}

	private static func unwrap<T>(_ value: T?, _ what: String) throws -> T {
		guard let value else { throw TestFailure(description: "missing: \(what)") }
		return value
	}

	private static func firstEditableTextField(in view: NSView) throws -> NSTextField {
		func find(_ v: NSView) -> NSTextField? {
			if let field = v as? NSTextField, field.isEditable { return field }
			for sub in v.subviews {
				if let field = find(sub) { return field }
			}
			return nil
		}
		return try unwrap(find(view), "editable text field")
	}
	#endif
}
