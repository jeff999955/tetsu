// The minimal test framework of chiaki-macos-tests. No XCTest: the runner is a plain
// executable that CMake builds.
//
// A test area lists its tests as `static let all: [TestCase]`. A test throws on failure;
// use the expect functions below.

struct TestCase: Sendable {
	let name: String
	let run: @MainActor @Sendable () throws -> Void

	init(_ name: String, _ run: @escaping @MainActor @Sendable () throws -> Void) {
		self.name = name
		self.run = run
	}
}

struct TestFailure: Error, CustomStringConvertible {
	let description: String
}

/// Thrown by a test that cannot run on this platform (for example an AppKit or IOKit test in
/// the iOS Simulator; docs/ipados/README.md, CON-609). The runner counts it as skipped, not as
/// run.
struct TestSkipped: Error {
	let reason: String
}

func expect(_ condition: Bool, _ message: @autoclosure () -> String = "", file: StaticString = #fileID, line: UInt = #line) throws {
	if !condition {
		throw TestFailure(description: "\(file):\(line): expectation failed. \(message())")
	}
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: @autoclosure () -> String = "", file: StaticString = #fileID, line: UInt = #line) throws {
	if actual != expected {
		throw TestFailure(description: "\(file):\(line): got \(actual), expected \(expected). \(message())")
	}
}
