// Sleep and wake of the Mac (gui/src/macWakeSleep.cpp and QmlBackend::goToSleep /
// resumeFromSleep): stop the stream when the Mac sleeps, start it again on wake.

import AppKit
import Foundation

extension Session {
	/// Watches `NSWorkspace.willSleepNotification` and `didWakeNotification`. They arrive on
	/// the workspace notification center only, not the default center.
	@MainActor
	final class SleepWakeObserver {
		private var tokens: [NSObjectProtocol] = []

		init(willSleep: @escaping @MainActor () -> Void, didWake: @escaping @MainActor () -> Void) {
			let center = NSWorkspace.shared.notificationCenter
			tokens.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
				MainActor.assumeIsolated { willSleep() }
			})
			tokens.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
				MainActor.assumeIsolated { didWake() }
			})
		}

		isolated deinit {
			let center = NSWorkspace.shared.notificationCenter
			for token in tokens {
				center.removeObserver(token)
			}
		}
	}
}

extension Session.StreamSession {
	/// `QmlBackend::goToSleep`: put the console to sleep if `suspendAction` says so, stop the
	/// stream and remember to resume it.
	func macWillSleep() {
		guard isRunning else { return }
		AppLog.app.info("About to sleep")
		stop(sleep: settings.suspendAction == .sleep)
		resumeAfterWake = true
	}

	/// `QmlBackend::resumeFromSleep`: start the stream again with the same connect info.
	func macDidWake() {
		guard resumeAfterWake else { return }
		resumeAfterWake = false
		guard let info = lastInfo, !isRunning else { return }
		AppLog.app.info("Resuming session...")
		do {
			try start(info)
		} catch {
			AppLog.app.error("Stream resume failed: \(String(describing: error), privacy: .public)")
		}
	}
}
