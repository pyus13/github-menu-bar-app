import Foundation
import Security

enum DeviceFlowError: Error, LocalizedError {
    case clientIDNotConfigured
    case authorizationPending
    case slowDown
    case expiredToken
    case accessDenied
    case deviceFlowDisabled
    case tokenExchangeFailed(String)

    var errorDescription: String? {
        switch self {
        case .clientIDNotConfigured:
            return "GitHub OAuth Device Flow isn't configured for this build. Sign in with GitHub CLI or a Personal Access Token instead."
        case .authorizationPending:
            return "Waiting for you to approve in the browser..."
        case .slowDown:
            return "Slowing down authorization polling..."
        case .expiredToken:
            return "The device code expired. Please try again."
        case .accessDenied:
            return "Authorization was declined in GitHub."
        case .deviceFlowDisabled:
            return "Device flow is not enabled on this GitHub OAuth App."
        case .tokenExchangeFailed(let detail):
            return detail
        }
    }
}

struct DeviceCodeResponse {
    let deviceCode: String
    let userCode: String
    let verificationUri: String
    let expiresIn: Int
    let interval: Int
}

final class GitHubOAuthManager {
    static let shared = GitHubOAuthManager()

    private let keychainService = "com.githubprmenubar.oauth"
    private let refreshTokenAccount = "refresh_token"

    private var currentDeviceCode: String?
    private var pollingTask: Task<String, Error>?
    private var pollingInterval: TimeInterval = 5.0

    private init() {}

    var isDeviceFlowConfigured: Bool {
        AppSettings.shared.effectiveOAuthClientID != nil
    }

    // MARK: - Device Flow

    func startDeviceFlow() async throws -> DeviceCodeResponse {
        cancelDeviceFlow()

        guard let clientId = AppSettings.shared.effectiveOAuthClientID else {
            throw DeviceFlowError.clientIDNotConfigured
        }

        let host = AppSettings.shared.effectiveHost
        guard let url = URL(string: "https://\(host)/login/device/code") else {
            throw DeviceFlowError.tokenExchangeFailed("Invalid GitHub host: \(host)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params = [
            "client_id": clientId,
            "scope": "repo read:user read:org"
        ]
        request.httpBody = formEncode(params).data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DeviceFlowError.tokenExchangeFailed("Invalid response from GitHub.")
        }

        struct ErrorPayload: Codable {
            let error: String?
            let error_description: String?
        }

        if let errorPayload = try? JSONDecoder().decode(ErrorPayload.self, from: data),
           let err = errorPayload.error {
            if err == "device_flow_disabled" {
                throw DeviceFlowError.deviceFlowDisabled
            }
            throw DeviceFlowError.tokenExchangeFailed(errorPayload.error_description ?? err)
        }

        guard httpResponse.statusCode == 200 else {
            throw DeviceFlowError.tokenExchangeFailed("GitHub returned HTTP \(httpResponse.statusCode).")
        }

        struct ResponsePayload: Codable {
            let device_code: String
            let user_code: String
            let verification_uri: String
            let expires_in: Int
            let interval: Int?
        }

        let decoded = try JSONDecoder().decode(ResponsePayload.self, from: data)
        currentDeviceCode = decoded.device_code
        pollingInterval = max(TimeInterval(decoded.interval ?? 5), 5.0)

        return DeviceCodeResponse(
            deviceCode: decoded.device_code,
            userCode: decoded.user_code,
            verificationUri: decoded.verification_uri,
            expiresIn: decoded.expires_in,
            interval: decoded.interval ?? 5
        )
    }

    func startPolling(timeout: TimeInterval = 900) async throws -> String {
        pollingTask?.cancel()

        let task = Task<String, Error> {
            let startTime = Date()
            try await Task.sleep(nanoseconds: UInt64(self.pollingInterval * 1_000_000_000))

            while Date().timeIntervalSince(startTime) < timeout {
                try Task.checkCancellation()

                do {
                    let token = try await self.pollOnce()
                    return token
                } catch DeviceFlowError.authorizationPending {
                    try await Task.sleep(nanoseconds: UInt64(self.pollingInterval * 1_000_000_000))
                } catch DeviceFlowError.slowDown {
                    try await Task.sleep(nanoseconds: UInt64(self.pollingInterval * 1_000_000_000))
                }
            }

            throw DeviceFlowError.expiredToken
        }

        pollingTask = task
        return try await task.value
    }

    private func pollOnce() async throws -> String {
        guard let clientId = AppSettings.shared.effectiveOAuthClientID else {
            throw DeviceFlowError.clientIDNotConfigured
        }
        guard let deviceCode = currentDeviceCode else {
            throw DeviceFlowError.tokenExchangeFailed("Missing device code.")
        }

        let host = AppSettings.shared.effectiveHost
        guard let url = URL(string: "https://\(host)/login/oauth/access_token") else {
            throw DeviceFlowError.tokenExchangeFailed("Invalid GitHub host: \(host)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params = [
            "client_id": clientId,
            "device_code": deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
        ]
        request.httpBody = formEncode(params).data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DeviceFlowError.tokenExchangeFailed("Invalid response from GitHub.")
        }

        // GitHub returns HTTP 200 even for device-flow polling errors like authorization_pending.
        struct PollPayload: Codable {
            let access_token: String?
            let refresh_token: String?
            let error: String?
            let error_description: String?
            let interval: Int?
        }

        let payload = try JSONDecoder().decode(PollPayload.self, from: data)

        if let errorCode = payload.error {
            switch errorCode {
            case "authorization_pending":
                throw DeviceFlowError.authorizationPending
            case "slow_down":
                if let serverInterval = payload.interval {
                    pollingInterval = max(pollingInterval + 5, TimeInterval(serverInterval))
                } else {
                    pollingInterval += 5
                }
                throw DeviceFlowError.slowDown
            case "expired_token":
                throw DeviceFlowError.expiredToken
            case "access_denied":
                throw DeviceFlowError.accessDenied
            case "device_flow_disabled":
                throw DeviceFlowError.deviceFlowDisabled
            default:
                throw DeviceFlowError.tokenExchangeFailed(payload.error_description ?? errorCode)
            }
        }

        guard httpResponse.statusCode == 200, let accessToken = payload.access_token, !accessToken.isEmpty else {
            throw DeviceFlowError.tokenExchangeFailed("GitHub did not return an access token.")
        }

        if let refreshToken = payload.refresh_token, !refreshToken.isEmpty {
            saveRefreshToken(refreshToken)
        }

        currentDeviceCode = nil
        return accessToken
    }

    func cancelDeviceFlow() {
        pollingTask?.cancel()
        pollingTask = nil
        currentDeviceCode = nil
    }

    // MARK: - Refresh Token

    func hasRefreshToken() -> Bool {
        getRefreshToken() != nil
    }

    func refreshAccessToken() async throws -> String {
        guard let clientId = AppSettings.shared.effectiveOAuthClientID else {
            throw DeviceFlowError.clientIDNotConfigured
        }
        guard let refreshToken = getRefreshToken() else {
            throw DeviceFlowError.tokenExchangeFailed("No refresh token stored.")
        }

        let host = AppSettings.shared.effectiveHost
        guard let url = URL(string: "https://\(host)/login/oauth/access_token") else {
            throw DeviceFlowError.tokenExchangeFailed("Invalid GitHub host.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params = [
            "client_id": clientId,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        request.httpBody = formEncode(params).data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw DeviceFlowError.tokenExchangeFailed("Token refresh failed.")
        }

        struct RefreshPayload: Codable {
            let access_token: String?
            let refresh_token: String?
            let error: String?
            let error_description: String?
        }

        let payload = try JSONDecoder().decode(RefreshPayload.self, from: data)
        if let err = payload.error {
            throw DeviceFlowError.tokenExchangeFailed(payload.error_description ?? err)
        }
        guard let accessToken = payload.access_token, !accessToken.isEmpty else {
            throw DeviceFlowError.tokenExchangeFailed("Missing refreshed access token.")
        }

        if let newRefresh = payload.refresh_token, !newRefresh.isEmpty {
            saveRefreshToken(newRefresh)
        }

        return accessToken
    }

    func clearTokens() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Keychain & Encoding Helpers

    private func saveRefreshToken(_ token: String) {
        guard let data = token.data(using: .utf8) else { return }

        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: refreshTokenAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: refreshTokenAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func getRefreshToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: refreshTokenAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    private func formEncode(_ params: [String: String]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        return params.map { key, value in
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(key)=\(encodedValue)"
        }.joined(separator: "&")
    }
}
