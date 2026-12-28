import Foundation
import Combine

private struct CachedPRSnapshot: Codable {
    let savedAt: Date
    let viewer: GitHubUser?
    let pullRequests: [PullRequest]
}

@MainActor
final class PRDataStore: ObservableObject {
    static let shared = PRDataStore()

    @Published var currentUser: GitHubUser?
    @Published var allPRs: [PullRequest] = []
    @Published var inboxItems: [InboxItem] = []
    @Published var inboxThreads: [InboxThreadGroup] = []
    @Published var reviewPRs: [PullRequest] = []
    @Published var mineGroupedPRs: [PRGroup: [PullRequest]] = [:]
    @Published var summariesByPRId: [Int: PRReviewSummary] = [:]
    @Published var proseSummariesByPRId: [Int: String] = [:]
    @Published var summarizingPRIds: Set<Int> = []

    @Published var isInitialLoading: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var appError: AppError?
    @Published var failedRepos: [String] = []
    @Published var lastRefreshTime: Date?
    @Published var unreadInboxCount: Int = 0
    @Published var totalHiddenBotsCount: Int = 0
    @Published var prStats: PRStatsSnapshot?
    @Published var isLoadingStats: Bool = false
    @Published var statsError: AppError?

    private var refreshTimer: Timer?
    private var rateLimitBackoffUntil: Date?
    private var hasSeededNotifications = false
    private var seenNotificationEventIds: Set<String> = []
    private var previousCheckStatusByPRId: [Int: CheckStatus] = [:]
    private var previousMergedPRIds: Set<Int> = []
    private var cancellables = Set<AnyCancellable>()

    private var cacheFileURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base
            .appendingPathComponent("GitHubPRMenuBar", isDirectory: true)
            .appendingPathComponent("pr-cache.json")
    }

    private var statsCacheFileURL: URL {
        cacheFileURL.deletingLastPathComponent().appendingPathComponent("pr-stats-cache.json")
    }

    private init() {
        for group in PRGroup.allCases {
            mineGroupedPRs[group] = []
        }
        loadCache()

        // Recompute derived views immediately whenever bot classifications change
        BotClassifier.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.recomputeDerivedState()
            }
            .store(in: &cancellables)
    }

    // MARK: - Auto Refresh

    func startAutoRefresh() {
        stopAutoRefresh()
        let interval = AppSettings.shared.refreshIntervalSeconds
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh(manual: false)
            }
        }
    }

    func stopAutoRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func updateRefreshInterval() {
        startAutoRefresh()
    }

    // MARK: - Refresh

    func refresh(manual: Bool = true) async {
        // Respect rate-limit backoff automatically (spec §6)
        if !manual, let backoff = rateLimitBackoffUntil, Date() < backoff {
            AppLogger.log("Skipping scheduled refresh until rate limit resets at \(backoff)", category: "Store")
            return
        }

        if allPRs.isEmpty && lastRefreshTime == nil {
            isInitialLoading = true
        } else {
            isRefreshing = true
        }

        if manual {
            appError = nil
        }

        do {
            let result = try await GitHubAPIClient.shared.fetchPullRequests()
            rateLimitBackoffUntil = nil

            self.currentUser = result.viewer
            self.allPRs = result.pullRequests
            self.failedRepos = result.failedRepos
            self.lastRefreshTime = Date()
            self.appError = nil
            self.isInitialLoading = false
            self.isRefreshing = false

            recordSeenAuthors(from: result.pullRequests)
            recomputeDerivedState()
            saveCache()
            processNotifications(for: result.pullRequests, inbox: self.inboxItems)

            // Optional Slack webhook extra (Settings › Advanced)
            if SlackNotificationManager.shared.isEnabled() {
                await checkAndNotifySlack(result.pullRequests)
            }
        } catch let apiError as GitHubAPIError {
            self.isInitialLoading = false
            self.isRefreshing = false
            self.appError = mapError(apiError, lastUpdated: self.lastRefreshTime)
        } catch {
            self.isInitialLoading = false
            self.isRefreshing = false
            self.appError = .network(error.localizedDescription)
        }
    }

    func refreshStatsIfNeeded(force: Bool = false) async {
        guard !isLoadingStats else { return }

        if !force {
            if let backoff = rateLimitBackoffUntil, Date() < backoff {
                return
            }
            if let existing = prStats,
               Date().timeIntervalSince(existing.fetchedAt) < 15 * 60,
               currentUser == nil || existing.login.caseInsensitiveCompare(currentUser?.login ?? "") == .orderedSame {
                return
            }
        }

        isLoadingStats = true
        if force {
            statsError = nil
        }

        do {
            let snapshot = try await GitHubAPIClient.shared.fetchAuthoredPRHistory()
            self.prStats = snapshot
            self.statsError = nil
            self.isLoadingStats = false
            saveStatsCache(snapshot)
        } catch let apiError as GitHubAPIError {
            self.isLoadingStats = false
            self.statsError = mapError(apiError, lastUpdated: self.prStats?.fetchedAt)
        } catch {
            self.isLoadingStats = false
            self.statsError = .network(error.localizedDescription)
        }
    }

    private func mapError(_ apiError: GitHubAPIError, lastUpdated: Date?) -> AppError {
        switch apiError {
        case .offline:
            return .offline(lastUpdated: lastUpdated)
        case .unauthorized:
            return .unauthorized
        case .noToken:
            return .noToken
        case .rateLimitExceeded(let resetAt):
            let resume = resetAt ?? Date().addingTimeInterval(60 * 15)
            self.rateLimitBackoffUntil = resume
            return .rateLimited(resetAt: resume)
        case .networkError(let err):
            return .network(err.localizedDescription)
        case .decodingError(let err):
            return .decoding(err.localizedDescription)
        case .graphQLErrors(let msgs):
            return .network(msgs.first ?? "GitHub GraphQL error")
        case .invalidURL:
            return .invalidConfiguration("Invalid GitHub host URL. Check Settings › Accounts & Repos.")
        case .unknown(let msg):
            return .network(msg)
        }
    }

    // MARK: - Derived State (Inbox, Review, Mine, Summaries)

    func recomputeDerivedState() {
        let settings = AppSettings.shared
        let classifier = BotClassifier.shared
        let currentLogin = currentUser?.login
        let currentLoginLower = currentLogin?.lowercased()
        let muted = settings.mutedPRIds
        let readIds = settings.readActivityIds

        var newSummaries: [Int: PRReviewSummary] = [:]
        var hiddenBotTotal = 0
        var newInbox: [InboxItem] = []
        var newReviewPRs: [PullRequest] = []
        var newMineGroups: [PRGroup: [PullRequest]] = [:]
        for group in PRGroup.allCases {
            newMineGroups[group] = []
        }

        for pr in allPRs {
            let summary = ReviewSummarizer.summarize(
                pr: pr,
                currentUserLogin: currentLogin,
                classifier: classifier,
                readActivityIds: readIds
            )
            newSummaries[pr.id] = summary
            hiddenBotTotal += summary.hiddenBotComments.count

            // 1. Build Inbox items (human activity only, newest first, excluding self-actions & muted PRs)
            if !muted.contains(pr.id) {
                newInbox.append(contentsOf: extractHumanInboxItems(from: pr, currentLoginLower: currentLoginLower, classifier: classifier))
            }

            // 2. Review tab: open non-draft PRs authored by others waiting for your review
            if pr.isOpen && !pr.draft && !pr.isAuthoredByCurrentUser {
                if pr.isReviewRequestedForCurrentUser || (pr.currentUserReviewState == .none && !pr.isWatchedExternalRepo) {
                    if pr.isReviewRequestedForCurrentUser {
                        newReviewPRs.append(pr)
                    }
                }
            }

            // 3. Mine tab: PRs authored by current user (or watched external open PRs grouped cleanly)
            if pr.isAuthoredByCurrentUser || pr.isWatchedExternalRepo {
                if pr.isMerged {
                    newMineGroups[.recentlyMerged, default: []].append(pr)
                } else if pr.draft && pr.isOpen {
                    newMineGroups[.drafts, default: []].append(pr)
                } else if pr.isOpen {
                    let hasChangesRequested = pr.reviewDecision == .changesRequested
                        || summary.reviewerStatuses.contains(where: { $0.state == .changesRequested })
                    let isApproved = pr.reviewDecision == .approved
                        || (summary.reviewerStatuses.contains(where: { $0.state == .approved }) && !hasChangesRequested)

                    if hasChangesRequested || summary.unresolvedThreadsWaitingOnUser > 0 {
                        newMineGroups[.returnedToYou, default: []].append(pr)
                    } else if isApproved {
                        newMineGroups[.approved, default: []].append(pr)
                    } else {
                        newMineGroups[.waitingForReviewers, default: []].append(pr)
                    }
                }
            }
        }

        // Deduplicate & sort Inbox newest first, then group one row per PR
        var seenInboxIds = Set<String>()
        let uniqueInbox = newInbox
            .sorted { $0.timestamp > $1.timestamp }
            .filter { seenInboxIds.insert($0.id).inserted }

        var eventsByPRId: [Int: [InboxItem]] = [:]
        var prOrder: [Int] = []
        for item in uniqueInbox {
            if eventsByPRId[item.prId] == nil {
                prOrder.append(item.prId)
            }
            eventsByPRId[item.prId, default: []].append(item)
        }

        let groupedThreads: [InboxThreadGroup] = prOrder.compactMap { prId in
            guard let events = eventsByPRId[prId], let latest = events.first else { return nil }
            let strongest = events.max { lhs, rhs in
                if lhs.kind.verdictPriority != rhs.kind.verdictPriority {
                    return lhs.kind.verdictPriority < rhs.kind.verdictPriority
                }
                return lhs.timestamp < rhs.timestamp
            } ?? latest

            let latestExcerpt = events.first(where: { !$0.excerpt.isEmpty && $0.excerpt != $0.prTitle })?.excerpt ?? ""
            var otherActors: [String] = []
            for ev in events.dropFirst() {
                let login = ev.actor.login
                if login.caseInsensitiveCompare(latest.actor.login) != .orderedSame,
                   !otherActors.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
                    otherActors.append(login)
                }
            }

            return InboxThreadGroup(
                prId: prId,
                prNumber: latest.prNumber,
                prTitle: latest.prTitle,
                repositoryName: latest.repositoryName,
                prUrl: latest.prUrl,
                latestItem: latest,
                strongestKind: strongest.kind,
                latestCommentExcerpt: latestExcerpt,
                otherActorLogins: otherActors,
                events: events
            )
        }

        self.summariesByPRId = newSummaries
        self.totalHiddenBotsCount = hiddenBotTotal
        self.inboxItems = uniqueInbox
        self.inboxThreads = groupedThreads
        self.reviewPRs = newReviewPRs.sorted { $0.updatedAt > $1.updatedAt }
        self.mineGroupedPRs = newMineGroups
        self.unreadInboxCount = groupedThreads.filter { thread in
            thread.activityIds.contains { !readIds.contains($0) }
        }.count
    }

    private func extractHumanInboxItems(
        from pr: PullRequest,
        currentLoginLower: String?,
        classifier: BotClassifier
    ) -> [InboxItem] {
        var items: [InboxItem] = []

        // Review request directed at current user
        if pr.isOpen && !pr.draft && pr.isReviewRequestedForCurrentUser {
            if classifier.classify(pr.user) == .human {
                items.append(
                    InboxItem(
                        id: "req-\(pr.id)-\(pr.user.login)",
                        prId: pr.id,
                        prNumber: pr.number,
                        prTitle: pr.title,
                        repositoryName: pr.repositoryName,
                        prUrl: pr.htmlUrl,
                        targetUrl: pr.htmlUrl,
                        kind: .reviewRequested,
                        actor: pr.user,
                        excerpt: pr.title,
                        timestamp: pr.updatedAt
                    )
                )
            }
        }

        // Human reviews (approvals, changes requested, review comments)
        for review in pr.reviews {
            guard classifier.classify(review.author) == .human else { continue }
            guard review.author.login.lowercased() != currentLoginLower else { continue }

            let kind: InboxItemKind
            switch review.state {
            case .approved: kind = .approved
            case .changesRequested: kind = .changesRequested
            case .commented:
                guard !ReviewSummarizer.cleanExcerpt(review.body).isEmpty else { continue }
                kind = .reviewCommented
            default:
                continue
            }

            let excerpt = ReviewSummarizer.cleanExcerpt(review.body)
            items.append(
                InboxItem(
                    id: review.id,
                    prId: pr.id,
                    prNumber: pr.number,
                    prTitle: pr.title,
                    repositoryName: pr.repositoryName,
                    prUrl: pr.htmlUrl,
                    targetUrl: review.url,
                    kind: kind,
                    actor: review.author,
                    excerpt: excerpt,
                    timestamp: review.submittedAt
                )
            )
        }

        // Human top-level PR comments
        for comment in pr.comments {
            guard classifier.classify(comment.author) == .human else { continue }
            guard comment.author.login.lowercased() != currentLoginLower else { continue }
            let excerpt = ReviewSummarizer.cleanExcerpt(comment.body)
            guard !excerpt.isEmpty else { continue }

            items.append(
                InboxItem(
                    id: comment.id,
                    prId: pr.id,
                    prNumber: pr.number,
                    prTitle: pr.title,
                    repositoryName: pr.repositoryName,
                    prUrl: pr.htmlUrl,
                    targetUrl: comment.url,
                    kind: .comment,
                    actor: comment.author,
                    excerpt: excerpt,
                    timestamp: comment.createdAt
                )
            )
        }

        // Human inline review thread comments & replies
        for thread in pr.reviewThreads {
            let userParticipatedInThread = currentLoginLower.map { login in
                thread.comments.contains { $0.author.login.lowercased() == login }
            } ?? false

            for (index, comment) in thread.comments.enumerated() {
                guard classifier.classify(comment.author) == .human else { continue }
                guard comment.author.login.lowercased() != currentLoginLower else { continue }
                let excerpt = ReviewSummarizer.cleanExcerpt(comment.body)
                guard !excerpt.isEmpty else { continue }

                let isReply = index > 0 || userParticipatedInThread
                items.append(
                    InboxItem(
                        id: comment.id,
                        prId: pr.id,
                        prNumber: pr.number,
                        prTitle: pr.title,
                        repositoryName: pr.repositoryName,
                        prUrl: pr.htmlUrl,
                        targetUrl: comment.url,
                        kind: isReply ? .threadReply : .comment,
                        actor: comment.author,
                        excerpt: excerpt,
                        timestamp: comment.createdAt
                    )
                )
            }
        }

        return items
    }

    // MARK: - Actions (Read, Mute, On-Device Summary)

    func isUnread(_ item: InboxItem) -> Bool {
        !AppSettings.shared.readActivityIds.contains(item.id)
    }

    func isUnread(_ thread: InboxThreadGroup) -> Bool {
        let readIds = AppSettings.shared.readActivityIds
        return thread.activityIds.contains { !readIds.contains($0) }
    }

    func markRead(thread: InboxThreadGroup) {
        AppSettings.shared.markRead(thread.activityIds)
        recomputeDerivedState()
    }

    func hasUnreadActivity(for prId: Int) -> Bool {
        let readIds = AppSettings.shared.readActivityIds
        return inboxItems.contains { $0.prId == prId && !readIds.contains($0.id) }
    }

    func markRead(item: InboxItem) {
        AppSettings.shared.markRead([item.id])
        recomputeDerivedState()
    }

    func markRead(prId: Int) {
        let ids = inboxItems.filter { $0.prId == prId }.map(\.id)
        let commentIds = (allPRs.first(where: { $0.id == prId })?.allComments ?? []).map(\.id)
        let reviewIds = (allPRs.first(where: { $0.id == prId })?.reviews ?? []).map(\.id)
        AppSettings.shared.markRead(ids + commentIds + reviewIds)
        recomputeDerivedState()
    }

    func markAllInboxRead() {
        let ids = inboxItems.map(\.id)
        AppSettings.shared.markRead(ids)
        recomputeDerivedState()
    }

    func toggleMute(prId: Int) {
        AppSettings.shared.toggleMute(prId: prId)
        recomputeDerivedState()
    }

    func requestOnDeviceSummary(for pr: PullRequest) {
        guard !summarizingPRIds.contains(pr.id) else { return }
        summarizingPRIds.insert(pr.id)
        Task {
            let summary = await ReviewSummarizer.generateOnDeviceProseSummary(for: pr)
            await MainActor.run {
                self.summarizingPRIds.remove(pr.id)
                if let summary {
                    self.proseSummariesByPRId[pr.id] = summary
                }
            }
        }
    }

    func pr(withId id: Int) -> PullRequest? {
        allPRs.first { $0.id == id }
    }

    var mineOpenCount: Int {
        let openGroups: [PRGroup] = [.returnedToYou, .approved, .waitingForReviewers, .drafts]
        return openGroups.reduce(0) { $0 + (mineGroupedPRs[$1]?.count ?? 0) }
    }

    // MARK: - Notifications Diffing

    private func processNotifications(for prs: [PullRequest], inbox: [InboxItem]) {
        if !hasSeededNotifications {
            seenNotificationEventIds = Set(inbox.map(\.id))
            previousCheckStatusByPRId = Dictionary(uniqueKeysWithValues: prs.map { ($0.id, $0.checkStatus) })
            previousMergedPRIds = Set(prs.filter(\.isMerged).map(\.id))
            hasSeededNotifications = true
            return
        }

        let settings = AppSettings.shared

        // 1. Human inbox notifications
        for item in inbox where !seenNotificationEventIds.contains(item.id) {
            seenNotificationEventIds.insert(item.id)
            NotificationManager.shared.enqueue(item: item)
        }

        // 2. Optional default-off notifications: CI failed, PR merged, AI review finished
        for pr in prs {
            if settings.notifyCIFailed && pr.isAuthoredByCurrentUser {
                let prev = previousCheckStatusByPRId[pr.id]
                if prev != .failure && pr.checkStatus == .failure {
                    NotificationManager.shared.notifyOptionalEvent(
                        title: "Checks failed on #\(pr.number)",
                        subtitle: pr.repositoryName,
                        body: pr.title,
                        prId: pr.id,
                        prUrl: pr.htmlUrl,
                        identifier: "ci-fail-\(pr.id)-\(pr.headSha ?? "")"
                    )
                }
            }

            if settings.notifyPRMerged && pr.isAuthoredByCurrentUser && pr.isMerged && !previousMergedPRIds.contains(pr.id) {
                NotificationManager.shared.notifyOptionalEvent(
                    title: "PR #\(pr.number) was merged",
                    subtitle: pr.repositoryName,
                    body: pr.title,
                    prId: pr.id,
                    prUrl: pr.htmlUrl,
                    identifier: "merged-\(pr.id)"
                )
            }

            if settings.notifyAIReviewFinished && pr.isAuthoredByCurrentUser {
                let aiComments = (summariesByPRId[pr.id]?.hiddenBotComments ?? []).filter { $0.classification == .aiReviewer }
                for aiComment in aiComments where !seenNotificationEventIds.contains(aiComment.id) {
                    seenNotificationEventIds.insert(aiComment.id)
                    NotificationManager.shared.notifyOptionalEvent(
                        title: "\(aiComment.authorLogin) reviewed #\(pr.number)",
                        subtitle: pr.repositoryName,
                        body: aiComment.excerpt,
                        prId: pr.id,
                        prUrl: pr.htmlUrl,
                        identifier: "ai-\(aiComment.id)"
                    )
                }
            }
        }

        previousCheckStatusByPRId = Dictionary(uniqueKeysWithValues: prs.map { ($0.id, $0.checkStatus) })
        previousMergedPRIds = Set(prs.filter(\.isMerged).map(\.id))
    }

    private func recordSeenAuthors(from prs: [PullRequest]) {
        var authors: [GitHubUser] = []
        for pr in prs {
            authors.append(pr.user)
            authors.append(contentsOf: pr.requestedReviewers)
            authors.append(contentsOf: pr.reviews.map(\.author))
            authors.append(contentsOf: pr.allComments.map(\.author))
        }
        BotClassifier.shared.recordSeen(authors)
    }

    private func checkAndNotifySlack(_ prs: [PullRequest]) async {
        let threshold = AppSettings.shared.waitingThresholdDays
        let overduePRs = prs.filter { $0.isWaitingBeyondThreshold(threshold) }
        for pr in overduePRs where SlackNotificationManager.shared.shouldNotify(for: pr) {
            do {
                try await SlackNotificationManager.shared.sendOverdueNotification(for: pr)
                SlackNotificationManager.shared.markAsNotified(prId: pr.id)
            } catch {
                AppLogger.log("Slack notify error for #\(pr.number): \(error.localizedDescription)", category: "Slack")
            }
        }
        SlackNotificationManager.shared.cleanupOldRecords(validPRIds: prs.map(\.id))
    }

    // MARK: - Offline Cache

    private func saveCache() {
        let snapshot = CachedPRSnapshot(savedAt: Date(), viewer: currentUser, pullRequests: allPRs)
        let url = cacheFileURL
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: .atomic)
            } catch {
                AppLogger.log("Failed to save PR cache: \(error.localizedDescription)", category: "Cache")
            }
        }
    }

    private func loadCache() {
        loadStatsCache()
        guard let data = try? Data(contentsOf: cacheFileURL),
              let snapshot = try? JSONDecoder().decode(CachedPRSnapshot.self, from: data) else {
            return
        }
        self.currentUser = snapshot.viewer
        self.allPRs = snapshot.pullRequests
        self.lastRefreshTime = snapshot.savedAt
        recomputeDerivedState()
    }

    private func saveStatsCache(_ snapshot: PRStatsSnapshot) {
        let url = statsCacheFileURL
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: .atomic)
            } catch {
                AppLogger.log("Failed to save PR stats cache: \(error.localizedDescription)", category: "Cache")
            }
        }
    }

    private func loadStatsCache() {
        guard let data = try? Data(contentsOf: statsCacheFileURL),
              let snapshot = try? JSONDecoder().decode(PRStatsSnapshot.self, from: data) else {
            return
        }
        self.prStats = snapshot
    }

    func resetAllData() {
        allPRs = []
        inboxItems = []
        inboxThreads = []
        reviewPRs = []
        for group in PRGroup.allCases { mineGroupedPRs[group] = [] }
        summariesByPRId = [:]
        proseSummariesByPRId = [:]
        currentUser = nil
        lastRefreshTime = nil
        appError = nil
        failedRepos = []
        unreadInboxCount = 0
        totalHiddenBotsCount = 0
        prStats = nil
        isLoadingStats = false
        statsError = nil
        hasSeededNotifications = false
        try? FileManager.default.removeItem(at: cacheFileURL)
        try? FileManager.default.removeItem(at: statsCacheFileURL)
    }
}
