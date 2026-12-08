// The PSN login sheet. Port of PSNLoginDialog.qml with open decision 3: a WKWebView that
// catches the redirect, plus the paste field for a login in the web browser.

#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import WebKit

extension Hosts {
	struct PSNLoginView: View {
		let settings: SettingsStore
		/// Gets the account ID (Base64) on success.
		let onAccountId: (String) -> Void

		@Environment(\.dismiss) private var dismiss
		@State private var useBrowser = false
		@State private var browserURL = ""
		@State private var pastedURL = ""
		@State private var error: String?
		@State private var submitting = false
		@State private var webModel = WebLoginModel()

		var body: some View {
			VStack(alignment: .leading, spacing: 12) {
				HStack {
					Text("PSN Login")
						.font(.title2.bold())
					Spacer()
					if !useBrowser {
						Button("Reload + clear cookies") { webModel.clearAndReload() }
						Button("Use external browser") { openBrowser() }
					}
					Button("Close") { dismiss() }
						.keyboardShortcut(.cancelAction)
				}
				if let error {
					VStack(alignment: .leading, spacing: 8) {
						Text("Retrieving PSN account ID failed with error:")
						Text(error)
							.textSelection(.enabled)
							.foregroundStyle(.red)
						if !useBrowser {
							Button("Retry") {
								self.error = nil
								webModel.load()
							}
						}
					}
				}
				if useBrowser {
					browserForm
				} else if error == nil {
					ZStack {
						PSNWebView(model: webModel)
						if submitting {
							ProgressView("Getting the account ID…")
								.padding()
								.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
						}
					}
				}
			}
			.padding(16)
			#if os(macOS)
			.frame(minWidth: 760, minHeight: 640)
			#endif
			.onAppear {
				webModel.onRedirect = { url in handleRedirect(url) }
				webModel.load()
			}
			.onDisappear {
				// Store no token, no cookie: clear the web view's data store
				webModel.clearData()
			}
		}

		private var browserForm: some View {
			Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
				GridRow {
					Text("Open Web Browser with copied URL")
					Button("Click to Re-Copy URL") { copy(browserURL) }
				}
				GridRow {
					Text("Redirect URL from Web Browser")
					HStack {
						SecretField(text: $pastedURL, secret: settings.streamerMode)
							.frame(maxWidth: 360)
						Button("Click to Paste URL") {
							#if os(macOS)
							pastedURL = NSPasteboard.general.string(forType: .string) ?? pastedURL
							#else
							pastedURL = UIPasteboard.general.string ?? pastedURL
							#endif
						}
					}
				}
				GridRow {
					Color.clear.frame(width: 1, height: 1)
					Button("Get Account ID") { handleRedirect(pastedURL.trimmingCharacters(in: .whitespaces)) }
						.keyboardShortcut(.defaultAction)
						.disabled(submitting || pastedURL.trimmingCharacters(in: .whitespaces).isEmpty)
				}
			}
			.padding(.top, 20)
		}

		/// "Use external browser" (`QmlBackend::openPsnLink`): open a new login URL in the browser
		/// and copy it.
		private func openBrowser() {
			useBrowser = true
			error = nil
			let url = PSNAuth.loginURL()
			browserURL = url.absoluteString
			#if os(macOS)
			NSWorkspace.shared.open(url)
			#else
			UIApplication.shared.open(url)
			#endif
			copy(browserURL)
		}

		private func copy(_ text: String) {
			guard !text.isEmpty else { return }
			#if os(macOS)
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString(text, forType: .string)
			#else
			UIPasteboard.general.string = text
			#endif
		}

		/// `QmlBackend::handlePsnLoginRedirect`.
		private func handleRedirect(_ url: String) {
			switch PSNAuth.code(fromRedirect: url) {
			case .failure(let e):
				error = e.description
			case .success(let code):
				submitting = true
				Task { @MainActor in
					do {
						let accountId = try await PSNAuth.fetchAccountId(code: code)
						settings.psnAccountId = accountId
						submitting = false
						onAccountId(accountId)
						dismiss()
					} catch {
						AppLog.app.warning("Could not retrieve psn token or account Id: \(String(describing: error), privacy: .public)")
						submitting = false
						self.error = String(describing: error)
					}
				}
			}
		}
	}

	/// The web view's state: a non-persistent data store, cleared when the sheet closes.
	@MainActor
	final class WebLoginModel: NSObject, WKNavigationDelegate {
		let webView: WKWebView
		var onRedirect: ((String) -> Void)?

		override init() {
			let config = WKWebViewConfiguration()
			config.websiteDataStore = .nonPersistent()
			webView = WKWebView(frame: .zero, configuration: config)
			super.init()
			webView.navigationDelegate = self
		}

		func load() {
			webView.load(URLRequest(url: PSNAuth.loginURL()))
		}

		func clearAndReload() {
			let store = webView.configuration.websiteDataStore
			store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
				MainActor.assumeIsolated { self?.load() }
			}
		}

		func clearData() {
			webView.stopLoading()
			webView.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
				modifiedSince: .distantPast) {}
		}

		/// Catches the navigation to the redirect page, cancels it and reads the code.
		func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
			let url = navigationAction.request.url?.absoluteString ?? ""
			if PSNAuth.isRedirect(url) {
				onRedirect?(url)
				return .cancel
			}
			return .allow
		}
	}

	#if os(macOS)
	struct PSNWebView: NSViewRepresentable {
		let model: WebLoginModel

		func makeNSView(context: Context) -> WKWebView {
			model.webView
		}

		func updateNSView(_ nsView: WKWebView, context: Context) {}
	}
	#else
	struct PSNWebView: UIViewRepresentable {
		let model: WebLoginModel

		func makeUIView(context: Context) -> WKWebView {
			model.webView
		}

		func updateUIView(_ uiView: WKWebView, context: Context) {}
	}
	#endif
}
