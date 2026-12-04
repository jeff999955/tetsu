// ChiakiSpike.app: proof that lib/ and the VideoToolbox decoder receive frames on the iPad.
// docs/ipados/S-spike.md, step 5. No UI design: one text view with a log.

import SwiftUI

@main
struct SpikeApp: App {
	@State private var model = SpikeModel()

	var body: some Scene {
		WindowGroup {
			SpikeView(model: model)
				.task { model.start() }
		}
	}
}

struct SpikeView: View {
	let model: SpikeModel

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack {
				Text("ChiakiSpike").font(.headline)
				Spacer()
				if model.running {
					Button("Stop") { model.stop(reason: "Stop button") }
				} else {
					Button("Start") { model.start() }
				}
			}
			Text("Status: \(model.status)")
			Text("Frames decoded: \(model.stats.frames_decoded)")
			Text(String(format: "Frames per second: %.1f", model.fps))
			Text("Resolution: \(model.stats.width)x\(model.stats.height)")
			Text("Codec: \(model.codecText(model.stats))")
			Divider()
			ScrollViewReader { proxy in
				ScrollView {
					Text(model.lines.joined(separator: "\n"))
						.font(.system(.caption, design: .monospaced))
						.frame(maxWidth: .infinity, alignment: .leading)
						.textSelection(.enabled)
					Color.clear.frame(height: 1).id("end")
				}
				.onChange(of: model.lines.count) {
					proxy.scrollTo("end")
				}
			}
		}
		.padding()
	}
}
