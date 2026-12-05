import CChiaki

/// Facts about the linked lib/ (C). The idle screen shows them to prove that Swift links lib/.
public enum LibInfo {
	/// CHIAKI_VERSION of the build, for example "1.10.1".
	public static let version: String = CHIAKI_VERSION

	/// TETSU_VERSION of the build: the version of the app Tetsu, for example "1.0.0" (CON-703).
	/// The bundle version keys hold the same value.
	public static let appVersion: String = TETSU_VERSION

	/// chiaki_error_string(CHIAKI_ERR_SUCCESS): a real call into lib/.
	public static var successString: String {
		String(cString: chiaki_error_string(CHIAKI_ERR_SUCCESS))
	}

	/// `chiaki_lib_init()`. Call it once before any other lib/ call.
	@discardableResult
	public static func initialize() -> Bool {
		let err = chiaki_lib_init()
		if err != CHIAKI_ERR_SUCCESS {
			AppLog.app.error("chiaki_lib_init failed: \(String(cString: chiaki_error_string(err)), privacy: .public)")
			return false
		}
		return true
	}
}
