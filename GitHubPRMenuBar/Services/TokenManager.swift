import Foundation
import Security

final class TokenManager {
    static let shared = TokenManager()

    private let service = "com.githubprmenubar.token"
    private let account = "github-token"

    private init() {}

    @discardableResult
    func saveToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let tokenData = trimmed.data(using: .utf8) else {
            return false
        }

        deleteToken()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: tokenData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess {
            AppLogger.log("Keychain save failed with status \(status)", category: "Auth")
        }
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
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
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
        getToken() != nil
    }
}

// MARK: - GitHub CLI (gh) Detection

struct DetectedGHCLISession: Equatable {
    let token: String
    let host: String
    let login: String?
}

enum GHCLIDetector {
    private static let candidatePaths = [
        "/opt/homebrew/bin/gh",
        "/usr/local/bin/gh",
        "/usr/bin/gh"
    ]

    static func findGHBinary() -> String? {
        for path in candidatePaths {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Detects an active GitHub CLI (`gh`) sign-in without blocking the main thread.
    static func detect(host: String = "github.com") async -> DetectedGHCLISession? {
        guard let ghPath = findGHBinary() else { return nil }
        let targetHost = host.isEmpty ? "github.com" : host

        return await Task.detached(priority: .userInitiated) {
            guard let token = runProcess(ghPath, arguments: ["auth", "token", "--hostname", targetHost]),
                  !token.isEmpty else {
                return nil
            }

            // Best-effort parse of active login from `gh auth status`
            let login = parseActiveLogin(ghPath: ghPath, host: targetHost)
            return DetectedGHCLISession(token: token, host: targetHost, login: login)
        }.value
    }

    private static func parseActiveLogin(ghPath: String, host: String) -> String? {
        guard let output = runProcess(ghPath, arguments: ["auth", "status", "--hostname", host], captureStderr: true) else {
            return nil
        }
        // Matches: "Logged in to github.com account pyus13 (...)"
        for line in output.components(separatedBy: .newlines) {
            if let range = line.range(of: "account ") {
                let after = line[range.upperBound...]
                if let token = after.split(separator: " ").first {
                    return String(token)
                }
            }
        }
        return nil
    }

    private static func runProcess(_ executablePath: String, arguments: [String], captureStderr: Bool = false) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        var text = String(data: outData, encoding: .utf8) ?? ""
        if captureStderr {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            if let errText = String(data: errData, encoding: .utf8), !errText.isEmpty {
                text += "\n" + errText
            }
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 || captureStderr else { return nil }
        return trimmed.isEmpty ? nil : trimmed
    }
}
