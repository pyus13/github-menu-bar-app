import Foundation
import Security

class TokenManager {
    static let shared = TokenManager()

    private let service = AppConfig.Keychain.tokenService
    private let account = AppConfig.Keychain.githubTokenAccount

    private init() {}

    func saveToken(_ token: String) -> Bool {
        guard let tokenData = token.data(using: .utf8) else {
            return false
        }

        // Delete any existing token first
        deleteToken()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: tokenData
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    func getToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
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

    func deleteToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(query as CFDictionary)
    }

    func hasToken() -> Bool {
        return getToken() != nil
    }
}

// MARK: - JWT Generator

enum JWTError: Error {
    case invalidPrivateKey
    case jwtGenerationFailed
    case encodingFailed
}

class JWTGenerator {
    static func generateJWT(appId: String, privateKey: String) throws -> String {
        // Parse PEM private key
        let secKey = try parsePrivateKey(pem: privateKey)

        // Create JWT header
        let header = ["alg": "RS256", "typ": "JWT"]
        let headerData = try JSONSerialization.data(withJSONObject: header)
        let headerBase64 = base64URLEncode(headerData)

        // Create JWT payload
        let now = Int(Date().timeIntervalSince1970)
        let payload = [
            "iat": now,
            "exp": now + 600, // 10 minutes
            "iss": appId
        ] as [String : Any]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let payloadBase64 = base64URLEncode(payloadData)

        // Create signature
        let signatureInput = "\(headerBase64).\(payloadBase64)"
        let signature = try signRS256(message: signatureInput, privateKey: secKey)
        let signatureBase64 = base64URLEncode(signature)

        return "\(signatureInput).\(signatureBase64)"
    }

    private static func parsePrivateKey(pem: String) throws -> SecKey {
        // Remove PEM headers/footers and whitespace
        let pemContent = pem
            .replacingOccurrences(of: "-----BEGIN RSA PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END RSA PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let keyData = Data(base64Encoded: pemContent) else {
            throw JWTError.invalidPrivateKey
        }

        // Try different key formats
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits: 2048
        ]

        var error: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error) else {
            throw JWTError.invalidPrivateKey
        }

        return secKey
    }

    private static func signRS256(message: String, privateKey: SecKey) throws -> Data {
        guard let messageData = message.data(using: .utf8) else {
            throw JWTError.encodingFailed
        }

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            messageData as CFData,
            &error
        ) else {
            throw JWTError.jwtGenerationFailed
        }

        return signature as Data
    }

    private static func base64URLEncode(_ data: Data) -> String {
        let base64 = data.base64EncodedString()
        return base64
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Auth Providers

enum AuthError: Error {
    case noCredentials
    case invalidPrivateKey
    case jwtGenerationFailed
    case validationFailed
}

protocol GitHubAuthProvider {
    func getAuthToken() async throws -> String
    func validateAuth() async -> Bool
    func invalidate()
}

// MARK: - PAT Auth Provider

class PATAuthProvider: GitHubAuthProvider {
    func getAuthToken() async throws -> String {
        guard let token = TokenManager.shared.getToken() else {
            throw AuthError.noCredentials
        }
        return token
    }

    func validateAuth() async -> Bool {
        do {
            _ = try await GitHubAPIClient.shared.getCurrentUser()
            return true
        } catch {
            return false
        }
    }

    func invalidate() {
        TokenManager.shared.deleteToken()
    }
}

