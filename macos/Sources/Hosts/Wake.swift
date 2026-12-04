// Wake a console from standby and start the stream when it is ready. Port of
// QmlBackend::wakeUpHost (:871), the wakeup timers and updateDiscoveryHosts (:1747).

import Foundation
import Observation
import SwiftUI

extension Hosts {
	/// `WAKEUP_WAIT_SECONDS`: the longest wait for the console after a wakeup.
	static let wakeupWaitSeconds: Double = 25
	/// `WAKEUP_RESEND_MS`: a wakeup is one UDP packet, so it is sent again this often.
	static let wakeupResendSeconds: Double = 1

	/// A stream that waits for its console to wake up.
	struct PendingWake: Equatable {
		var host: String
		var nickname: String
		var registered: RegisteredHost
		var timedOut = false
	}

	/// True if `host` is the console that `wake` waits for and it is ready.
	static func isWakeTargetReady(_ host: DiscoveredHost, wake: PendingWake) -> Bool {
		host.address == wake.host
			&& host.isPS5 == wake.registered.isPS5
			&& host.mac == wake.registered.serverMac
			&& host.name == wake.nickname
			&& host.state == .ready
	}
}

extension Hosts.Model {
	/// Wakes the console of `item` and starts the stream when discovery reports it ready.
	/// Resends the wakeup every second and gives up after 25 s.
	func connectAfterWake(_ item: Hosts.Item, registered: RegisteredHost) {
		guard sendWakeup(item) else { return }
		pendingWake = Hosts.PendingWake(host: item.entry.address, nickname: item.entry.name, registered: registered)
		wakeTask?.cancel()
		wakeTask = Task { @MainActor [weak self] in
			let start = Date()
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(Hosts.wakeupResendSeconds))
				guard let self, !Task.isCancelled, let wake = self.pendingWake, !wake.timedOut else { return }
				if Date().timeIntervalSince(start) >= Hosts.wakeupWaitSeconds {
					self.wakeTimedOut()
					return
				}
				do {
					try self.discovery.sendWakeup(host: wake.host, registKey: wake.registered.rpRegistKey, ps5: wake.registered.isPS5)
				} catch {
					AppLog.app.warning("Failed to resend Wakeup packet: \(String(describing: error), privacy: .public)")
				}
			}
		}
		checkPendingWake()
	}

	/// Starts the stream if the console that the wake waits for is ready.
	func checkPendingWake() {
		guard let wake = pendingWake, !wake.timedOut else { return }
		guard discovery.hosts.contains(where: { Hosts.isWakeTargetReady($0, wake: wake) }) else { return }
		wakeTask?.cancel()
		wakeTask = nil
		pendingWake = nil
		startStream(host: wake.host, registered: wake.registered)
	}

	/// AutoConnectView.qml `onWakeupStartFailed`: show the timeout, then go back to the list.
	private func wakeTimedOut() {
		pendingWake?.timedOut = true
		wakeTask = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .seconds(2))
			guard let self, !Task.isCancelled else { return }
			self.pendingWake = nil
			self.wakeTask = nil
		}
	}

	/// Stops the wait for a console (`QmlBackend::stopAutoConnect`, wake part).
	func cancelWake() {
		wakeTask?.cancel()
		wakeTask = nil
		pendingWake = nil
	}
}

extension Hosts {
	/// "Waiting for console..." with cancel (AutoConnectView.qml). Shown during a wake wait and
	/// during auto-connect.
	struct WaitingView: View {
		let text: String
		let onCancel: () -> Void

		@State private var allowClose = false
		@State private var cancelling = false

		var body: some View {
			ZStack {
				Color.black
				VStack(spacing: 28) {
					Text(cancelling ? "Cancelling connection..." : text)
						.font(.title2)
						.foregroundStyle(.white)
						.opacity(allowClose ? 1 : 0)
					ProgressView()
						.controlSize(.large)
						.tint(.white)
					Text("Press escape or right-click to cancel connection")
						.foregroundStyle(.white.opacity(0.7))
						.opacity(allowClose && !cancelling ? 1 : 0)
					Button("Cancel") { cancel() }
						.keyboardShortcut(.cancelAction)
						.opacity(allowClose && !cancelling ? 1 : 0)
				}
			}
			.contentShape(Rectangle())
			.onTapGesture(count: 1) {}
			.contextMenu { Button("Cancel connection") { cancel() } }
			.animation(.easeInOut(duration: 0.25), value: allowClose)
			.task {
				try? await Task.sleep(for: .seconds(1.5))
				allowClose = true
			}
		}

		private func cancel() {
			guard allowClose, !cancelling else { return }
			cancelling = true
			Task { @MainActor in
				try? await Task.sleep(for: .seconds(2))
				onCancel()
			}
		}
	}
}
