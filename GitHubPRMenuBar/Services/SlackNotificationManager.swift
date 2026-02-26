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

enum SlackNotificationError: Error {
    case invalidWebhookURL
    case noWebhookConfigured
    case networkError(Error)
    case invalidResponse(statusCode: Int, body: String)
    case disabled

    var localizedDescription: String {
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

// MARK: - Slack Notification Manager

class SlackNotificationManager {
    static let shared = SlackNotificationManager()

    // Keychain identifiers
    private let service = AppConfig.Keychain.slackService
    private let webhookAccount = AppConfig.Keychain.slackWebhookAccount

    // UserDefaults keys
    private let enabledKey = "slackNotificationsEnabled"
    private let notifiedPRsKey = "notifiedOverduePRs"
    private let notifyOnlyMyPRsKey = "slackNotifyOnlyMyPRs"

    private init() {}

    // MARK: - Webhook URL Management (Keychain)

    func saveWebhookURL(_ url: String) -> Bool {
        // Validate URL format
        guard url.hasPrefix("https://hooks.slack.com/services/") else {
            return false
        }

        guard let urlData = url.data(using: .utf8) else {
            return false
        }

        // Delete existing webhook URL first
        deleteWebhookURL()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: webhookAccount,
            kSecValueData as String: urlData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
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

    // MARK: - Enable/Disable Settings

    func isEnabled() -> Bool {
        return UserDefaults.standard.bool(forKey: enabledKey)
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    func getNotifyOnlyMyPRs() -> Bool {
        // Default to true (only notify for my PRs) for better duplicate prevention
        return UserDefaults.standard.object(forKey: notifyOnlyMyPRsKey) as? Bool ?? true
    }

    func setNotifyOnlyMyPRs(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: notifyOnlyMyPRsKey)
    }

    // MARK: - Notification State Tracking

    private func loadNotifiedPRs() -> [Int: Date] {
        guard let data = UserDefaults.standard.data(forKey: notifiedPRsKey),
              let dict = try? JSONDecoder().decode([Int: Date].self, from: data) else {
            return [:]
        }
        return dict
    }

    // Public method for checking notification status from other classes
    func loadNotifiedPRsForCheck() -> [Int: Date] {
        return loadNotifiedPRs()
    }

    private func saveNotifiedPRs(_ notifiedPRs: [Int: Date]) {
        if let data = try? JSONEncoder().encode(notifiedPRs) {
            UserDefaults.standard.set(data, forKey: notifiedPRsKey)
        }
    }

    func shouldNotify(for pr: PullRequest) -> Bool {
        // Check if we should only notify for PRs authored by or assigned to current user
        if getNotifyOnlyMyPRs() {
            // Only notify if PR is authored by or assigned to current user
            if !pr.isAuthoredByCurrentUser && !pr.isAssignedToCurrentUser {
                return false
            }
        }

        // Don't notify if PR is approved
        if pr.reviewState == .approved {
            return false
        }

        // Check if it's the right time to send notifications
        guard isNotificationTime() else {
            return false
        }

        // Check if we already notified today
        let notifiedPRs = loadNotifiedPRs()
        if let lastNotificationDate = notifiedPRs[pr.id] {
            // Check if we already notified today
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            let lastNotificationDay = calendar.startOfDay(for: lastNotificationDate)

            // If we already notified today, don't notify again
            if today == lastNotificationDay {
                return false
            }
        }

        // Either never notified, or last notification was on a different day
        return true
    }

    private func isNotificationTime() -> Bool {
        let now = Date()
        let calendar = Calendar.current

        // Get current day of week (1 = Sunday, 2 = Monday, ..., 7 = Saturday)
        let weekday = calendar.component(.weekday, from: now)

        // Only Monday (2) to Thursday (5)
        guard weekday >= 2 && weekday <= 5 else {
            return false
        }

        // Get current hour
        let hour = calendar.component(.hour, from: now)

        // Get current minute
        let minute = calendar.component(.minute, from: now)

        // Only send between 9:00 AM and 9:10 AM (to account for refresh intervals)
        // This gives a 10-minute window to ensure we don't miss it
        return hour == 9 && minute < 10
    }

    func markAsNotified(prId: Int) {
        var notifiedPRs = loadNotifiedPRs()
        notifiedPRs[prId] = Date()
        saveNotifiedPRs(notifiedPRs)
    }

    func cleanupOldRecords(validPRIds: [Int]) {
        var notifiedPRs = loadNotifiedPRs()

        // Remove PRs that no longer exist in current PR list
        let validPRIdSet = Set(validPRIds)
        notifiedPRs = notifiedPRs.filter { validPRIdSet.contains($0.key) }

        // Remove records older than 30 days
        let thirtyDaysAgo = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        notifiedPRs = notifiedPRs.filter { $0.value > thirtyDaysAgo }

        saveNotifiedPRs(notifiedPRs)
    }

    func resetNotificationState() {
        UserDefaults.standard.removeObject(forKey: notifiedPRsKey)
    }

    // MARK: - Notification Sending

    func sendOverdueNotification(for pr: PullRequest) async throws {
        guard isEnabled() else {
            throw SlackNotificationError.disabled
        }

        guard let webhookURLString = getWebhookURL(),
              let url = URL(string: webhookURLString) else {
            throw SlackNotificationError.noWebhookConfigured
        }

        // Validate URL format
        guard webhookURLString.hasPrefix("https://hooks.slack.com/services/") else {
            throw SlackNotificationError.invalidWebhookURL
        }

        let payload = buildPayload(for: pr)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                throw SlackNotificationError.networkError(NSError(domain: "", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid response"]))
            }

            guard httpResponse.statusCode == 200 else {
                let body = String(data: data, encoding: .utf8) ?? "Unknown error"
                throw SlackNotificationError.invalidResponse(statusCode: httpResponse.statusCode, body: body)
            }
        } catch let error as SlackNotificationError {
            throw error
        } catch {
            throw SlackNotificationError.networkError(error)
        }
    }

    private func buildPayload(for pr: PullRequest) -> SlackWebhookPayload {
        let threshold = UserDefaults.standard.integer(forKey: "overdueThresholdDays")

        let headerText = SlackText(
            type: "mrkdwn",
            text: "*🚨 PR Overdue Alert*"
        )

        let prText = SlackText(
            type: "mrkdwn",
            text: "*<\(pr.htmlUrl)|PR #\(pr.number): \(pr.title)>*"
        )

        let fields = [
            SlackField(type: "mrkdwn", text: "*Repository:*\n\(pr.repositoryName)"),
            SlackField(type: "mrkdwn", text: "*Author:*\n@\(pr.user.login)"),
            SlackField(type: "mrkdwn", text: "*Days Open:*\n\(pr.daysOpen) days"),
            SlackField(type: "mrkdwn", text: "*Threshold:*\n\(threshold) days")
        ]

        let blocks = [
            SlackBlock(type: "section", text: headerText, fields: nil),
            SlackBlock(type: "section", text: prText, fields: nil),
            SlackBlock(type: "section", text: nil, fields: fields),
            SlackBlock(
                type: "section",
                text: SlackText(type: "mrkdwn", text: "_This PR needs attention!_"),
                fields: nil
            )
        ]

        return SlackWebhookPayload(text: "PR Overdue Alert: #\(pr.number) - \(pr.title)", blocks: blocks)
    }

    // MARK: - Test Connection

    func testConnection() async -> Result<Void, SlackNotificationError> {
        guard let webhookURLString = getWebhookURL(),
              let url = URL(string: webhookURLString) else {
            return .failure(.noWebhookConfigured)
        }

        // Validate URL format
        guard webhookURLString.hasPrefix("https://hooks.slack.com/services/") else {
            return .failure(.invalidWebhookURL)
        }

        // Send test message
        let testPayload = SlackWebhookPayload(
            text: "Test message from GitHub PR Menu Bar",
            blocks: [
                SlackBlock(
                    type: "section",
                    text: SlackText(
                        type: "mrkdwn",
                        text: "✅ *Connection Test Successful*\n\nYour GitHub PR Menu Bar app is now connected to Slack. You will receive notifications when PRs become overdue."
                    ),
                    fields: nil
                )
            ]
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            request.httpBody = try JSONEncoder().encode(testPayload)

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                return .failure(.networkError(NSError(domain: "", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid response"])))
            }

            guard httpResponse.statusCode == 200 else {
                let body = String(data: data, encoding: .utf8) ?? "Unknown error"
                return .failure(.invalidResponse(statusCode: httpResponse.statusCode, body: body))
            }

            return .success(())
        } catch let error as SlackNotificationError {
            return .failure(error)
        } catch {
            return .failure(.networkError(error))
        }
    }
}
