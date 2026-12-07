// The update check (docs/release-fixes, TSK-903): at launch, at most once a day, ask GitHub for
// the latest release of Tetsu. If it is newer than this build, the console list shows a banner
// with a link to the release page. Nothing is downloaded (CON-903).

import Foundation
import Observation

/// A release of Tetsu on GitHub that the banner can show.
struct UpdateRelease: Equatable, Sendable {
	/// The version without the "v" prefix, for example "1.2.3".
	let version: String
	/// The release page (`html_url`). It always starts with `UpdateCheck.releasePagePrefix`.
	let url: URL
}

/// The update check model. The view starts it with `checkIfDue(store:)` and shows `available`.
@Observable
@MainActor
final class UpdateCheck {
	// MARK: Settings keys (CON-902)

	/// Bool, default true (DEC-901). Settings > Config has the switch.
	nonisolated static let enabledKey = "settings.check_for_updates"
	/// String: the version the user hid with "Later" (DEC-902).
	nonisolated static let dismissedVersionKey = "settings.update_dismissed_version"
	/// Double: seconds since 1970 of the last check.
	nonisolated static let lastCheckKey = "settings.update_last_check"

	// MARK: Update source (CON-903)

	nonisolated static let latestReleaseURL = URL(string: "https://api.github.com/repos/jeff999955/tetsu/releases/latest")!
	nonisolated static let releasePagePrefix = "https://github.com/jeff999955/tetsu/"
	nonisolated static let minimumInterval: TimeInterval = 24 * 60 * 60
	nonisolated static let timeout: TimeInterval = 10

	/// One GET. The fetch calls `done` once, on the main actor.
	typealias Fetch = @MainActor (URLRequest, @escaping @MainActor @Sendable (Result<Data, any Error>) -> Void) -> Void

	/// The newer release to show, or nil.
	private(set) var available: UpdateRelease?

	@ObservationIgnored private let fetch: Fetch
	@ObservationIgnored private let currentVersion: String
	@ObservationIgnored private let now: () -> Date

	init(fetch: @escaping Fetch = UpdateCheck.urlSessionFetch,
		currentVersion: String = LibInfo.appVersion,
		now: @escaping () -> Date = Date.init) {
		self.fetch = fetch
		self.currentVersion = currentVersion
		self.now = now
	}

	/// The instance of the app. The console list comes back after each stream; this keeps
	/// `available` across that.
	static let shared = UpdateCheck()

	// MARK: Check

	/// The switch of Settings > Config (default true).
	static func isEnabled(_ store: SettingsStore) -> Bool {
		SettingsValue.bool(store.rawValue(enabledKey)) ?? true
	}

	static func setEnabled(_ enabled: Bool, _ store: SettingsStore) {
		store.setRawValue(enabled, enabledKey)
	}

	/// Asks GitHub for the latest release if the switch is on and the last check is 24 h old
	/// or more. Any error: one log line, no banner.
	func checkIfDue(store: SettingsStore) {
		guard Self.isEnabled(store) else { return }
		let time = now().timeIntervalSince1970
		if let last = SettingsValue.double(store.rawValue(Self.lastCheckKey)),
			time - last < Self.minimumInterval, time >= last {
			return
		}
		// Written before the request, so a failed check does not run again at each launch
		store.setRawValue(time, Self.lastCheckKey)

		var request = URLRequest(url: Self.latestReleaseURL, cachePolicy: .reloadIgnoringLocalCacheData,
			timeoutInterval: Self.timeout)
		request.httpMethod = "GET"
		request.setValue("Tetsu/\(LibInfo.appVersion)", forHTTPHeaderField: "User-Agent")
		fetch(request) { [weak self] result in
			self?.handle(result, store: store)
		}
	}

	private func handle(_ result: Result<Data, any Error>, store: SettingsStore) {
		switch result {
		case .failure(let error):
			AppLog.app.error("Update check failed: \(error.localizedDescription, privacy: .public)")
		case .success(let data):
			guard let release = Self.decodeLatestRelease(data) else {
				AppLog.app.error("Update check: the reply has no usable release")
				return
			}
			guard Self.isNewer(release.version, than: currentVersion) else { return }
			if let dismissed = SettingsValue.string(store.rawValue(Self.dismissedVersionKey)),
				Self.parseVersion(dismissed) == Self.parseVersion(release.version) {
				return
			}
			available = release
		}
	}

	/// "Later": hides this version for good (DEC-902).
	func dismiss(store: SettingsStore) {
		guard let available else { return }
		store.setRawValue(available.version, Self.dismissedVersionKey)
		self.available = nil
	}

	// MARK: Pure functions

	/// "1.2.3" or "v1.2.3" as three integers. Anything else, a pre-release suffix included, is nil.
	nonisolated static func parseVersion(_ text: String) -> [Int]? {
		var s = Substring(text)
		if s.first == "v" || s.first == "V" { s = s.dropFirst() }
		let parts = s.split(separator: ".", omittingEmptySubsequences: false)
		guard parts.count == 3 else { return nil }
		var numbers: [Int] = []
		for part in parts {
			guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
			numbers.append(n)
		}
		return numbers
	}

	/// True if `tag` is a newer version than `current`. A tag that does not parse is not newer.
	nonisolated static func isNewer(_ tag: String, than current: String) -> Bool {
		guard let new = parseVersion(tag), let old = parseVersion(current) else { return false }
		return old.lexicographicallyPrecedes(new)
	}

	/// The release in the JSON of `GET /repos/…/releases/latest`. Nil for a draft, a
	/// pre-release, a bad tag or a `html_url` outside the Tetsu repository.
	nonisolated static func decodeLatestRelease(_ data: Data) -> UpdateRelease? {
		guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let tag = object["tag_name"] as? String,
			let page = object["html_url"] as? String else { return nil }
		if (object["draft"] as? Bool) == true || (object["prerelease"] as? Bool) == true { return nil }
		guard page.hasPrefix(releasePagePrefix), let url = URL(string: page),
			let numbers = parseVersion(tag) else { return nil }
		return UpdateRelease(version: numbers.map(String.init).joined(separator: "."), url: url)
	}

	// MARK: Network

	/// The real fetch: an ephemeral URLSession. Only `checkIfDue` calls it.
	static let urlSessionFetch: Fetch = { request, done in
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = timeout
		configuration.timeoutIntervalForResource = timeout
		let session = URLSession(configuration: configuration)
		let task = session.dataTask(with: request) { data, response, error in
			let result: Result<Data, any Error>
			if let error {
				result = .failure(error)
			} else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
				result = .failure(URLError(.badServerResponse, userInfo: [
					NSLocalizedDescriptionKey: "HTTP status \(http.statusCode)",
				]))
			} else {
				result = .success(data ?? Data())
			}
			Task { @MainActor in done(result) }
		}
		task.resume()
		session.finishTasksAndInvalidate()
	}
}
