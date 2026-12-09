// Settings of the Mac relay (Tetsu 1.1.0, Session/RelayProtocol.swift).

import Foundation

extension SettingsStore {
	/// Mac: listen for the iPad on TCP port 9310 (Settings > General). Off by default.
	public var relayServerEnabled: Bool {
		get { readBool("settings.relay_server_enabled", default: false) }
		set { write(newValue, "settings.relay_server_enabled") }
	}

	/// iPad: the address of the Mac relay (for example its Tailscale IP), last used.
	public var relayMacHost: String {
		get { readString("settings.relay_mac_host", default: "") }
		set { write(newValue, "settings.relay_mac_host") }
	}
}
