// The life cycle of a stream on iPadOS (docs/ipados/README.md, risk RSK-604) and the quit dialog.
//
// - iPadOS suspends an app in the background. The stream stops cleanly when the scene goes
//   to the background; nothing reconnects by itself. The owner reconnects from the list.
// - The screen stays awake while a stream runs.
// - "Session has quit" (`Session.QuitAlert`) shows as a dialog on the host list: at `.quit`
//   the stream screen is already gone.

import Observation
import SwiftUI
import UIKit

extension Session {
	/// Stops the stream when the scene goes to the background. `.inactive` (Control Center,
	/// the app switcher) does not stop it. Returns true if it stopped a stream.
	@MainActor
	@discardableResult
	static func stopStreamInBackground(_ phase: ScenePhase, navigator: any AppNavigating) -> Bool {
		guard phase == .background, navigator.isStreaming else { return false }
		AppLog.app.info("ChiakiPad went to the background: the stream stops")
		navigator.endStream(sleep: false)
		return true
	}

	/// Keeps the screen on while a stream runs.
	@MainActor
	static func keepScreenAwake(_ on: Bool) {
		UIApplication.shared.isIdleTimerDisabled = on
	}

	/// The pending "Session has quit" text for the dialog of the host list.
	@Observable
	@MainActor
	final class QuitDialogState {
		static let shared = QuitDialogState()

		var message: String?
	}
}
