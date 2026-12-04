// The PSN account ID from a PSN login. Port of PSNAccountID (gui/src/psnaccountid.cpp) and
// the PSN parts of QmlBackend (psnLoginUrl :1154, handlePsnLoginRedirect, checkPsnRedirectURL).

import Foundation
import CChiaki

extension Hosts {
	enum PSNAuth {
		static let clientId = "ba495a24-818c-472b-b12d-ff231c1b5745"
		static let clientSecret = "mvaiZkRsAsI1IBkY"
		static let redirectPage = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
		static let authorizeURL = "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize"
		static let tokenURL = "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token"
		static let scope = "psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update"
		/// Client device ID ("duid"): this prefix, then 16 random bytes as 32 lowercase hex characters.
		static let deviceUidPrefix = "0000000700410080"
		static let deviceUidRandomBytes = 16

		/// `PSNAuth::GenerateDeviceUid`. Nil if no random bytes are available.
		static func generateDeviceUid() -> String? {
			var bytes = [UInt8](repeating: 0, count: deviceUidRandomBytes)
			guard chiaki_random_bytes_crypt(&bytes, bytes.count) == CHIAKI_ERR_SUCCESS else { return nil }
			return deviceUidPrefix + bytes.map { String(format: "%02x", $0) }.joined()
		}

		/// `QmlBackend::psnLoginUrl`: the authorize URL with the client ID, the scope, the
		/// redirect URI and a new device ID.
		static func loginURL(deviceUid: String? = generateDeviceUid()) -> URL {
			if deviceUid == nil {
				AppLog.app.warning("Could not generate client device ID for PSN login URL")
			}
			var components = URLComponents(string: authorizeURL)!
			components.queryItems = [
				URLQueryItem(name: "service_entity", value: "urn:service-entity:psn"),
				URLQueryItem(name: "response_type", value: "code"),
				URLQueryItem(name: "client_id", value: clientId),
				URLQueryItem(name: "redirect_uri", value: redirectPage),
				URLQueryItem(name: "scope", value: scope),
				URLQueryItem(name: "request_locale", value: "en_US"),
				URLQueryItem(name: "ui", value: "pr"),
				URLQueryItem(name: "service_logo", value: "ps"),
				URLQueryItem(name: "layout_type", value: "popup"),
				URLQueryItem(name: "smcid", value: "remoteplay"),
				URLQueryItem(name: "prompt", value: "always"),
				URLQueryItem(name: "PlatformPrivacyWs1", value: "minimal"),
				URLQueryItem(name: "duid", value: deviceUid ?? ""),
			]
			return components.url!
		}

		/// `QmlBackend::checkPsnRedirectURL`.
		static func isRedirect(_ url: String) -> Bool {
			url.hasPrefix(redirectPage)
		}

		enum RedirectError: Error, Equatable, CustomStringConvertible {
			case wrongPrefix
			case missingCode

			/// The Qt texts (`psnLoginAccountIdError`).
			var description: String {
				switch self {
				case .wrongPrefix: "Redirect URL invalid does not start with:\n" + PSNAuth.redirectPage
				case .missingCode: "Redirect URL invalid"
				}
			}
		}

		/// The `code` query value of a redirect URL (`QmlBackend::handlePsnLoginRedirect`).
		static func code(fromRedirect url: String) -> Result<String, RedirectError> {
			guard isRedirect(url) else { return .failure(.wrongPrefix) }
			let code = URLComponents(string: url)?.queryItems?.first { $0.name == "code" }?.value ?? ""
			return code.isEmpty ? .failure(.missingCode) : .success(code)
		}

		/// `user_id` as 8 bytes little-endian, then Base64 (`to_bytes_little_endian`).
		static func accountId(fromUserId userId: String) -> String? {
			guard let value = Int64(userId.trimmingCharacters(in: .whitespaces)) else { return nil }
			let bytes = withUnsafeBytes(of: value.littleEndian) { Data($0) }
			return bytes.base64EncodedString()
		}

		struct RequestError: Error, CustomStringConvertible {
			var description: String
		}

		/// Exchanges the code for a token and the token for `user_id` (`psnaccountid.cpp:28-54`).
		/// Returns the account ID in Base64. Keeps no token.
		static func fetchAccountId(code: String) async throws -> String {
			let session = URLSession(configuration: .ephemeral)
			defer { session.finishTasksAndInvalidate() }
			let auth = "Basic " + Data("\(clientId):\(clientSecret)".utf8).base64EncodedString()

			// The body is the Qt body, byte for byte
			let body = "grant_type=authorization_code&code=\(code)&scope=\(scope)&redirect_uri=\(redirectPage)&"
			var tokenRequest = URLRequest(url: URL(string: tokenURL)!)
			tokenRequest.httpMethod = "POST"
			tokenRequest.setValue(auth, forHTTPHeaderField: "Authorization")
			tokenRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
			tokenRequest.httpBody = Data(body.utf8)
			let token = try await json(session, tokenRequest)
			guard let accessToken = token["access_token"] as? String, !accessToken.isEmpty else {
				throw RequestError(description: "\(tokenURL): no access_token in the response")
			}

			var infoRequest = URLRequest(url: URL(string: tokenURL + "/" + accessToken)!)
			infoRequest.setValue(auth, forHTTPHeaderField: "Authorization")
			infoRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
			let info = try await json(session, infoRequest)
			let userId = (info["user_id"] as? String) ?? (info["user_id"] as? NSNumber)?.stringValue ?? ""
			guard let accountId = accountId(fromUserId: userId) else {
				throw RequestError(description: "\(tokenURL): no valid user_id in the response")
			}
			return accountId
		}

		private static func json(_ session: URLSession, _ request: URLRequest) async throws -> [String: Any] {
			let (data, response) = try await session.data(for: request)
			let status = (response as? HTTPURLResponse)?.statusCode ?? 0
			let text = String(decoding: data, as: UTF8.self)
			let url = request.url.map { $0.absoluteString.hasPrefix(tokenURL) ? tokenURL : $0.absoluteString } ?? ""
			guard (200..<300).contains(status) else {
				throw RequestError(description: "\(url): HTTP \(status) \(text)")
			}
			guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
				throw RequestError(description: "\(url): the response is not a JSON object")
			}
			return object
		}
	}
}
