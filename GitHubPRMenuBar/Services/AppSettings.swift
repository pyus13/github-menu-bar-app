import Foundation
import Combine
import ServiceManagement

enum AuthMethod: String, Codable {
    case ghCLI = "gh_cli"
    case personalAccessToken = "pat"
    case deviceFlow = "device"

    var displayName: String {
        switch self {
        case .ghCLI:
            return "GitHub CLI (gh)"
        case .personalAccessToken:
            return "Personal Access Token"
        case .deviceFlow:
            return "GitHub OAuth"
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    // MARK: - Keys
    private enum Keys {
        static let authMethod = "authMethod"
        static let enterpriseHost = "enterpriseHost"
        static let oauthClientID = "oauthClientID"
        static let githubAppSlug = "githubAppSlug"
        static let refreshIntervalMinutes = "refreshIntervalMinutes"
        static let waitingThresholdDays = "overdueThresholdDays"
        static let maxOpenPRs = "maxOpenPRs"
        static let maxMergedPRs = "maxMergedPRs"
        static let showMenuBarCount = "showMenuBarCount"
        static let enableDebugLogging = "enableDebugLogging"
        static let includedRepositories = "selectedRepositories"
        static let excludedRepositories = "excludedRepositories"
        static let watchedPublicRepositories = "watchedPublicRepositories"
        static let mutedPRIds = "mutedPRIds"
        static let readActivityIds = "readActivityIds"
        static let seededActivityIds = "seededActivityIds"
        static let hasCompletedSetup = "hasCompletedSetup"

        // Software updates
        static let autoCheckForUpdates = "autoCheckForUpdates"
        static let autoInstallUpdates = "autoInstallUpdates"
        static let skippedUpdateVersion = "skippedUpdateVersion"
        static let lastNotifiedUpdateVersion = "lastNotifiedUpdateVersion"
        static let justUpdatedToVersion = "justUpdatedToVersion"

        // Notification preferences
        static let notificationsEnabled = "nativeNotificationsEnabled"
        static let notifyHumanComment = "notifyHumanComment"
        static let notifyThreadReply = "notifyThreadReply"
        static let notifyReviewRequested = "notifyReviewRequested"
        static let notifyApproved = "notifyApproved"
        static let notifyChangesRequested = "notifyChangesRequested"
        static let notifyCIFailed = "notifyCIFailed"
        static let notifyPRMerged = "notifyPRMerged"
        static let notifyAIReviewFinished = "notifyAIReviewFinished"
        static let quietHoursEnabled = "quietHoursEnabled"
        static let quietHoursStartHour = "quietHoursStartHour"
        static let quietHoursEndHour = "quietHoursEndHour"
    }

    // MARK: - General
    @Published var refreshIntervalMinutes: Int {
        didSet { defaults.set(refreshIntervalMinutes, forKey: Keys.refreshIntervalMinutes) }
    }

    @Published var waitingThresholdDays: Int {
        didSet { defaults.set(waitingThresholdDays, forKey: Keys.waitingThresholdDays) }
    }

    @Published var maxOpenPRs: Int {
        didSet { defaults.set(maxOpenPRs, forKey: Keys.maxOpenPRs) }
    }

    @Published var maxMergedPRs: Int {
        didSet { defaults.set(maxMergedPRs, forKey: Keys.maxMergedPRs) }
    }

    @Published var showMenuBarCount: Bool {
        didSet { defaults.set(showMenuBarCount, forKey: Keys.showMenuBarCount) }
    }

    @Published var enableDebugLogging: Bool {
        didSet { defaults.set(enableDebugLogging, forKey: Keys.enableDebugLogging) }
    }

    @Published var launchAtLogin: Bool = false

    // MARK: - Auth & Enterprise
    @Published var authMethod: AuthMethod {
        didSet { defaults.set(authMethod.rawValue, forKey: Keys.authMethod) }
    }

    /// Empty means github.com; otherwise hostname like "github.mycompany.com"
    @Published var enterpriseHost: String {
        didSet { defaults.set(Self.normalizedHost(enterpriseHost), forKey: Keys.enterpriseHost) }
    }

    /// Optional OAuth App client ID (can be injected via Info.plist or overridden in Settings)
    @Published var customOAuthClientID: String {
        didSet { defaults.set(customOAuthClientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.oauthClientID) }
    }

    @Published var hasCompletedSetup: Bool {
        didSet { defaults.set(hasCompletedSetup, forKey: Keys.hasCompletedSetup) }
    }

    // MARK: - Repositories
    @Published var includedRepositories: Set<String> {
        didSet { defaults.set(Array(includedRepositories).sorted(), forKey: Keys.includedRepositories) }
    }

    @Published var excludedRepositories: Set<String> {
        didSet { defaults.set(Array(excludedRepositories).sorted(), forKey: Keys.excludedRepositories) }
    }

    @Published var watchedPublicRepositories: [String] {
        didSet { defaults.set(watchedPublicRepositories, forKey: Keys.watchedPublicRepositories) }
    }

    // MARK: - Read & Muted State
    @Published var mutedPRIds: Set<Int> {
        didSet { defaults.set(Array(mutedPRIds), forKey: Keys.mutedPRIds) }
    }

    @Published var readActivityIds: Set<String> {
        didSet {
            // Cap stored IDs to prevent unbounded growth
            let trimmed = readActivityIds.count > 2000 ? Array(readActivityIds.suffix(1500)) : Array(readActivityIds)
            defaults.set(trimmed, forKey: Keys.readActivityIds)
        }
    }

    // MARK: - Native Notifications
    @Published var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Keys.notificationsEnabled) }
    }

    @Published var notifyHumanComment: Bool {
        didSet { defaults.set(notifyHumanComment, forKey: Keys.notifyHumanComment) }
    }

    @Published var notifyThreadReply: Bool {
        didSet { defaults.set(notifyThreadReply, forKey: Keys.notifyThreadReply) }
    }

    @Published var notifyReviewRequested: Bool {
        didSet { defaults.set(notifyReviewRequested, forKey: Keys.notifyReviewRequested) }
    }

    @Published var notifyApproved: Bool {
        didSet { defaults.set(notifyApproved, forKey: Keys.notifyApproved) }
    }

    @Published var notifyChangesRequested: Bool {
        didSet { defaults.set(notifyChangesRequested, forKey: Keys.notifyChangesRequested) }
    }

    @Published var notifyCIFailed: Bool {
        didSet { defaults.set(notifyCIFailed, forKey: Keys.notifyCIFailed) }
    }

    @Published var notifyPRMerged: Bool {
        didSet { defaults.set(notifyPRMerged, forKey: Keys.notifyPRMerged) }
    }

    @Published var notifyAIReviewFinished: Bool {
        didSet { defaults.set(notifyAIReviewFinished, forKey: Keys.notifyAIReviewFinished) }
    }

    @Published var quietHoursEnabled: Bool {
        didSet { defaults.set(quietHoursEnabled, forKey: Keys.quietHoursEnabled) }
    }

    @Published var quietHoursStartHour: Int {
        didSet { defaults.set(quietHoursStartHour, forKey: Keys.quietHoursStartHour) }
    }

    @Published var quietHoursEndHour: Int {
        didSet { defaults.set(quietHoursEndHour, forKey: Keys.quietHoursEndHour) }
    }

    // MARK: - Software Updates
    @Published var autoCheckForUpdates: Bool {
        didSet { defaults.set(autoCheckForUpdates, forKey: Keys.autoCheckForUpdates) }
    }

    @Published var autoInstallUpdates: Bool {
        didSet { defaults.set(autoInstallUpdates, forKey: Keys.autoInstallUpdates) }
    }

    @Published var skippedUpdateVersion: String {
        didSet { defaults.set(skippedUpdateVersion, forKey: Keys.skippedUpdateVersion) }
    }

    var lastNotifiedUpdateVersion: String {
        get { defaults.string(forKey: Keys.lastNotifiedUpdateVersion) ?? "" }
        set { defaults.set(newValue, forKey: Keys.lastNotifiedUpdateVersion) }
    }

    var justUpdatedToVersion: String {
        get { defaults.string(forKey: Keys.justUpdatedToVersion) ?? "" }
        set { defaults.set(newValue, forKey: Keys.justUpdatedToVersion) }
    }

    // MARK: - Derived URLs & Config

    var effectiveHost: String {
        let host = Self.normalizedHost(enterpriseHost)
        return host.isEmpty ? "github.com" : host
    }

    var webBaseURL: String {
        "https://\(effectiveHost)"
    }

    var restAPIBaseURL: String {
        if effectiveHost == "github.com" {
            return "https://api.github.com"
        }
        return "https://\(effectiveHost)/api/v3"
    }

    var graphQLEndpointURL: String {
        if effectiveHost == "github.com" {
            return "https://api.github.com/graphql"
        }
        return "https://\(effectiveHost)/api/graphql"
    }

    var effectiveOAuthClientID: String? {
        let custom = customOAuthClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        if let plistValue = Bundle.main.object(forInfoDictionaryKey: "GitHubOAuthClientID") as? String,
           !plistValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !plistValue.hasPrefix("$(") {
            return plistValue
        }
        return nil
    }

    var refreshIntervalSeconds: TimeInterval {
        TimeInterval(max(1, refreshIntervalMinutes) * 60)
    }

    var isInQuietHours: Bool {
        guard quietHoursEnabled else { return false }
        let hour = Calendar.current.component(.hour, from: Date())
        if quietHoursStartHour == quietHoursEndHour {
            return false
        } else if quietHoursStartHour < quietHoursEndHour {
            return hour >= quietHoursStartHour && hour < quietHoursEndHour
        } else {
            // Spans midnight (e.g., 22:00 to 08:00)
            return hour >= quietHoursStartHour || hour < quietHoursEndHour
        }
    }

    private init() {
        // Default refresh interval: 2 minutes (per design spec §8)
        if let savedMinutes = defaults.object(forKey: Keys.refreshIntervalMinutes) as? Int, savedMinutes > 0 {
            refreshIntervalMinutes = savedMinutes
        } else if let legacySeconds = defaults.object(forKey: "refreshInterval") as? Double, legacySeconds > 0 {
            refreshIntervalMinutes = max(1, Int(legacySeconds / 60))
        } else {
            refreshIntervalMinutes = 2
        }

        // Fix default bug: unset key should default to 3 days, while explicit 0 disables
        if let savedThreshold = defaults.object(forKey: Keys.waitingThresholdDays) as? Int {
            waitingThresholdDays = savedThreshold
        } else {
            waitingThresholdDays = 3
        }

        if let savedOpen = defaults.object(forKey: Keys.maxOpenPRs) as? Int, savedOpen > 0 {
            maxOpenPRs = savedOpen
        } else {
            maxOpenPRs = 30
        }

        // Fix default bug: unset key should default to 20, while explicit 0 disables
        if let savedMerged = defaults.object(forKey: Keys.maxMergedPRs) as? Int {
            maxMergedPRs = max(0, savedMerged)
        } else {
            maxMergedPRs = 20
        }

        showMenuBarCount = defaults.object(forKey: Keys.showMenuBarCount) as? Bool ?? false
        enableDebugLogging = defaults.bool(forKey: Keys.enableDebugLogging)

        if let savedMethod = defaults.string(forKey: Keys.authMethod),
           let parsed = AuthMethod(rawValue: savedMethod) {
            authMethod = parsed
        } else {
            authMethod = .personalAccessToken
        }

        enterpriseHost = defaults.string(forKey: Keys.enterpriseHost) ?? ""
        customOAuthClientID = defaults.string(forKey: Keys.oauthClientID) ?? ""
        hasCompletedSetup = defaults.bool(forKey: Keys.hasCompletedSetup)

        includedRepositories = Set(defaults.stringArray(forKey: Keys.includedRepositories) ?? [])
        excludedRepositories = Set(defaults.stringArray(forKey: Keys.excludedRepositories) ?? [])
        watchedPublicRepositories = defaults.stringArray(forKey: Keys.watchedPublicRepositories) ?? []

        mutedPRIds = Set((defaults.array(forKey: Keys.mutedPRIds) as? [Int]) ?? [])
        readActivityIds = Set(defaults.stringArray(forKey: Keys.readActivityIds) ?? [])

        notificationsEnabled = defaults.object(forKey: Keys.notificationsEnabled) as? Bool ?? true
        notifyHumanComment = defaults.object(forKey: Keys.notifyHumanComment) as? Bool ?? true
        notifyThreadReply = defaults.object(forKey: Keys.notifyThreadReply) as? Bool ?? true
        notifyReviewRequested = defaults.object(forKey: Keys.notifyReviewRequested) as? Bool ?? true
        notifyApproved = defaults.object(forKey: Keys.notifyApproved) as? Bool ?? true
        notifyChangesRequested = defaults.object(forKey: Keys.notifyChangesRequested) as? Bool ?? true
        notifyCIFailed = defaults.object(forKey: Keys.notifyCIFailed) as? Bool ?? false
        notifyPRMerged = defaults.object(forKey: Keys.notifyPRMerged) as? Bool ?? false
        notifyAIReviewFinished = defaults.object(forKey: Keys.notifyAIReviewFinished) as? Bool ?? false

        quietHoursEnabled = defaults.bool(forKey: Keys.quietHoursEnabled)
        quietHoursStartHour = defaults.object(forKey: Keys.quietHoursStartHour) as? Int ?? 22
        quietHoursEndHour = defaults.object(forKey: Keys.quietHoursEndHour) as? Int ?? 8

        autoCheckForUpdates = defaults.object(forKey: Keys.autoCheckForUpdates) as? Bool ?? true
        autoInstallUpdates = defaults.bool(forKey: Keys.autoInstallUpdates)
        skippedUpdateVersion = defaults.string(forKey: Keys.skippedUpdateVersion) ?? ""

        syncLaunchAtLoginState()
    }

    // MARK: - Launch at Login

    func syncLaunchAtLoginState() {
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            AppLogger.log("Failed to toggle Launch at Login: \(error.localizedDescription)", category: "Settings")
            syncLaunchAtLoginState()
        }
    }

    // MARK: - Helpers

    func toggleMute(prId: Int) {
        if mutedPRIds.contains(prId) {
            mutedPRIds.remove(prId)
        } else {
            mutedPRIds.insert(prId)
        }
    }

    func markRead(_ activityIds: [String]) {
        guard !activityIds.isEmpty else { return }
        readActivityIds.formUnion(activityIds)
    }

    func addWatchedPublicRepo(_ rawInput: String) -> String? {
        guard let normalized = Self.parseOwnerRepo(from: rawInput) else { return nil }
        if !watchedPublicRepositories.contains(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }) {
            watchedPublicRepositories.append(normalized)
        }
        return normalized
    }

    func removeWatchedPublicRepo(_ repo: String) {
        watchedPublicRepositories.removeAll { $0.caseInsensitiveCompare(repo) == .orderedSame }
    }

    static func parseOwnerRepo(from raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        // Strip scheme & host if full URL pasted (e.g. https://github.com/owner/repo/pulls)
        if let url = URL(string: cleaned), let host = url.host, !host.isEmpty {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 2 else { return nil }
            let owner = parts[0]
            let repo = parts[1].replacingOccurrences(of: ".git", with: "")
            return "\(owner)/\(repo)"
        }

        cleaned = cleaned.replacingOccurrences(of: ".git", with: "")
        let parts = cleaned.split(separator: "/").map(String.init)
        guard parts.count == 2,
              !parts[0].isEmpty,
              !parts[1].isEmpty,
              !parts[0].contains(" "),
              !parts[1].contains(" ") else {
            return nil
        }
        return "\(parts[0])/\(parts[1])"
    }

    static func normalizedHost(_ raw: String) -> String {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        host = host.replacingOccurrences(of: "https://", with: "")
        host = host.replacingOccurrences(of: "http://", with: "")
        if let slashIndex = host.firstIndex(of: "/") {
            host = String(host[..<slashIndex])
        }
        return host
    }
}
