// Yes/no dialogs. Port of ConfirmDialog.qml. RemindDialog.qml (Steam shortcut) is dropped (DEC-214).

#if os(macOS)
import AppKit
#endif
import SwiftUI

extension Hosts {
	/// A yes/no question before an action (ConfirmDialog.qml).
	struct Confirm: Identifiable {
		let id = UUID()
		var title: String
		var text: String
		var action: @MainActor () -> Void
		/// Runs on "No", if set (`rejectCallback`).
		var rejectAction: (@MainActor () -> Void)?
	}

	/// "Are you sure you want to quit?" (MainView.qml, Escape key).
	static func quitConfirm() -> Confirm {
		Confirm(title: "Quit", text: "Are you sure you want to quit?") {
			#if os(macOS)
			NSApp.terminate(nil)
			#endif
		}
	}
}

extension View {
	/// Shows `confirm` as an alert with "Yes" (Return) and "No" (Escape).
	func hostsConfirmDialog(_ confirm: Binding<Hosts.Confirm?>) -> some View {
		alert(confirm.wrappedValue?.title ?? "",
			isPresented: Binding(get: { confirm.wrappedValue != nil }, set: { if !$0 { confirm.wrappedValue = nil } }),
			presenting: confirm.wrappedValue) { c in
			Button("Yes") { c.action() }
				.keyboardShortcut(.defaultAction)
			Button("No", role: .cancel) { c.rejectAction?() }
		} message: { c in
			Text(c.text)
		}
	}
}
