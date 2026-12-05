import Foundation

// Helpers for the callback pattern of contract CON-206:
// 1. Pass `CallbackBox.userPointer(box)` as the `user` pointer of a lib/ callback.
// 2. In the @convention(c) callback, get the box back with `CallbackBox.object(user, as:)` and
//    copy the data into a Sendable value.
// 3. Send the value to the main actor in order with `CallbackBox.toMain { ... }`.
//
// Exception: video frames, audio samples and haptics samples never go to the main actor.

public enum CallbackBox {
	/// An unretained pointer to `object` for the C `user` argument. The caller keeps
	/// `object` alive for as long as lib/ can call back.
	public static func userPointer<T: AnyObject>(_ object: T) -> UnsafeMutableRawPointer {
		Unmanaged.passUnretained(object).toOpaque()
	}

	/// The object behind a `user` pointer from `userPointer(_:)`.
	public static func object<T: AnyObject>(_ user: UnsafeMutableRawPointer?, as type: T.Type = T.self) -> T? {
		guard let user else { return nil }
		return Unmanaged<T>.fromOpaque(user).takeUnretainedValue()
	}

	/// Runs `body` on the main actor, in the order of the calls.
	/// Uses `DispatchQueue.main.async`, not `Task { @MainActor in }`: separate tasks do not
	/// keep the order of events.
	public static func toMain(_ body: @escaping @MainActor @Sendable () -> Void) {
		DispatchQueue.main.async {
			MainActor.assumeIsolated {
				body()
			}
		}
	}
}

extension Unmanaged {
	/// `Unmanaged.passUnretained(object).toOpaque()`, the user pointer of contract CON-206.
	public static func userPointer(_ object: Instance) -> UnsafeMutableRawPointer {
		passUnretained(object).toOpaque()
	}

	/// The object behind a user pointer, unretained.
	public static func object(fromUser user: UnsafeMutableRawPointer) -> Instance {
		fromOpaque(user).takeUnretainedValue()
	}
}
