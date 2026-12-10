import Foundation
import Security

// MARK: - Slack Payload Structures

struct SlackWebhookPayload: Codable {
    let text: String?
    let blocks: [SlackBlock]?
}

struct SlackBlock: Codable {
    let type: String
    let text: SlackText?
    let fields: [SlackField]?
}

struct SlackText: Codable {
    let type: String
    let text: String
}

struct SlackField: Codable {
    let type: String
    let text: String
}

// MARK: - Errors

enum SlackNotificationError: Error, LocalizedError {
    case invalidWebhookURL
    case noWebhookConfigured
    case networkError(Error)
    case invalidResponse(statusCode: Int, body: String)
    case disabled

    var errorDescription: String? {
        switch self {
        case .invalidWebhookURL:
            return "Invalid webhook URL format. Must start with https://hooks.slack.com/services/"
        case .noWebhookConfigured:
            return "No webhook URL configured"
        case .networkError(let error):
            return "Network error: \(error.localizedDescription)"
        case .invalidResponse(let statusCode, let body):
            return "Slack API returned status \(statusCode): \(body)"
        case .disabled:
            return "Slack notifications are disabled"
        }
    }
}

// MARK: - Slack Notification Manager (Optional Advanced Extra)

final class SlackNotificationManager {
    static let shared = SlackNotificationManager()

    private let service = "com.githubprmenubar.slack"
    private let webhookAccount = "slack-webhook-url"

    private let enabledKey = "slackNotificationsEnabled"
    private let notifiedPRsKey = "notifiedOverduePRs"
    private let notifyOnlyMyPRsKey = "slackNotifyOnlyMyPRs"

    private init() {}

    func saveWebhookURL(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("https://hooks.slack.com/services/"),
              let urlData = trimmed.data(using: .utf8) else {
            return false
        }

        deleteWebhookURL()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: webhookAccount,
            kSecValueData as String: urlData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func getWebhookURL() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: webhookAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let url = String(data: data, encoding: .utf8) else {
            return nil
        }
        return url
    }

    func deleteWebhookURL() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: webhookAccount
        ]
        SecItemDelete(query as CFDictionary)
    }

    func isEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    func getNotifyOnlyMyPRs() -> Bool {
        UserDefaults.standard.object(forKey: notifyOnlyMyPRsKey) as? Bool ?? true
    }

    func setNotifyOnlyMyPRs(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: notifyOnlyMyPRsKey)
    }

    private func loadNotifiedPRs() -> [Int: Date] {
        guard let data = UserDefaults.standard.data(forKey: notifiedPRsKey),
              let dict = try? JSONDecoder().decode([Int: Date].self, from: data) else {
            return [:]
        }
        return dict
    }

    private func saveNotifiedPRs(_ notifiedPRs: [Int: Date]) {
        if let data = try? JSONEncoder().encode(notifiedPRs) {
            UserDefaults.standard.set(data, forKey: notifiedPRsKey)
        }
    }

    func shouldNotify(for pr: PullRequest) -> Bool {
        guard isEnabled(), pr.isOpen, !pr.draft else { return false }

        if getNotifyOnlyMyPRs() && !pr.isAuthoredByCurrentUser && !pr.isReviewRequestedForCurrentUser {
            return false
        }

        if pr.reviewDecision == .approved {
            return false
        }

        guard isNotificationTime() else { return false }

        let notifiedPRs = loadNotifiedPRs()
        if let lastDate = notifiedPRs[pr.id],
           Calendar.current.isDateInToday(lastDate) {
            return false
        }

        return true
    }

    private func isNotificationTime() -> Bool {
        let now = Date()
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: now)
        guard weekday >= 2 && weekday <= 5 else { return false }
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        return hour == 9 && minute < 10
    }

    func markAsNotified(prId: Int) {
        var notifiedPRs = loadNotifiedPRs()
        notifiedPRs[prId] = Date()
        saveNotifiedPRs(notifiedPRs)
    }

    func cleanupOldRecords(validPRIds: [Int]) {
        var notifiedPRs = loadNotifiedPRs()
        let validSet = Set(validPRIds)
        let thirtyDaysAgo = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        notifiedPRs = notifiedPRs.filter { validSet.contains($0.key) && $0.value > thirtyDaysAgo }
        saveNotifiedPRs(notifiedPRs)
    }

    func resetNotificationState() {
        UserDefaults.standard.removeObject(forKey: notifiedPRsKey)
    }

    func sendOverdueNotification(for pr: PullRequest) async throws {
        guard isEnabled() else { throw SlackNotificationError.disabled }
        guard let webhookURLString = getWebhookURL(), let url = URL(string: webhookURLString) else {
            throw SlackNotificationError.noWebhookConfigured
        }
        guard webhookURLString.hasPrefix("https://hooks.slack.com/services/") else {
            throw SlackNotificationError.invalidWebhookURL
        }

        let threshold = AppSettings.shared.waitingThresholdDays
        let payload = SlackWebhookPayload(
            text: "PR Waiting Alert: #\(pr.number) - \(pr.title)",
            blocks: [
                SlackBlock(type: "section", text: SlackText(type: "mrkdwn", text: "*PR Waiting for Review*"), fields: nil),
                SlackBlock(type: "section", text: SlackText(type: "mrkdwn", text: "*<\(pr.htmlUrl)|PR #\(pr.number): \(pr.title)>*"), fields: nil),
                SlackBlock(type: "section", text: nil, fields: [
                    SlackField(type: "mrkdwn", text: "*Repository:*\n\(pr.repositoryName)"),
                    SlackField(type: "mrkdwn", text: "*Author:*\n@\(pr.user.login)"),
                    SlackField(type: "mrkdwn", text: "*Days Open:*\n\(pr.daysOpen)d"),
                    SlackField(type: "mrkdwn", text: "*Threshold:*\n\(threshold)d")
                ])
            ]
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        request.timeoutInterval = 10

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SlackNotificationError.networkError(URLError(.badServerResponse))
        }
        guard httpResponse.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw SlackNotificationError.invalidResponse(statusCode: httpResponse.statusCode, body: body)
        }
    }

    func testConnection() async -> Result<Void, SlackNotificationError> {
        guard let webhookURLString = getWebhookURL(), let url = URL(string: webhookURLString) else {
            return .failure(.noWebhookConfigured)
        }
        guard webhookURLString.hasPrefix("https://hooks.slack.com/services/") else {
            return .failure(.invalidWebhookURL)
        }

        let payload = SlackWebhookPayload(
            text: "Test message from GitHub PR Menu Bar",
            blocks: [
                SlackBlock(
                    type: "section",
                    text: SlackText(type: "mrkdwn", text: "*Connection Test Successful*\nGitHub PR Menu Bar is connected to Slack."),
                    fields: nil
                )
            ]
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            request.httpBody = try JSONEncoder().encode(payload)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return .failure(.networkError(URLError(.badServerResponse)))
            }
            guard httpResponse.statusCode == 200 else {
                return .failure(.invalidResponse(statusCode: httpResponse.statusCode, body: String(data: data, encoding: .utf8) ?? ""))
            }
            return .success(())
        } catch {
            return .failure(.networkError(error))
        }
    }
}
