// How the video fills the stream view, shared by the stream views of macOS and iOS
// (Platform/macOS/Session/MetalStreamView.swift, Platform/iOS/Stream/).

import CChiaki
import CChiakiMetalRender

extension Session {
	/// How the video fills the view (`ChiakiWindow.VideoMode`).
	enum DisplayMode: Sendable, Equatable, CaseIterable {
		case normal, zoom, stretch

		var renderMode: ChiakiRenderMode {
			switch self {
			case .normal: CHIAKI_RENDER_MODE_NORMAL
			case .zoom: CHIAKI_RENDER_MODE_ZOOM
			case .stretch: CHIAKI_RENDER_MODE_STRETCH
			}
		}

		var title: String {
			switch self {
			case .normal: "Normal"
			case .zoom: "Zoom"
			case .stretch: "Stretch"
			}
		}
	}

	/// True if the stream view hides the cursor: the `hideCursor` setting is on and the stream
	/// menu is closed. The menu needs the cursor for its controls (DEC-217, TSK-211 step 3).
	static func hidesCursor(setting hideCursor: Bool, menuOpen: Bool) -> Bool {
		hideCursor && !menuOpen
	}
}
