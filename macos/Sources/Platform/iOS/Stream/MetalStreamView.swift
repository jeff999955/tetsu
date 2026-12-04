// Task K's stub of the iOS video surface (docs/ipados/README.md, C4). Task V replaces it with
// a UIView with a CAMetalLayer and the renderer on it, with the same initializer as the macOS
// view (Platform/macOS/Session/MetalStreamView.swift), so the shared `StreamRootView` uses it.
//
// iOS only.

import SwiftUI
import CChiaki
import CChiakiMetalRender

extension Session {
	/// The stream surface for SwiftUI on iOS. The stub shows black and logs "not implemented".
	struct MetalStreamView: View {
		let slot: RendererSlot
		let input: any ControllerStateSource
		let metalParams: ChiakiMtlRenderParams
		let mode: DisplayMode
		let hideCursor: Bool
		let fullscreenDoubleClick: Bool
		let startFullscreen: Bool

		var body: some View {
			Color.black
				.onAppear {
					AppLog.app.error("MetalStreamView (iOS): not implemented")
					FileHandle.standardError.write(Data("[ChiakiPad] [E] MetalStreamView: not implemented\n".utf8))
				}
		}
	}
}
