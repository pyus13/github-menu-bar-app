import Foundation

enum DeviceFlowError: Error {
    case authorizationPending
    case slowDown
    case expiredToken
    case accessDenied
    case deviceFlowDisabled
    case tokenExchangeFailed
}

struct DeviceCodeResponse {
    let deviceCode: String
    let userCode: String
    let verificationUri: String
    let expiresIn: Int
    let interval: Int
}

class GitHubOAuthManager {
    static let shared = GitHubOAuthManager()

    // GitHub App Client ID for device flow
    private let clientId = "Iv23liFR1Cf1s0ekbAB1"

    // Track device flow state
    private var currentDeviceCode: String?
    private var pollingTask: Task<String, Error>?
    private var pollingInterval: TimeInterval = 5.0

    private init() {}

    // MARK: - Device Flow

    /// Step 1: Request device codes from GitHub
    func requestDeviceCodes() async throws -> DeviceCodeResponse {
        let url = URL(string: "https://github.com/login/device/code")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        // GitHub expects form-encoded parameters
        let params = [
            "client_id": clientId,
            "scope": "repo read:user"
        ]
        let bodyString = params.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }.joined(separator: "&")
        request.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            print("❌ Invalid response from GitHub")
            throw DeviceFlowError.tokenExchangeFailed
        }

        // Check for errors
        if httpResponse.statusCode != 200 {
            let responseBody = String(data: data, encoding: .utf8) ?? "unknown"
            print("❌ Device code request failed (\(httpResponse.statusCode)): \(responseBody)")

            // Try to parse error response
            struct ErrorResponse: Codable {
                let error: String
                let error_description: String?
            }

            if let errorResponse = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
                if errorResponse.error == "device_flow_disabled" {
                    throw DeviceFlowError.deviceFlowDisabled
                }
            }

            throw DeviceFlowError.tokenExchangeFailed
        }

        struct Response: Codable {
            let device_code: String
            let user_code: String
            let verification_uri: String
            let expires_in: Int
            let interval: Int
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        currentDeviceCode = decoded.device_code
        // Use a more conservative polling interval (10 seconds minimum)
        // This gives user time to enter code without hitting rate limits
        pollingInterval = max(TimeInterval(decoded.interval), 10.0)

        return DeviceCodeResponse(
            deviceCode: decoded.device_code,
            userCode: decoded.user_code,
            verificationUri: decoded.verification_uri,
            expiresIn: decoded.expires_in,
            interval: decoded.interval
        )
    }

    /// Step 2: Start device flow - returns device codes for UI display
    func startDeviceFlow() async throws -> DeviceCodeResponse {
        // Cancel any existing polling
        cancelDeviceFlow()

        // Request new device codes
        let codes = try await requestDeviceCodes()

        print("🔐 Device Flow Started")
        print("   User Code: \(codes.userCode)")
        print("   Verification URL: \(codes.verificationUri)")
        print("   Expires in: \(codes.expiresIn) seconds")

        return codes
    }

    /// Step 3: Poll for token (call this repeatedly or use startPolling)
    func pollForToken() async throws -> String {
        guard let deviceCode = currentDeviceCode else {
            throw DeviceFlowError.tokenExchangeFailed
        }

        let url = URL(string: "https://github.com/login/oauth/access_token")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        // GitHub expects form-encoded parameters
        let params = [
            "client_id": clientId,
            "device_code": deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
        ]
        let bodyString = params.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }.joined(separator: "&")
        request.httpBody = bodyString.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw DeviceFlowError.tokenExchangeFailed
        }

        // Handle error responses
        if httpResponse.statusCode != 200 {
            struct ErrorResponse: Codable {
                let error: String
            }

            if let errorResponse = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
                switch errorResponse.error {
                case "authorization_pending":
                    throw DeviceFlowError.authorizationPending
                case "slow_down":
                    // Add 5 seconds to polling interval
                    pollingInterval += 5
                    throw DeviceFlowError.slowDown
                case "expired_token":
                    throw DeviceFlowError.expiredToken
                case "access_denied":
                    throw DeviceFlowError.accessDenied
                default:
                    print("❌ Token exchange error: \(errorResponse.error)")
                    throw DeviceFlowError.tokenExchangeFailed
                }
            }

            throw DeviceFlowError.tokenExchangeFailed
        }

        // Success - parse token response
        struct TokenResponse: Codable {
            let access_token: String
            let refresh_token: String?
            let token_type: String
        }

        let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)

        // Store refresh token if provided
        if let refreshToken = tokenResponse.refresh_token {
            saveRefreshToken(refreshToken)
        }

        // Clean up
        currentDeviceCode = nil

        return tokenResponse.access_token
    }

    /// Automatic polling loop - starts polling and returns when authorized
    func startPolling(timeout: TimeInterval = 900) async throws -> String {
        // Give user a few seconds to see the code before we start polling
        print("⏱️ Waiting 5 seconds before starting to poll...")
        try await Task.sleep(nanoseconds: 5_000_000_000)

        let startTime = Date()
        let minimumPollingDuration: TimeInterval = 120 // Poll for at least 2 minutes
        var consecutiveErrors = 0

        while Date().timeIntervalSince(startTime) < timeout {
            do {
                let token = try await pollForToken()
                print("✅ Device flow authorization successful")
                return token
            } catch DeviceFlowError.authorizationPending {
                // User hasn't authorized yet, continue polling
                consecutiveErrors = 0
                print("⏳ Waiting for user authorization...")
                try await Task.sleep(nanoseconds: UInt64(pollingInterval * 1_000_000_000))
                continue
            } catch DeviceFlowError.slowDown {
                // Rate limited, interval already increased
                consecutiveErrors = 0
                print("⚠️ Polling too fast, slowing down to \(pollingInterval)s")
                try await Task.sleep(nanoseconds: UInt64(pollingInterval * 1_000_000_000))
                continue
            } catch DeviceFlowError.expiredToken {
                // Only fail on expiredToken if we've been polling for at least 2 minutes
                let elapsedTime = Date().timeIntervalSince(startTime)
                if elapsedTime >= minimumPollingDuration {
                    print("❌ Device code expired after \(Int(elapsedTime))s of polling")
                    throw DeviceFlowError.expiredToken
                } else {
                    // GitHub says expired but we haven't tried for 2 minutes yet - keep trying
                    print("⚠️ GitHub says expired but only \(Int(elapsedTime))s elapsed, continuing...")
                    try await Task.sleep(nanoseconds: UInt64(pollingInterval * 1_000_000_000))
                    continue
                }
            } catch DeviceFlowError.accessDenied {
                print("❌ User denied authorization")
                throw DeviceFlowError.accessDenied
            } catch DeviceFlowError.deviceFlowDisabled {
                // Fatal error - device flow not enabled
                print("❌ Device flow is disabled for this GitHub App")
                throw DeviceFlowError.deviceFlowDisabled
            } catch {
                // Network error or other temporary error - keep trying for at least 2 minutes
                consecutiveErrors += 1
                let elapsedTime = Date().timeIntervalSince(startTime)

                if elapsedTime < minimumPollingDuration {
                    // Still within 2-minute minimum - retry
                    print("⚠️ Temporary error (attempt \(consecutiveErrors)): \(error). Retrying...")
                    try await Task.sleep(nanoseconds: UInt64(pollingInterval * 1_000_000_000))
                    continue
                } else if consecutiveErrors < 3 {
                    // After 2 minutes, allow up to 3 consecutive errors
                    print("⚠️ Error after 2min (attempt \(consecutiveErrors)/3): \(error). Retrying...")
                    try await Task.sleep(nanoseconds: UInt64(pollingInterval * 1_000_000_000))
                    continue
                } else {
                    // Too many consecutive errors after 2 minutes
                    print("❌ Too many consecutive errors (\(consecutiveErrors)), giving up")
                    throw DeviceFlowError.tokenExchangeFailed
                }
            }
        }

        // Timeout reached
        print("❌ Polling timeout reached after \(Int(timeout))s")
        throw DeviceFlowError.expiredToken
    }

    /// Cancel device flow polling
    func cancelDeviceFlow() {
        pollingTask?.cancel()
        pollingTask = nil
        currentDeviceCode = nil
    }

    // MARK: - Keychain Storage

    private let keychainService = "com.githubprmenubar.oauth"

    private func saveRefreshToken(_ token: String) {
        guard let data = token.data(using: .utf8) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: "refresh_token",
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecAttrSynchronizable as String: false
        ]

        // Delete old token first
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }

    private func getRefreshToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: "refresh_token",
            kSecReturnData as String: true
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            return nil
        }

        return token
    }

    func clearTokens() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Token Refresh

    /// Refresh the access token using the refresh token
    /// Returns a new access token if successful
    func refreshAccessToken() async throws -> String {
        guard let refreshToken = getRefreshToken() else {
            print("❌ No refresh token available")
            throw DeviceFlowError.tokenExchangeFailed
        }

        print("🔄 Refreshing access token...")

        let url = URL(string: "https://github.com/login/oauth/access_token")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params = [
            "client_id": clientId,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        let bodyString = params.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }.joined(separator: "&")
        request.httpBody = bodyString.data(using: .utf8)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                print("❌ Invalid response during token refresh")
                throw DeviceFlowError.tokenExchangeFailed
            }

            if httpResponse.statusCode != 200 {
                let responseBody = String(data: data, encoding: .utf8) ?? "unknown"
                print("❌ Token refresh failed (\(httpResponse.statusCode)): \(responseBody)")
                throw DeviceFlowError.tokenExchangeFailed
            }

            struct TokenResponse: Codable {
                let access_token: String
                let refresh_token: String?
                let token_type: String
                let expires_in: Int?
            }

            let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)

            // Update refresh token if a new one was provided
            if let newRefreshToken = tokenResponse.refresh_token {
                saveRefreshToken(newRefreshToken)
                print("✅ Refresh token updated")
            }

            // Log expiration info if provided
            if let expiresIn = tokenResponse.expires_in {
                let expirationDate = Date().addingTimeInterval(TimeInterval(expiresIn))
                print("✅ New access token expires at: \(expirationDate)")
            } else {
                print("✅ New access token obtained (no expiration provided)")
            }

            return tokenResponse.access_token
        } catch {
            print("❌ Token refresh error: \(error)")
            throw DeviceFlowError.tokenExchangeFailed
        }
    }

    /// Check if a refresh token is available
    func hasRefreshToken() -> Bool {
        return getRefreshToken() != nil
    }
}
