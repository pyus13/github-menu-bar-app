import SwiftUI
import AppKit

@MainActor
enum ScreenshotRenderer {
    static func renderAll(to directoryPath: String) async {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let store = PRDataStore.shared
        let settings = AppSettings.shared

        // Save/restore read IDs and stats so preview rendering never mutates real user state
        let savedReadIds = settings.readActivityIds
        let savedStats = store.prStats
        let savedStatsError = store.statsError
        defer {
            settings.readActivityIds = savedReadIds
            store.prStats = savedStats
            store.statsError = savedStatsError
        }

        populateSampleData(into: store, settings: settings)

        // Log the exact VoiceOver / Accessibility label for Inbox row 2 (index 1)
        if store.inboxThreads.count > 1 {
            let row2 = store.inboxThreads[1]
            let row2PR = store.pr(withId: row2.prId)
            let row2Unread = store.isUnread(row2)
            let label = InboxRowView.accessibilityLabel(for: row2, pr: row2PR, isUnread: row2Unread)
            let captionURL = dirURL.appendingPathComponent("voiceover_row2.txt")
            try? label.write(to: captionURL, atomically: true, encoding: .utf8)
        }

        let scenarios: [(name: String, width: CGFloat, maxHeight: CGFloat, builder: () -> AnyView)] = [
            ("inbox", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .inbox))
            }),
            ("inbox_focus_row2", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .inbox, initialSelectedRowIndex: 1))
            }),
            ("inbox_expanded", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .inbox, initialExpandedPRIds: [3021]))
            }),
            ("review", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .review))
            }),
            ("mine", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .mine))
            }),
            ("mine_expanded", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .mine, initialExpandedPRIds: [3021]))
            }),
            ("stats_months", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                store.statsError = nil
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .stats, initialStatsByYear: false))
            }),
            ("stats_years", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                store.statsError = nil
                populateSampleData(into: store, settings: settings)
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .stats, initialStatsByYear: true))
            }),
            ("empty_inbox", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                store.allPRs = []
                store.recomputeDerivedState()
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .inbox))
            }),
            ("empty_review", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                store.allPRs = []
                store.recomputeDerivedState()
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .review))
            }),
            ("empty_mine", 400, 560, {
                store.appError = nil
                store.isInitialLoading = false
                store.allPRs = []
                store.recomputeDerivedState()
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .mine))
            }),
            ("offline", 400, 560, {
                populateSampleData(into: store, settings: settings)
                store.appError = .offline(lastUpdated: Date().addingTimeInterval(-900))
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .inbox))
            }),
            ("sign_in_expired", 400, 560, {
                populateSampleData(into: store, settings: settings)
                store.appError = .unauthorized
                UpdateManager.shared.state = .idle
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .inbox))
            }),
            ("update_available", 400, 560, {
                populateSampleData(into: store, settings: settings)
                store.appError = nil
                UpdateManager.shared.state = .updateAvailable(
                    AppReleaseInfo(
                        version: AppSemVer(2, 1, 0),
                        tagName: "v2.1.0",
                        title: "v2.1.0",
                        releaseNotes: "Built-in auto-updates and icon polish.",
                        htmlURL: URL(string: "https://github.com/pyus13/github-menu-bar-app/releases/tag/v2.1.0")!,
                        zipDownloadURL: URL(string: "https://github.com/pyus13/github-menu-bar-app/releases/download/v2.1.0/GitHubPRMenuBar-v2.1.0.zip"),
                        zipAssetName: "GitHubPRMenuBar-v2.1.0.zip",
                        checksumsDownloadURL: nil,
                        publishedAt: Date()
                    )
                )
                return AnyView(MenuBarView(dataStore: store, settings: settings, initialTab: .inbox))
            }),
            ("setup", 480, 520, {
                UpdateManager.shared.state = .idle
                return AnyView(SetupView(
                    previewDetectedGH: DetectedGHCLISession(token: "gho_preview", host: "github.com", login: "pyus13"),
                    onSetupComplete: {}
                ))
            }),
            ("settings", 520, 600, {
                populateSampleData(into: store, settings: settings)
                UpdateManager.shared.state = .upToDate(checkedAt: Date())
                return AnyView(SettingsView(initialTab: .general))
            })
        ]

        let appearances: [(suffix: String, appearance: NSAppearance.Name)] = [
            ("light", .aqua),
            ("dark", .darkAqua)
        ]

        for scenario in scenarios {
            for mode in appearances {
                let view = scenario.builder()
                    .environment(\.controlActiveState, .key)
                    .background(Color(nsColor: .windowBackgroundColor))
                let fileURL = dirURL.appendingPathComponent("\(scenario.name)_\(mode.suffix).png")
                render(
                    view: view,
                    width: scenario.width,
                    maxHeight: scenario.maxHeight,
                    appearanceName: mode.appearance,
                    to: fileURL
                )
            }
        }
    }

    private static func render<V: View>(
        view: V,
        width: CGFloat,
        maxHeight: CGFloat,
        appearanceName: NSAppearance.Name,
        to url: URL
    ) {
        let appearance = NSAppearance(named: appearanceName)
        let hostingView = NSHostingView(rootView: view)
        hostingView.appearance = appearance

        // Compute natural content height so popovers & Setup fit content cleanly (up to maxHeight)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: maxHeight)
        hostingView.layoutSubtreeIfNeeded()
        let naturalHeight = hostingView.fittingSize.height
        let finalHeight = max(180, min(maxHeight, naturalHeight > 0 ? naturalHeight : maxHeight))

        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: finalHeight)

        let window = NSWindow(
            contentRect: NSRect(x: -2000, y: -2000, width: width, height: finalHeight),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.contentView = hostingView
        window.layoutIfNeeded()
        hostingView.layoutSubtreeIfNeeded()

        guard let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else { return }
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)

        if let pngData = rep.representation(using: .png, properties: [:]) {
            try? pngData.write(to: url)
        }
        window.orderOut(nil)
    }

    private static func populateSampleData(into store: PRDataStore, settings: AppSettings) {
        let now = Date()
        let me = GitHubUser(id: 1, login: "pyus13", avatarUrl: "", typeName: "User")
        let alice = GitHubUser(id: 2, login: "alice", avatarUrl: "", typeName: "User")
        let bob = GitHubUser(id: 3, login: "bob", avatarUrl: "", typeName: "User")
        let carol = GitHubUser(id: 4, login: "carol", avatarUrl: "", typeName: "User")
        let dave = GitHubUser(id: 5, login: "dave", avatarUrl: "", typeName: "User")
        let coderabbit = GitHubUser(id: 101, login: "coderabbitai[bot]", avatarUrl: "", typeName: "Bot")
        let ghActions = GitHubUser(id: 102, login: "github-actions[bot]", avatarUrl: "", typeName: "Bot")

        let pr1 = PullRequest(
            id: 3021,
            number: 3021,
            title: "Fix token refresh on wake and coalesce notifications",
            htmlUrl: "https://github.com/acme/mobile-app/pull/3021",
            state: "open",
            draft: false,
            user: me,
            createdAt: now.addingTimeInterval(-3600 * 30),
            updatedAt: now.addingTimeInterval(-1800),
            mergedAt: nil,
            repositoryName: "acme/mobile-app",
            isRepositoryPrivate: true,
            requestedReviewers: [dave],
            reviewDecision: .changesRequested,
            checkStatus: .success,
            reviews: [
                PRReview(id: "rev-1", author: bob, state: .approved, body: "Looks solid!", submittedAt: now.addingTimeInterval(-3600 * 4), url: "https://github.com/acme/mobile-app/pull/3021"),
                PRReview(id: "rev-2", author: carol, state: .changesRequested, body: "This retry loop never backs off when the network drops.", submittedAt: now.addingTimeInterval(-3600 * 2), url: "https://github.com/acme/mobile-app/pull/3021#pullrequestreview-2")
            ],
            comments: [
                PRComment(id: "bot-1", author: ghActions, body: "Preview build deployed to staging.", createdAt: now.addingTimeInterval(-3600 * 5), url: "https://github.com/acme/mobile-app/pull/3021"),
                PRComment(id: "bot-2", author: ghActions, body: "Coverage report: 89.4% (+0.3%)", createdAt: now.addingTimeInterval(-3600 * 3), url: "https://github.com/acme/mobile-app/pull/3021"),
                PRComment(id: "ai-1", author: coderabbit, body: "Blocking: potential race condition if refresh runs concurrently.", createdAt: now.addingTimeInterval(-3600 * 4), url: "https://github.com/acme/mobile-app/pull/3021"),
                PRComment(id: "ai-2", author: coderabbit, body: "Suggestion: extract backoff calculation into a pure helper.", createdAt: now.addingTimeInterval(-3600 * 4), url: "https://github.com/acme/mobile-app/pull/3021")
            ],
            reviewThreads: [
                PRReviewThread(
                    id: "t1",
                    isResolved: false,
                    isOutdated: false,
                    path: "Services/GitHubAPIClient.swift",
                    line: 94,
                    comments: [
                        PRComment(id: "rc-1", author: carol, body: "This retry loop never backs off when the device wakes offline.", createdAt: now.addingTimeInterval(-3600 * 2), url: "https://github.com/acme/mobile-app/pull/3021#discussion_r1", path: "Services/GitHubAPIClient.swift", line: 94, isReviewThreadComment: true, isResolved: false)
                    ]
                ),
                PRReviewThread(
                    id: "t2",
                    isResolved: false,
                    isOutdated: false,
                    path: "Services/NotificationManager.swift",
                    line: 142,
                    comments: [
                        PRComment(id: "rc-2", author: alice, body: "Should we also clear the pending flush task when the PR is muted?", createdAt: now.addingTimeInterval(-1800), url: "https://github.com/acme/mobile-app/pull/3021#discussion_r2", path: "Services/NotificationManager.swift", line: 142, isReviewThreadComment: true, isResolved: false)
                    ]
                )
            ],
            isAuthoredByCurrentUser: true
        )

        let pr2 = PullRequest(
            id: 3028,
            number: 3028,
            title: "Add GraphQL statusCheckRollup support for CI badges",
            htmlUrl: "https://github.com/acme/mobile-app/pull/3028",
            state: "open",
            draft: false,
            user: me,
            createdAt: now.addingTimeInterval(-3600 * 18),
            updatedAt: now.addingTimeInterval(-3600),
            mergedAt: nil,
            repositoryName: "acme/mobile-app",
            isRepositoryPrivate: true,
            reviewDecision: .approved,
            checkStatus: .success,
            reviews: [
                PRReview(id: "rev-3", author: alice, state: .approved, body: "Ship it!", submittedAt: now.addingTimeInterval(-3600), url: "https://github.com/acme/mobile-app/pull/3028")
            ],
            isAuthoredByCurrentUser: true
        )

        let pr3 = PullRequest(
            id: 3009,
            number: 3009,
            title: "Migrate OAuth device flow to public repository scope",
            htmlUrl: "https://github.com/pyus13/github-menu-bar-app/pull/12",
            state: "open",
            draft: false,
            user: me,
            createdAt: now.addingTimeInterval(-86400 * 5),
            updatedAt: now.addingTimeInterval(-86400 * 2),
            mergedAt: nil,
            repositoryName: "pyus13/github-menu-bar-app",
            isRepositoryPrivate: false,
            requestedReviewers: [bob],
            reviewDecision: .reviewRequired,
            checkStatus: .pending,
            isAuthoredByCurrentUser: true
        )

        let pr4 = PullRequest(
            id: 3035,
            number: 3035,
            title: "ci: pin third-party GitHub Actions to commit SHAs",
            htmlUrl: "https://github.com/acme/mobile-app/pull/3035",
            state: "open",
            draft: false,
            user: alice,
            createdAt: now.addingTimeInterval(-3600 * 6),
            updatedAt: now.addingTimeInterval(-2400),
            mergedAt: nil,
            repositoryName: "acme/mobile-app",
            isRepositoryPrivate: true,
            requestedReviewers: [me],
            reviewDecision: .reviewRequired,
            checkStatus: .success,
            comments: [
                PRComment(id: "bot-3", author: ghActions, body: "All 14 workflows passed.", createdAt: now.addingTimeInterval(-2600), url: "https://github.com/acme/mobile-app/pull/3035")
            ],
            isAuthoredByCurrentUser: false,
            isReviewRequestedForCurrentUser: true
        )

        let pr5 = PullRequest(
            id: 3014,
            number: 3014,
            title: "Refactor checkout flow error handling for offline states",
            htmlUrl: "https://github.com/acme/payments-sdk/pull/3014",
            state: "open",
            draft: false,
            user: bob,
            createdAt: now.addingTimeInterval(-86400 * 4),
            updatedAt: now.addingTimeInterval(-3600 * 5),
            mergedAt: nil,
            repositoryName: "acme/payments-sdk",
            isRepositoryPrivate: false,
            requestedReviewers: [me],
            reviewDecision: .reviewRequired,
            checkStatus: .failure,
            isAuthoredByCurrentUser: false,
            isReviewRequestedForCurrentUser: true
        )

        let pr6 = PullRequest(
            id: 2998,
            number: 2998,
            title: "Clean up legacy URL scheme helper scripts",
            htmlUrl: "https://github.com/pyus13/github-menu-bar-app/pull/10",
            state: "merged",
            draft: false,
            user: me,
            createdAt: now.addingTimeInterval(-86400 * 3),
            updatedAt: now.addingTimeInterval(-86400),
            mergedAt: now.addingTimeInterval(-86400),
            repositoryName: "pyus13/github-menu-bar-app",
            isRepositoryPrivate: false,
            checkStatus: .success,
            isAuthoredByCurrentUser: true
        )

        // Mark #3028 and #3014 as read so screenshots clearly contrast unread (bold + blue dot) vs read (regular)
        settings.readActivityIds = ["rev-3", "req-3014-bob"]

        store.currentUser = me
        store.allPRs = [pr1, pr2, pr3, pr4, pr5, pr6]
        store.lastRefreshTime = now.addingTimeInterval(-120)
        store.failedRepos = []
        store.prStats = sampleStats(for: me.login, now: now)
        store.statsError = nil
        store.recomputeDerivedState()
    }

    private static func sampleStats(for login: String, now: Date) -> PRStatsSnapshot {
        let cal = Calendar.current
        let currentYear = cal.component(.year, from: now)
        let currentMonth = cal.component(.month, from: now)

        func makeNodes(year: Int, month: Int, merged: Int, open: Int, closed: Int) -> [PRHistoryNode] {
            guard let date = cal.date(from: DateComponents(year: year, month: month, day: 15, hour: 12)) else {
                return []
            }
            var out: [PRHistoryNode] = []
            out.append(contentsOf: repeatElement(PRHistoryNode(createdAt: date, state: .merged), count: merged))
            out.append(contentsOf: repeatElement(PRHistoryNode(createdAt: date, state: .open), count: open))
            out.append(contentsOf: repeatElement(PRHistoryNode(createdAt: date, state: .closed), count: closed))
            return out
        }

        // Fictional sample history across three years for clean screenshot verification
        var nodes: [PRHistoryNode] = []
        let monthlySamples: [(Int, Int, Int, Int)] = [
            (1, 5, 0, 1), (2, 7, 0, 0), (3, 4, 0, 1), (4, 8, 0, 1),
            (5, 6, 0, 0), (6, 9, 0, 1), (7, 11, 0, 2), (8, 13, 0, 1),
            (9, 10, 0, 1), (10, 14, 1, 2), (11, 16, 1, 1), (12, 18, 3, 1)
        ]
        for (month, merged, open, closed) in monthlySamples where month <= currentMonth {
            nodes.append(contentsOf: makeNodes(year: currentYear, month: month, merged: merged, open: open, closed: closed))
        }
        nodes.append(contentsOf: makeNodes(year: currentYear - 1, month: 10, merged: 54, open: 0, closed: 5))
        nodes.append(contentsOf: makeNodes(year: currentYear - 2, month: 8, merged: 31, open: 0, closed: 3))

        return PRStatsSnapshot(
            login: login,
            accountCreatedYear: currentYear - 2,
            fetchedAt: now.addingTimeInterval(-120),
            totalCountOnGitHub: nodes.count,
            nodes: nodes
        )
    }
}
