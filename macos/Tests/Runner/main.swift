// chiaki-macos-tests: runs every test area and prints "N of N macOS tests passed" (on macOS)
// or "N of N iPadOS tests passed" (in the iOS Simulator; docs/ipados/README.md, CON-609).
// A test that throws TestSkipped is not counted; the runner lists it and prints the number
// of skipped tests. Exits non-zero if a test fails.
//
// Usage: chiaki-macos-tests [fixtures-folder]
// Without an argument, the fixtures come from macos/Tests/Fixtures of the source tree.
// In the Simulator: xcrun simctl spawn <device> <path>/chiaki-macos-tests <fixtures-folder>

import Foundation

let areas: [(name: String, tests: [TestCase])] = [
	("Core", CoreTests.all),
	("Core", MetalSettingsTests.all),
	("Core", DomainCopyTests.all),
	("Core", UpdateCheckTests.all),
	("Core", KeyMappingPersistTests.all),
	("Session", SessionTests.all),
	("Session", VideoPathTests.all),
	("Input", InputTests.all),
	("Hosts", HostsTests.all),
	("SettingsUI", SettingsUITests.all),
	("Stream", StreamViewTests.all),
	("Input", GameControllerTests.all),
	("Session", AVAudioTests.all),
	("Pad", PadTests.all),
]

#if os(macOS)
let platformName = "macOS"
#else
let platformName = "iPadOS"
#endif

let (passed, total, skipped) = MainActor.assumeIsolated { () -> (Int, Int, Int) in
	var passed = 0
	var total = 0
	var skipped = 0
	for area in areas {
		for test in area.tests {
			do {
				try test.run()
				total += 1
				passed += 1
				print("ok    \(area.name): \(test.name)")
			} catch let skip as TestSkipped {
				skipped += 1
				print("skip  \(area.name): \(test.name): \(skip.reason)")
			} catch {
				total += 1
				print("FAIL  \(area.name): \(test.name): \(error)")
			}
		}
	}
	return (passed, total, skipped)
}

print("\(passed) of \(total) \(platformName) tests passed")
if skipped > 0 {
	print("\(skipped) tests skipped on \(platformName)")
}
exit(passed == total ? 0 : 1)
