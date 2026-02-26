import Foundation
import Combine

class PRDataStore: ObservableObject {
    static let shared = PRDataStore()

    @Published var groupedPRs: [PRGroup: [PullRequest]] = [:]
    @Published var isLoading: Bool = false
    @Published var error: String?
    @Published var lastRefreshTime: Date?
    @Published var hasOverduePRs: Bool = false
    @Published var currentUser: GitHubUser?

    private var refreshTimer: Timer?
    private var refreshInterval: TimeInterval {
        UserDefaults.standard.double(forKey: "refreshInterval").isZero ? 300 : UserDefaults.standard.double(forKey: "refreshInterval")
    }

    private init() {
        initializeGroups()
    }

    private func initializeGroups() {
        for group in PRGroup.allCases {
            groupedPRs[group] = []
        }
    }

    func startAutoRefresh() {
        stopAutoRefresh()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task {
                await self?.refresh()
            }
        }
    }

    func stopAutoRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func updateRefreshInterval(_ interval: TimeInterval) {
        UserDefaults.standard.set(interval, forKey: "refreshInterval")
        startAutoRefresh()
    }

    func refresh() async {
        await MainActor.run {
            isLoading = true
            error = nil
        }

        do {
            let prs = try await GitHubAPIClient.shared.fetchPullRequests()
            let grouped = groupPullRequests(prs)

            await MainActor.run {
                self.groupedPRs = grouped
                self.lastRefreshTime = Date()
                self.isLoading = false

                // Check if there are any overdue PRs
                self.hasOverduePRs = prs.contains { $0.isOverdue }
            }

            if let user = try? await GitHubAPIClient.shared.getCurrentUser() {
                await MainActor.run { self.currentUser = user }
            }

            // Check for newly overdue PRs and send Slack notifications
            if SlackNotificationManager.shared.isEnabled() {
                await checkAndNotifyOverduePRs(prs)
            }
        } catch let apiError as GitHubAPIError {
            await MainActor.run {
                self.isLoading = false
                switch apiError {
                case .unauthorized:
                    print("❌ PRDataStore: Unauthorized - token invalid or expired")
                    self.error = "Invalid or expired token. Please update your token in settings."
                case .rateLimitExceeded:
                    print("❌ PRDataStore: Rate limit exceeded")
                    self.error = "GitHub API rate limit exceeded. Please try again later."
                case .noToken:
                    print("❌ PRDataStore: No token found")
                    self.error = "No token found. Please configure your token in settings."
                case .networkError(let error):
                    print("❌ PRDataStore: Network error - \(error.localizedDescription)")
                    self.error = "Network error: \(error.localizedDescription)"
                case .decodingError(let error):
                    print("❌ PRDataStore: Decoding error - \(error)")
                    self.error = "Failed to parse GitHub response. Please try again."
                case .invalidURL:
                    print("❌ PRDataStore: Invalid URL")
                    self.error = "Invalid API URL."
                case .unknown:
                    print("❌ PRDataStore: Unknown error")
                    self.error = "An unknown error occurred. Please try again."
                }
            }
        } catch {
            print("❌ PRDataStore: Unexpected error - \(error)")
            await MainActor.run {
                self.isLoading = false
                self.error = "Failed to fetch PRs: \(error.localizedDescription)"
            }
        }
    }

    private func checkAndNotifyOverduePRs(_ prs: [PullRequest]) async {
        // Filter for overdue and open PRs
        let overduePRs = prs.filter { $0.isOverdue && $0.state == "open" }

        guard !overduePRs.isEmpty else {
            return
        }

        // Check if we have any PRs that need notification
        let unnotifiedPRs = overduePRs.filter { pr in
            let notifiedPRs = SlackNotificationManager.shared.loadNotifiedPRsForCheck()
            return notifiedPRs[pr.id] == nil
        }

        if !unnotifiedPRs.isEmpty {
            let calendar = Calendar.current
            let now = Date()
            let weekday = calendar.component(.weekday, from: now)
            let hour = calendar.component(.hour, from: now)
            let dayName = calendar.weekdaySymbols[weekday - 1]

            if weekday < 2 || weekday > 5 {
                print("⏸️  Slack notifications skipped: Weekend (\(dayName)). Will send Mon-Thu at 9 AM.")
            } else if hour != 9 || calendar.component(.minute, from: now) >= 10 {
                let formatter = DateFormatter()
                formatter.timeStyle = .short
                print("⏸️  Slack notifications skipped: Outside notification window (current: \(formatter.string(from: now))). Will send Mon-Thu at 9:00 AM.")
            }
        }

        for pr in overduePRs {
            // Check if we should notify about this PR (checks both time and notification history)
            if SlackNotificationManager.shared.shouldNotify(for: pr) {
                do {
                    try await SlackNotificationManager.shared.sendOverdueNotification(for: pr)
                    SlackNotificationManager.shared.markAsNotified(prId: pr.id)
                    print("✅ Sent Slack notification for PR #\(pr.number): \(pr.title)")
                } catch {
                    print("❌ Failed to send Slack notification for PR #\(pr.number): \(error.localizedDescription)")
                }
            }
        }

        // Clean up notification records for PRs that no longer exist
        let validPRIds = prs.map { $0.id }
        SlackNotificationManager.shared.cleanupOldRecords(validPRIds: validPRIds)
    }

    private func groupPullRequests(_ prs: [PullRequest]) -> [PRGroup: [PullRequest]] {
        var grouped: [PRGroup: [PullRequest]] = [:]

        // Initialize all groups
        for group in PRGroup.allCases {
            grouped[group] = []
        }

        var notGrouped: [PullRequest] = []

        for pr in prs {
            // Drafts
            if pr.draft {
                grouped[.drafts, default: []].append(pr)
                continue
            }

            // Merged PRs
            if pr.state == "closed" && pr.mergedAt != nil {
                grouped[.mergingAndMerged, default: []].append(pr)
                continue
            }

            // PRs authored by current user
            if pr.isAuthoredByCurrentUser {
                grouped[.waitingForReviewers, default: []].append(pr)
            } else {
                // PRs where current user is a reviewer
                if pr.isAssignedToCurrentUser {
                    if pr.reviewState == .none {
                        grouped[.needsYourReview, default: []].append(pr)
                    } else if pr.reviewState == .approved {
                        grouped[.approved, default: []].append(pr)
                    } else if pr.reviewState == .changesRequested {
                        grouped[.waitingForAuthor, default: []].append(pr)
                    } else {
                        grouped[.needsYourReview, default: []].append(pr)
                    }
                } else {
                    notGrouped.append(pr)
                }
            }
        }

        // Build debug output
        var debugOutput = "\n📋 GROUPING RESULTS:\n"
        for group in PRGroup.allCases {
            if let prs = grouped[group], !prs.isEmpty {
                debugOutput += "  \(group.displayName): \(prs.count) PR\(prs.count == 1 ? "" : "s")\n"
                for pr in prs {
                    debugOutput += "    - #\(pr.number): \(pr.title)\n"
                }
            }
        }

        if !notGrouped.isEmpty {
            debugOutput += "\n⚠️  NOT GROUPED (\(notGrouped.count)):\n"
            for pr in notGrouped {
                let reviewers = pr.requestedReviewers?.map { $0.login }.joined(separator: ", ") ?? "none"
                debugOutput += "    ❌ #\(pr.number): \(pr.title)\n"
                debugOutput += "       Repo: \(pr.repositoryName)\n"
                debugOutput += "       Author: \(pr.user.login)\n"
                debugOutput += "       Requested reviewers: [\(reviewers)]\n"
                debugOutput += "       Why: Not authored by you AND not in requested_reviewers\n\n"
            }
        }

        debugOutput += String(repeating: "=", count: 80) + "\n"

        // Print to console
        print(debugOutput)

        // Also write to file
        writeDebugLog(debugOutput)

        return grouped
    }

    func getPRCount(for group: PRGroup) -> Int {
        return groupedPRs[group]?.count ?? 0
    }

    /// Recalculate overdue status from existing PRs (without fetching new data)
    /// This is called periodically to update the menu bar icon as PRs become overdue
    func updateOverdueStatus() {
        // Flatten all PRs from all groups
        let allPRs = groupedPRs.values.flatMap { $0 }

        // Check if any PR is currently overdue
        let hasOverdue = allPRs.contains { $0.isOverdue }

        // Update published property on main thread
        DispatchQueue.main.async { [weak self] in
            self?.hasOverduePRs = hasOverdue
        }
    }

    private func writeDebugLog(_ content: String) {
        // Check if debug logging is enabled
        guard UserDefaults.standard.bool(forKey: "enableDebugLogging") else {
            return
        }

        let logPath = NSHomeDirectory() + "/Desktop/GitHubPRMenuBar-debug.log"

        do {
            if FileManager.default.fileExists(atPath: logPath) {
                let fileHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: logPath))
                fileHandle.seekToEndOfFile()
                if let data = content.data(using: .utf8) {
                    fileHandle.write(data)
                }
                fileHandle.closeFile()
            } else {
                // First time - write header
                let timestamp = ISO8601DateFormatter().string(from: Date())
                let header = """
                ================================================================================
                GitHub PR Menu Bar Debug Log
                Timestamp: \(timestamp)
                ================================================================================

                """
                let fullContent = header + content
                try fullContent.write(toFile: logPath, atomically: true, encoding: .utf8)
            }
            print("📝 Debug log written to: \(logPath)")
        } catch {
            print("❌ Failed to write debug log: \(error)")
        }
    }
}
