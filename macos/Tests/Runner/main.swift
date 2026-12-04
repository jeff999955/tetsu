// chiaki-macos-tests: runs every test area and prints "N of N macOS tests passed".
// Exits non-zero if a test fails.
//
// Usage: chiaki-macos-tests [fixtures-folder]
// Without an argument, the fixtures come from macos/Tests/Fixtures of the source tree.

import Foundation

let areas: [(name: String, tests: [TestCase])] = [
	("Core", CoreTests.all),
	("Core", MetalSettingsTests.all),
	("Session", SessionTests.all),
	("Session", VideoPathTests.all),
	("Input", InputTests.all),
	("Hosts", HostsTests.all),
	("SettingsUI", SettingsUITests.all),
]

let (passed, total) = MainActor.assumeIsolated { () -> (Int, Int) in
	var passed = 0
	var total = 0
	for area in areas {
		for test in area.tests {
			total += 1
			do {
				try test.run()
				passed += 1
				print("ok    \(area.name): \(test.name)")
			} catch {
				print("FAIL  \(area.name): \(test.name): \(error)")
			}
		}
	}
	return (passed, total)
}

print("\(passed) of \(total) macOS tests passed")
exit(passed == total ? 0 : 1)
