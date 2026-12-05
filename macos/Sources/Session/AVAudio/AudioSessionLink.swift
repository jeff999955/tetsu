// The app's audio session while a stream runs (docs/ipados/TSK-605-avaudio.md, step 2).
// Shared folder: on iOS it drives `AVAudioSession`; on macOS (no audio session) `acquire`
// only returns true.
//
// The sound out and the microphone share one session. The first `acquire` sets the category
// and activates the session; the last `release` deactivates it. Interruptions (a call, Siri)
// and route changes (headphones in or out) pause the engines of the clients and start them
// again.

import AVFoundation
import Foundation

extension Session {
	/// The reference-counted audio session of the AVAudioEngine backends.
	final class AudioSessionLink: @unchecked Sendable {
		static let shared = AudioSessionLink()

		/// One user of the session: `AVAudioOutput` or `AVAudioMicrophoneCapture`.
		private struct Client {
			let pause: @Sendable () -> Void
			let resume: @Sendable () -> Void
		}

		// Guarded by `lock`
		private let lock = NSLock()
		private var clients: [ObjectIdentifier: Client] = [:]
		private var observers: [any NSObjectProtocol] = []

		/// Activates the session for `owner`. `pause` runs when an interruption begins and
		/// before a route change; `resume` runs when it ends and after a route change, on any
		/// thread. Returns false (after one log line) if the session cannot be activated.
		func acquire(_ owner: AnyObject, pause: @escaping @Sendable () -> Void, resume: @escaping @Sendable () -> Void) -> Bool {
			lock.withLock {
				let id = ObjectIdentifier(owner)
				#if os(iOS)
				if clients.isEmpty {
					guard activate() else { return false }
				}
				#endif
				clients[id] = Client(pause: pause, resume: resume)
				return true
			}
		}

		/// Ends the use of `owner`. The last user deactivates the session. Safe to call more
		/// than once.
		func release(_ owner: AnyObject) {
			lock.withLock {
				guard clients.removeValue(forKey: ObjectIdentifier(owner)) != nil, clients.isEmpty else { return }
				#if os(iOS)
				deactivate()
				#endif
			}
		}

		private var currentClients: [Client] {
			lock.withLock { Array(clients.values) }
		}

		#if os(iOS)
		/// Under `lock`.
		private func activate() -> Bool {
			let session = AVAudioSession.sharedInstance()
			do {
				try session.setCategory(.playAndRecord, mode: .default,
					options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker])
				try session.setActive(true)
			} catch {
				AppLog.app.error("Audio session: failed to activate: \(error.localizedDescription, privacy: .public)")
				return false
			}
			let center = NotificationCenter.default
			observers = [
				// iOS 27 replaces the interruption notification with these two
				center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: session, queue: nil) { [weak self] _ in
					self?.interruptionBegan()
				},
				center.addObserver(forName: AVAudioSession.resumptionRecommendationNotification, object: session, queue: nil) { [weak self] note in
					let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
					self?.interruptionEnded(recommended: context?.recommendation == .shouldResume)
				},
				center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) { [weak self] note in
					self?.routeChange(note.userInfo)
				},
			]
			AppLog.app.info("Audio session active: play and record, route \(Self.routeDescription(session), privacy: .public)")
			return true
		}

		/// Under `lock`.
		private func deactivate() {
			for observer in observers {
				NotificationCenter.default.removeObserver(observer)
			}
			observers = []
			do {
				try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
				AppLog.app.info("Audio session inactive")
			} catch {
				AppLog.app.error("Audio session: failed to deactivate: \(error.localizedDescription, privacy: .public)")
			}
		}

		/// The system deactivated the session (a call, Siri): pause the engines.
		private func interruptionBegan() {
			AppLog.app.info("Audio session interrupted")
			for client in currentClients { client.pause() }
		}

		/// The interruption ended. A stream is live, so the engines start again even when the
		/// system does not recommend it.
		private func interruptionEnded(recommended: Bool) {
			do {
				try AVAudioSession.sharedInstance().setActive(true)
			} catch {
				AppLog.app.error("Audio session: failed to activate after an interruption: \(error.localizedDescription, privacy: .public)")
				return
			}
			AppLog.app.info("Audio session interruption ended (resume recommended: \(recommended))")
			for client in currentClients { client.resume() }
		}

		private func routeChange(_ info: [AnyHashable: Any]?) {
			guard let raw = info?[AVAudioSessionRouteChangeReasonKey] as? UInt,
				let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
			// Only a device change: a category change comes from `activate` itself
			guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
			AppLog.app.info("Audio route changed: \(Self.routeDescription(AVAudioSession.sharedInstance()), privacy: .public)")
			let clients = currentClients
			for client in clients { client.pause() }
			for client in clients { client.resume() }
		}

		private static func routeDescription(_ session: AVAudioSession) -> String {
			let route = session.currentRoute
			let outputs = route.outputs.map(\.portName).joined(separator: ", ")
			let inputs = route.inputs.map(\.portName).joined(separator: ", ")
			return "out [\(outputs)] in [\(inputs)]"
		}
		#endif
	}
}
