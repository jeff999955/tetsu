import SwiftUI
import ChiakiMacCore

/// Root navigation of the iPad app: the host list when idle, the stream while a stream runs.
/// Task K's stub; task H fills it.
struct PadRootView: View {
	let model: PadAppModel

	var body: some View {
		if model.isStreaming {
			StreamRootView()
		} else {
			HostsRootView()
		}
	}
}
