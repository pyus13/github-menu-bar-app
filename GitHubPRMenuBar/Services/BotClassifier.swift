import Foundation
import Combine

struct SeenAuthorRecord: Codable, Identifiable, Hashable {
    var id: String { login.lowercased() }
    let login: String
    let typeName: String?
    var lastSeenAt: Date
}

final class BotClassifier: ObservableObject {
    static let shared = BotClassifier()

    private let overridesKey = "botClassifierOverrides"
    private let seenAuthorsKey = "botClassifierSeenAuthors"
    private let defaults = UserDefaults.standard

    static let defaultAutomationLogins: Set<String> = [
        "github-actions",
        "dependabot",
        "dependabot-preview",
        "renovate",
        "codecov",
        "sonarcloud",
        "vercel",
        "netlify",
        "changeset-bot",
        "linear",
        "sentry",
        "sentry-io",
        "mergify",
        "snyk-bot",
        "circleci",
        "buildkite",
        "graphite-app",
        "kodiak",
        "bors",
        "greenkeeper",
        "imgbot",
        "allcontributors",
        "stale"
    ]

    static let defaultAIReviewerLogins: Set<String> = [
        "coderabbitai",
        "copilot-pull-request-reviewer",
        "copilot",
        "claude",
        "gemini-code-assist",
        "cursor",
        "sourcery",
        "sourcery-ai",
        "greptile-apps",
        "ellipsis-dev",
        "qodo-merge-pro",
        "codiumai",
        "devin-ai-integration"
    ]

    @Published private(set) var overrides: [String: AuthorClassification] = [:]
    @Published private(set) var seenAuthors: [String: SeenAuthorRecord] = [:]

    private var cache: [String: AuthorClassification] = [:]

    private init() {
        loadPersistedState()
    }

    // MARK: - Classification

    func classify(_ user: GitHubUser) -> AuthorClassification {
        let key = normalizedLogin(user.login)

        // 1. User explicit override always wins
        if let override = overrides[key] {
            return override
        }

        // 2. Cached result
        if let cached = cache[key] {
            return cached
        }

        let result = defaultClassification(login: user.login, typeName: user.typeName)
        cache[key] = result
        return result
    }

    func classify(login: String, typeName: String? = nil) -> AuthorClassification {
        let key = normalizedLogin(login)
        if let override = overrides[key] {
            return override
        }
        if let cached = cache[key] {
            return cached
        }
        let result = defaultClassification(login: login, typeName: typeName)
        cache[key] = result
        return result
    }

    func defaultClassification(login: String, typeName: String? = nil) -> AuthorClassification {
        let lowered = login.lowercased()
        let stripped = normalizedLogin(login)

        // Check AI reviewers first because many AI reviewers are GitHub Apps (typeName == "Bot" or "[bot]")
        if Self.defaultAIReviewerLogins.contains(stripped) || Self.defaultAIReviewerLogins.contains(lowered) {
            return .aiReviewer
        }

        // Automation checks: GraphQL __typename / REST type == "Bot", "[bot]" suffix, or built-in list
        if typeName?.lowercased() == "bot" || lowered.hasSuffix("[bot]") || Self.defaultAutomationLogins.contains(stripped) {
            return .automation
        }

        return .human
    }

    // MARK: - Recording Seen Authors (30-day rolling window)

    func recordSeen(_ users: [GitHubUser]) {
        let now = Date()
        var changed = false

        for user in users where !user.login.isEmpty {
            let key = normalizedLogin(user.login)
            if var existing = seenAuthors[key] {
                if now.timeIntervalSince(existing.lastSeenAt) > 3600 {
                    existing.lastSeenAt = now
                    seenAuthors[key] = existing
                    changed = true
                }
            } else {
                seenAuthors[key] = SeenAuthorRecord(
                    login: user.login,
                    typeName: user.typeName,
                    lastSeenAt: now
                )
                changed = true
            }
        }

        // Prune records older than 30 days
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let beforeCount = seenAuthors.count
        seenAuthors = seenAuthors.filter { $0.value.lastSeenAt >= cutoff }
        if seenAuthors.count != beforeCount {
            changed = true
        }

        if changed {
            saveSeenAuthors()
        }
    }

    // MARK: - User Overrides

    func setClassification(_ classification: AuthorClassification, for login: String, typeName: String? = nil) {
        let key = normalizedLogin(login)
        guard !key.isEmpty else { return }

        if seenAuthors[key] == nil {
            seenAuthors[key] = SeenAuthorRecord(login: login, typeName: typeName, lastSeenAt: Date())
            saveSeenAuthors()
        }

        let fallback = defaultClassification(login: login, typeName: typeName)
        if classification == fallback {
            overrides.removeValue(forKey: key)
        } else {
            overrides[key] = classification
        }

        cache[key] = classification
        saveOverrides()
        objectWillChange.send()
    }

    func resetDefaults() {
        overrides.removeAll()
        cache.removeAll()
        defaults.removeObject(forKey: overridesKey)
        objectWillChange.send()
    }

    /// All logins to display in Settings › Bots: seen in last 30 days + overrides + defaults
    func allKnownLogins() -> [SeenAuthorRecord] {
        var combined: [String: SeenAuthorRecord] = seenAuthors

        for key in overrides.keys where combined[key] == nil {
            combined[key] = SeenAuthorRecord(login: key, typeName: nil, lastSeenAt: Date.distantPast)
        }
        for login in Self.defaultAIReviewerLogins where combined[login] == nil {
            combined[login] = SeenAuthorRecord(login: login, typeName: "Bot", lastSeenAt: Date.distantPast)
        }
        for login in Self.defaultAutomationLogins where combined[login] == nil {
            combined[login] = SeenAuthorRecord(login: login, typeName: "Bot", lastSeenAt: Date.distantPast)
        }

        return combined.values.sorted { lhs, rhs in
            if lhs.lastSeenAt != rhs.lastSeenAt {
                return lhs.lastSeenAt > rhs.lastSeenAt
            }
            return lhs.login.lowercased() < rhs.login.lowercased()
        }
    }

    // MARK: - Helpers & Persistence

    func normalizedLogin(_ login: String) -> String {
        var cleaned = login.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.hasSuffix("[bot]") {
            cleaned = String(cleaned.dropLast(5))
        }
        return cleaned
    }

    private func loadPersistedState() {
        if let data = defaults.data(forKey: overridesKey),
           let decoded = try? JSONDecoder().decode([String: AuthorClassification].self, from: data) {
            overrides = decoded
        }

        if let data = defaults.data(forKey: seenAuthorsKey),
           let decoded = try? JSONDecoder().decode([String: SeenAuthorRecord].self, from: data) {
            let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
            seenAuthors = decoded.filter { $0.value.lastSeenAt >= cutoff }
        }
    }

    private func saveOverrides() {
        if let data = try? JSONEncoder().encode(overrides) {
            defaults.set(data, forKey: overridesKey)
        }
    }

    private func saveSeenAuthors() {
        if let data = try? JSONEncoder().encode(seenAuthors) {
            defaults.set(data, forKey: seenAuthorsKey)
        }
    }
}
