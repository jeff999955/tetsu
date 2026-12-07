import Foundation
@testable import ChiakiMacCore

/// Tests of TSK-903: the update check. No test uses the network: each check gets a fake fetch.
enum UpdateCheckTests {
	static let all: [TestCase] = [
		TestCase("update: version compare", versionCompare),
		TestCase("update: decode a normal release", decodeNormal),
		TestCase("update: draft and pre-release are ignored", decodeDraftAndPrerelease),
		TestCase("update: html_url outside the Tetsu repository is ignored", decodeWrongURL),
		TestCase("update: newer release sets available; request has the CON-903 header", checkFindsNewer),
		TestCase("update: second check within 24 h does not fetch", onceADay),
		TestCase("update: switch off, no fetch", switchOff),
		TestCase("update: dismissed version is not shown again", dismissedNotShown),
		TestCase("update: fetch error shows nothing", fetchError),
	]

	// MARK: Helpers

	static func releaseJSON(tag: String = "v1.2.0",
		url: String = "https://github.com/jeff999955/tetsu/releases/tag/v1.2.0",
		draft: Bool = false, prerelease: Bool = false) -> Data {
		let object: [String: Any] = ["tag_name": tag, "html_url": url, "draft": draft, "prerelease": prerelease]
		return try! JSONSerialization.data(withJSONObject: object)
	}

	/// A fake fetch: counts calls, keeps the requests, answers at once with `reply`.
	@MainActor
	final class FakeFetch {
		var requests: [URLRequest] = []
		var reply: Result<Data, any Error>

		init(_ reply: Result<Data, any Error>) {
			self.reply = reply
		}

		var fetch: UpdateCheck.Fetch {
			{ request, done in
				self.requests.append(request)
				done(self.reply)
			}
		}
	}

	// MARK: Pure functions

	@MainActor
	static func versionCompare() throws {
		try expect(UpdateCheck.isNewer("v1.0.1", than: "1.0.0"), "patch newer")
		try expect(UpdateCheck.isNewer("1.1.0", than: "1.0.9"), "minor newer")
		try expect(UpdateCheck.isNewer("v2.0.0", than: "1.99.99"), "major newer")
		try expect(UpdateCheck.isNewer("v1.0.10", than: "1.0.9"), "numbers, not text")
		try expect(!UpdateCheck.isNewer("v1.0.0", than: "1.0.0"), "equal")
		try expect(!UpdateCheck.isNewer("1.0.0", than: "1.0.0"), "equal without v")
		try expect(!UpdateCheck.isNewer("v0.9.9", than: "1.0.0"), "older")
		try expect(!UpdateCheck.isNewer("garbage", than: "1.0.0"), "garbage")
		try expect(!UpdateCheck.isNewer("v1.2", than: "1.0.0"), "two numbers")
		try expect(!UpdateCheck.isNewer("v1.2.3.4", than: "1.0.0"), "four numbers")
		try expect(!UpdateCheck.isNewer("", than: "1.0.0"), "empty")
		try expect(!UpdateCheck.isNewer("v2.0.0-beta.1", than: "1.0.0"), "pre-release suffix")
		try expectEqual(UpdateCheck.parseVersion("v1.2.3"), [1, 2, 3])
		try expectEqual(UpdateCheck.parseVersion("1.2.3"), [1, 2, 3])
		try expectEqual(UpdateCheck.parseVersion("1.-2.3"), nil)
	}

	@MainActor
	static func decodeNormal() throws {
		let release = UpdateCheck.decodeLatestRelease(releaseJSON())
		try expectEqual(release?.version, "1.2.0")
		try expectEqual(release?.url.absoluteString, "https://github.com/jeff999955/tetsu/releases/tag/v1.2.0")
		try expectEqual(UpdateCheck.decodeLatestRelease(Data("not json".utf8)), nil)
		try expectEqual(UpdateCheck.decodeLatestRelease(releaseJSON(tag: "latest")), nil)
	}

	@MainActor
	static func decodeDraftAndPrerelease() throws {
		try expectEqual(UpdateCheck.decodeLatestRelease(releaseJSON(draft: true)), nil)
		try expectEqual(UpdateCheck.decodeLatestRelease(releaseJSON(prerelease: true)), nil)
	}

	@MainActor
	static func decodeWrongURL() throws {
		try expectEqual(UpdateCheck.decodeLatestRelease(releaseJSON(url: "https://example.com/jeff999955/tetsu/")), nil)
		try expectEqual(UpdateCheck.decodeLatestRelease(releaseJSON(url: "https://github.com/someone/tetsu/releases")), nil)
		try expectEqual(UpdateCheck.decodeLatestRelease(releaseJSON(url: "http://github.com/jeff999955/tetsu/releases")), nil)
		try expectEqual(UpdateCheck.decodeLatestRelease(releaseJSON(url: "https://github.com/jeff999955/tetsu-evil/")), nil)
	}

	// MARK: The check

	@MainActor
	static func checkFindsNewer() throws {
		try CoreTests.withScratchStore { store in
			let fake = FakeFetch(.success(releaseJSON()))
			let check = UpdateCheck(fetch: fake.fetch, currentVersion: "1.0.0", now: { Date(timeIntervalSince1970: 1_000_000) })
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 1)
			let request = try unwrap(fake.requests.first)
			try expectEqual(request.url, UpdateCheck.latestReleaseURL)
			try expectEqual(request.httpMethod, "GET")
			try expectEqual(request.value(forHTTPHeaderField: "User-Agent"), "Tetsu/\(LibInfo.appVersion)")
			try expectEqual(request.timeoutInterval, 10)
			try expectEqual(check.available?.version, "1.2.0")
			try expectEqual(SettingsValue.double(store.rawValue(UpdateCheck.lastCheckKey)), 1_000_000)

			// Not newer than this build: nothing shows
			let same = UpdateCheck(fetch: FakeFetch(.success(releaseJSON(tag: "v1.0.0"))).fetch, currentVersion: "1.0.0",
				now: { Date(timeIntervalSince1970: 3_000_000) })
			same.checkIfDue(store: store)
			try expectEqual(same.available, nil)
		}
	}

	@MainActor
	static func onceADay() throws {
		try CoreTests.withScratchStore { store in
			let fake = FakeFetch(.success(releaseJSON()))
			var time: TimeInterval = 1_000_000
			let check = UpdateCheck(fetch: fake.fetch, currentVersion: "1.0.0", now: { Date(timeIntervalSince1970: time) })
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 1)
			time += 23 * 3600
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 1, "second check within 24 h")
			// A new app start (a new model) within 24 h does not fetch either
			let restarted = UpdateCheck(fetch: fake.fetch, currentVersion: "1.0.0", now: { Date(timeIntervalSince1970: time) })
			restarted.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 1, "new model within 24 h")
			time += 3600
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 2, "24 h later")
		}
	}

	@MainActor
	static func switchOff() throws {
		try CoreTests.withScratchStore { store in
			try expect(UpdateCheck.isEnabled(store), "on by default (DEC-901)")
			UpdateCheck.setEnabled(false, store)
			try expect(!UpdateCheck.isEnabled(store), "switch off")
			let fake = FakeFetch(.success(releaseJSON()))
			let check = UpdateCheck(fetch: fake.fetch, currentVersion: "1.0.0")
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 0)
			try expectEqual(check.available, nil)
			// QSettings string form
			store.setRawValue("false", UpdateCheck.enabledKey)
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 0)
		}
	}

	@MainActor
	static func dismissedNotShown() throws {
		try CoreTests.withScratchStore { store in
			var time: TimeInterval = 1_000_000
			let fake = FakeFetch(.success(releaseJSON()))
			let check = UpdateCheck(fetch: fake.fetch, currentVersion: "1.0.0", now: { Date(timeIntervalSince1970: time) })
			check.checkIfDue(store: store)
			try expectEqual(check.available?.version, "1.2.0")
			check.dismiss(store: store)
			try expectEqual(check.available, nil)
			try expectEqual(SettingsValue.string(store.rawValue(UpdateCheck.dismissedVersionKey)), "1.2.0")

			// The next day the same version comes back: not shown
			time += 25 * 3600
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 2)
			try expectEqual(check.available, nil)

			// A newer version than the dismissed one shows
			time += 25 * 3600
			fake.reply = .success(releaseJSON(tag: "v1.3.0", url: "https://github.com/jeff999955/tetsu/releases/tag/v1.3.0"))
			check.checkIfDue(store: store)
			try expectEqual(check.available?.version, "1.3.0")
		}
	}

	@MainActor
	static func fetchError() throws {
		try CoreTests.withScratchStore { store in
			let fake = FakeFetch(.failure(URLError(.timedOut)))
			let check = UpdateCheck(fetch: fake.fetch, currentVersion: "1.0.0")
			check.checkIfDue(store: store)
			try expectEqual(fake.requests.count, 1)
			try expectEqual(check.available, nil)
		}
	}

	static func unwrap<T>(_ value: T?, file: StaticString = #fileID, line: UInt = #line) throws -> T {
		guard let value else { throw TestFailure(description: "\(file):\(line): value is nil") }
		return value
	}
}
