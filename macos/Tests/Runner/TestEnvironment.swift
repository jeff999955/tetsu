import Foundation

/// Shared facts for all test areas.
enum TestEnvironment {
	/// The fixtures folder: the first argument, or macos/Tests/Fixtures next to this file.
	static var fixturesURL: URL {
		let args = CommandLine.arguments
		if args.count > 1 {
			return URL(fileURLWithPath: args[1], isDirectory: true)
		}
		return URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // Runner
			.deletingLastPathComponent() // Tests
			.appendingPathComponent("Fixtures", isDirectory: true)
	}

	/// The only settings domain the tests write. Tests clear it before and after use.
	/// Never a com.chiaki.Chiaki* domain and never com.chiaki.ChiakiMac.
	///
	/// cfprefsd serves one domain per name for the whole user, and wave 1 agents run the tests
	/// in parallel worktrees. So the name ends with the worktree folder name, for example
	/// com.chiaki.ChiakiMac.unit-tests.chiaki-ng-wsH.
	static let scratchSuite: String = {
		let worktree = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent() // Runner
			.deletingLastPathComponent() // Tests
			.deletingLastPathComponent() // macos
			.deletingLastPathComponent() // the worktree
			.lastPathComponent
		let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
		let name = String(worktree.map { allowed.contains($0) ? $0 : "-" })
		return "com.chiaki.ChiakiMac.unit-tests." + (name.isEmpty ? "default" : name)
	}()

	/// A second scratch domain: the stand-in for ChiakiMac's domain in the tests of
	/// `copyPreviousDomain()` (DEC-706). Never the real com.chiaki.ChiakiMac.
	static let scratchPreviousSuite: String = scratchSuite + ".previous"

	static func clearScratchPreviousSuite() {
		UserDefaults.standard.removePersistentDomain(forName: scratchPreviousSuite)
	}

	static func clearScratchSuite() {
		UserDefaults.standard.removePersistentDomain(forName: scratchSuite)
		UserDefaults(suiteName: scratchSuite)?.removePersistentDomain(forName: scratchSuite)
	}
}
