import SwiftUI
import AppKit

struct MenuBarView: View {
    @ObservedObject var dataStore: PRDataStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updateManager: UpdateManager = .shared

    @State private var selectedTab: PopoverTab
    @State private var searchText: String = ""
    @State private var isSearchVisible: Bool = false
    @State private var selectedRowIndex: Int?
    @State private var expandedPRIds: Set<Int>
    @State private var showingFailedReposPopover: Bool = false
    private let initialStatsByYear: Bool
    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    init(
        dataStore: PRDataStore? = nil,
        settings: AppSettings = .shared,
        initialTab: PopoverTab = .inbox,
        initialExpandedPRIds: Set<Int> = [],
        initialSelectedRowIndex: Int? = nil,
        initialStatsByYear: Bool = false
    ) {
        self.dataStore = dataStore ?? .shared
        self.settings = settings
        self._selectedTab = State(initialValue: initialTab)
        self._expandedPRIds = State(initialValue: initialExpandedPRIds)
        self._selectedRowIndex = State(initialValue: initialSelectedRowIndex)
        self.initialStatsByYear = initialStatsByYear
    }

    private var isAuthExpired: Bool {
        dataStore.appError?.requiresReauth == true
    }

    private var isOffline: Bool {
        if case .offline = dataStore.appError { return true }
        return false
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            VStack(spacing: 0) {
                headerBar
                tabSegmentedControl
                if isSearchVisible && selectedTab != .stats {
                    searchBar
                }
                if let updateRelease = updateManager.state.availableRelease {
                    updateStrip(release: updateRelease)
                }
                if let error = dataStore.appError, selectedTab != .stats || error.requiresReauth {
                    errorStrip(error)
                }

                Divider()

                contentArea
                    .opacity(isAuthExpired ? 0.45 : 1.0)
                    .allowsHitTesting(!isAuthExpired)

                Spacer(minLength: 0)

                Divider()

                if selectedTab == .stats {
                    statsFooterBar
                } else {
                    footerBar
                }
            }
            .frame(width: 400)
            .frame(maxHeight: 560, alignment: .top)
            .background(keyboardShortcutsLayer)
        }
    }

    // MARK: - Header (44 pt)

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text("Pull Requests")
                .font(.headline)

            if selectedTab == .stats {
                let login = dataStore.prStats?.login ?? dataStore.currentUser?.login ?? ""
                if !login.isEmpty {
                    Text(login)
                        .font(.callout)
                        .foregroundStyle(.primary.opacity(0.68))
                }
            } else if dataStore.lastRefreshTime != nil {
                let openCount = dataStore.allPRs.filter(\.isOpen).count
                Text("\(openCount) open")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.68))
                    .accessibilityLabel("Open pull requests in the last sync")
                    .accessibilityValue(Text("\(openCount)"))
                    .help("Open PRs from the last sync, including drafts and PRs from watched repositories.")
            }

            Spacer()

            if selectedTab == .inbox && dataStore.unreadInboxCount > 0 {
                Button("Mark all read") {
                    dataStore.markAllInboxRead()
                }
                .buttonStyle(.link)
                .font(.caption)
                .frame(minHeight: 24)
                .disabled(isAuthExpired)
                .keyboardShortcut("a", modifiers: [.command, .shift])
            }

            let isActiveTabRefreshing = selectedTab == .stats ? dataStore.isLoadingStats : dataStore.isRefreshing
            if isActiveTabRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 24, height: 24)
            } else {
                Button {
                    Task {
                        if selectedTab == .stats {
                            await dataStore.refreshStatsIfNeeded(force: true)
                        } else {
                            await dataStore.refresh(manual: true)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.callout)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundColor(isAuthExpired ? .secondary.opacity(0.4) : .secondary)
                .disabled(isAuthExpired)
                .help(isOffline ? "Offline — click to retry (⌘R)" : "Refresh (⌘R)")
                .keyboardShortcut("r", modifiers: .command)
            }

            Menu {
                Button("Settings…") {
                    openSettingsWindow()
                }
                .keyboardShortcut(",", modifiers: .command)

                Button("Check for Updates…") {
                    Task {
                        await updateManager.checkForUpdates(manual: true)
                        if case .upToDate = updateManager.state {
                            openSettingsWindow(tab: .general)
                        } else if case .error = updateManager.state {
                            openSettingsWindow(tab: .general)
                        }
                    }
                }

                Button("Filter PRs…") {
                    withSearchToggle()
                }
                .keyboardShortcut("f", modifiers: .command)

                Divider()

                Button("Quit GitHub PR Menu Bar") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            } label: {
                Image(systemName: "gearshape")
                    .font(.callout)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundColor(.secondary)
            .help("Settings & Quit")
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    // MARK: - Segmented Control (⌘1–4)

    private var tabSegmentedControl: some View {
        Picker("View", selection: $selectedTab) {
            tabLabel("Inbox", count: dataStore.unreadInboxCount)
                .tag(PopoverTab.inbox)
            tabLabel("Review", count: filteredReviewPRs.count)
                .tag(PopoverTab.review)
            tabLabel("Mine", count: filteredMineOpenCount)
                .tag(PopoverTab.mine)
            Text("Stats")
                .tag(PopoverTab.stats)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .onChange(of: selectedTab) { _ in
            selectedRowIndex = nil
        }
    }

    @ViewBuilder
    private func tabLabel(_ title: String, count: Int) -> some View {
        if #available(macOS 14.0, *), !reduceMotion {
            Text(count > 0 ? "\(title) \(count)" : title)
                .monospacedDigit()
                .contentTransition(.numericText())
        } else {
            Text(count > 0 ? "\(title) \(count)" : title)
                .monospacedDigit()
        }
    }

    // MARK: - Search Bar (⌘F)

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundColor(.secondary)

            TextField("Filter PRs or repos", text: $searchText)
                .textFieldStyle(.plain)
                .font(.callout)
                .focused($isSearchFieldFocused)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            } else {
                Text("⌘F")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06))
        .cornerRadius(6)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: - Inline Update Strip

    @ViewBuilder
    private func updateStrip(release: AppReleaseInfo) -> some View {
        HStack(spacing: 8) {
            switch updateManager.state {
            case .downloading:
                ProgressView()
                    .controlSize(.small)
                Text("Downloading v\(release.version.description)…")
                    .font(.caption)
                    .foregroundColor(.primary)
                Spacer(minLength: 4)
            case .verifying:
                ProgressView()
                    .controlSize(.small)
                Text("Verifying v\(release.version.description)…")
                    .font(.caption)
                    .foregroundColor(.primary)
                Spacer(minLength: 4)
            case .installing:
                ProgressView()
                    .controlSize(.small)
                Text("Installing & relaunching…")
                    .font(.caption)
                    .foregroundColor(.primary)
                Spacer(minLength: 4)
            default:
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundColor(.accentColor)

                Text("v\(release.version.description) available")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.primary)
                    .monospacedDigit()

                Button("Notes") {
                    NSWorkspace.shared.open(release.htmlURL)
                }
                .buttonStyle(.link)
                .font(.caption)

                Spacer(minLength: 4)

                Button("Update") {
                    Task { await updateManager.installUpdate(release) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    updateManager.dismissUpdate(release)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss v\(release.version.description)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.09))
    }

    // MARK: - Inline State Strips (§6)

    @ViewBuilder
    private func errorStrip(_ error: AppError) -> some View {
        HStack(spacing: 8) {
            Image(systemName: errorIcon(error))
                .font(.caption)
                .foregroundColor(errorColor(error))

            Text(error.bannerMessage)
                .font(.caption)
                .foregroundColor(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            if error.requiresReauth {
                Button("Sign in again") {
                    openSetupForReauth()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if case .offline = error {
                Button("Retry") {
                    Task { await dataStore.refresh(manual: true) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(errorColor(error).opacity(0.1))
    }

    private func errorIcon(_ error: AppError) -> String {
        switch error {
        case .offline: return "wifi.slash"
        case .unauthorized, .noToken: return "person.crop.circle.badge.exclamationmark"
        case .rateLimited: return "hourglass"
        default: return "exclamationmark.triangle.fill"
        }
    }

    private func errorColor(_ error: AppError) -> Color {
        switch error {
        case .offline, .rateLimited: return .orange
        case .unauthorized, .noToken, .network, .decoding, .invalidConfiguration: return .red
        }
    }

    // MARK: - Content Area

    @ViewBuilder
    private var contentArea: some View {
        if dataStore.isInitialLoading && selectedTab != .stats {
            skeletonLoadingView
        } else {
            switch selectedTab {
            case .inbox:
                inboxTabContent
            case .review:
                reviewTabContent
            case .mine:
                mineTabContent
            case .stats:
                PRStatsView(dataStore: dataStore, settings: settings, initialByYear: initialStatsByYear)
            }
        }
    }

    private var skeletonLoadingView: some View {
        VStack(spacing: 4) {
            ForEach(0..<4, id: \.self) { _ in
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.secondary.opacity(0.25))
                        .frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Placeholder pull request title here")
                            .font(.body)
                        Text("owner/repository #1234 · author · 2h")
                            .font(.caption)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(height: 52)
            }
        }
        .redacted(reason: .placeholder)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var inboxTabContent: some View {
        let threads = filteredInboxThreads
        if threads.isEmpty {
            emptyStateView(
                symbol: "tray",
                title: searchText.isEmpty ? "You're all caught up" : "No matching activity",
                subtitle: searchText.isEmpty
                    ? "New human comments and reviews show up here."
                    : "Try clearing or adjusting your filter."
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(threads.enumerated()), id: \.element.id) { idx, thread in
                        let pr = dataStore.pr(withId: thread.prId)
                        let summary = pr.flatMap { dataStore.summariesByPRId[$0.id] }
                        InboxRowView(
                            thread: thread,
                            pr: pr,
                            summary: summary,
                            isUnread: dataStore.isUnread(thread),
                            isSelected: selectedRowIndex == idx,
                            isExpanded: expandedPRIds.contains(thread.prId),
                            onOpen: { openInboxThread(thread) },
                            onToggleExpand: { toggleExpanded(thread.prId) },
                            onMarkRead: { dataStore.markRead(thread: thread) },
                            onToggleMute: { dataStore.toggleMute(prId: thread.prId) },
                            dataStore: dataStore
                        )
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 420)
        }
    }

    @ViewBuilder
    private var reviewTabContent: some View {
        let prs = filteredReviewPRs
        if prs.isEmpty {
            VStack(spacing: 0) {
                emptyStateView(
                    symbol: "checkmark.circle",
                    title: searchText.isEmpty ? "Nothing waiting on your review." : "No matching reviews",
                    subtitle: searchText.isEmpty ? nil : "Try clearing or adjusting your filter."
                )
                missingRepoFooterLink
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(prs.enumerated()), id: \.element.id) { idx, pr in
                        let summary = dataStore.summariesByPRId[pr.id]
                            ?? ReviewSummarizer.summarize(pr: pr, currentUserLogin: dataStore.currentUser?.login)
                        PRItemView(
                            pr: pr,
                            summary: summary,
                            showAuthorAvatar: true,
                            showUnreadIndicator: false,
                            isUnread: false,
                            isSelected: selectedRowIndex == idx,
                            isExpanded: expandedPRIds.contains(pr.id),
                            isMuted: settings.mutedPRIds.contains(pr.id),
                            waitingThresholdDays: settings.waitingThresholdDays,
                            onOpen: { openPR(pr) },
                            onToggleExpand: { toggleExpanded(pr.id) },
                            onMarkRead: { dataStore.markRead(prId: pr.id) },
                            onToggleMute: { dataStore.toggleMute(prId: pr.id) },
                            dataStore: dataStore
                        )
                    }

                    missingRepoFooterLink
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 420)
        }
    }

    @ViewBuilder
    private var mineTabContent: some View {
        let groupsWithPRs = PRGroup.allCases.compactMap { group -> (PRGroup, [PullRequest])? in
            let prs = filteredPRs(for: group)
            return prs.isEmpty ? nil : (group, prs)
        }

        if groupsWithPRs.isEmpty {
            VStack(spacing: 0) {
                emptyStateView(
                    symbol: "arrow.triangle.pull",
                    title: searchText.isEmpty ? "You have no open pull requests." : "No matching pull requests",
                    subtitle: nil,
                    actionTitle: searchText.isEmpty ? "Open one on GitHub" : nil,
                    action: {
                        if let url = URL(string: "\(settings.webBaseURL)/pulls") {
                            NSWorkspace.shared.open(url)
                            closePopover()
                        }
                    }
                )
                missingRepoFooterLink
            }
        } else {
            let flatMine = flatMinePRs
            let selectedPRId = selectedRowIndex.flatMap { idx in
                idx >= 0 && idx < flatMine.count ? flatMine[idx].id : nil
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groupsWithPRs, id: \.0) { group, prs in
                        PRGroupView(
                            group: group,
                            prs: prs,
                            selectedPRId: selectedPRId,
                            expandedPRIds: expandedPRIds,
                            waitingThresholdDays: settings.waitingThresholdDays,
                            dataStore: dataStore,
                            onOpen: { openPR($0) },
                            onToggleExpand: { toggleExpanded($0) }
                        )
                    }

                    missingRepoFooterLink
                }
                .padding(.bottom, 8)
            }
            .frame(maxHeight: 420)
        }
    }

    private func emptyStateView(
        symbol: String,
        title: String,
        subtitle: String?,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundColor(.secondary)

            Text(title)
                .font(.body)
                .fontWeight(.medium)
                .foregroundColor(.primary)

            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.link)
                    .font(.caption)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
    }

    private var missingRepoFooterLink: some View {
        HStack(spacing: 4) {
            Spacer()
            Text("Missing a repo?")
                .font(.caption)
                .foregroundColor(.secondary)
            Button("Add access") {
                openSettingsWindow(tab: .accounts)
            }
            .buttonStyle(.link)
            .font(.caption)
            .frame(minHeight: 24)
            Spacer()
        }
        .padding(.vertical, 8)
    }

    // MARK: - Footer (28 pt)

    private var footerBar: some View {
        HStack(spacing: 6) {
            if let lastRefresh = dataStore.lastRefreshTime {
                Text("Updated \(updatedAgoText(lastRefresh))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            } else {
                Text("Not updated yet")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            if dataStore.totalHiddenBotsCount > 0 {
                Text("·")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("\(dataStore.totalHiddenBotsCount) bot\(dataStore.totalHiddenBotsCount == 1 ? "" : "s") hidden")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            if !dataStore.failedRepos.isEmpty {
                Button("\(dataStore.failedRepos.count) repo\(dataStore.failedRepos.count == 1 ? "" : "s") couldn't load") {
                    showingFailedReposPopover.toggle()
                }
                .buttonStyle(.link)
                .font(.caption)
                .popover(isPresented: $showingFailedReposPopover, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Repositories that failed to load")
                            .font(.caption)
                            .fontWeight(.semibold)
                        ForEach(dataStore.failedRepos, id: \.self) { repo in
                            Text("• \(repo)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(minWidth: 220)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    private var statsFooterBar: some View {
        HStack(spacing: 6) {
            if let stats = dataStore.prStats {
                if dataStore.isLoadingStats {
                    Text("Updating…")
                } else if let error = dataStore.statsError {
                    if case .offline = error {
                        Label("Offline · Saved \(statsTimestampText(stats.fetchedAt))", systemImage: "wifi.slash")
                    } else {
                        Label("Saved \(statsTimestampText(stats.fetchedAt))", systemImage: "exclamationmark.triangle")
                    }
                } else {
                    Text("Updated \(statsTimestampText(stats.fetchedAt))")
                }
            } else {
                Text("Not updated yet")
            }

            Spacer()

            Text(localTimeZoneLabel)
        }
        .font(.caption)
        .foregroundStyle(.primary.opacity(0.68))
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    // MARK: - Filtering & Keyboard Navigation

    private var filteredInboxThreads: [InboxThreadGroup] {
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return dataStore.inboxThreads
        }
        let q = searchText.lowercased()
        return dataStore.inboxThreads.filter { thread in
            thread.prTitle.lowercased().contains(q)
                || thread.repositoryName.lowercased().contains(q)
                || thread.latestItem.actor.login.lowercased().contains(q)
                || thread.otherActorLogins.contains(where: { $0.lowercased().contains(q) })
                || "#\(String(thread.prNumber))".contains(q)
        }
    }

    private var filteredReviewPRs: [PullRequest] {
        filterPRList(dataStore.reviewPRs)
    }

    private func filteredPRs(for group: PRGroup) -> [PullRequest] {
        filterPRList(dataStore.mineGroupedPRs[group] ?? [])
    }

    private var filteredMineOpenCount: Int {
        let openGroups: [PRGroup] = [.returnedToYou, .approved, .waitingForReviewers, .drafts]
        return openGroups.reduce(0) { $0 + filteredPRs(for: $1).count }
    }

    private var flatMinePRs: [PullRequest] {
        PRGroup.allCases.flatMap { filteredPRs(for: $0) }
    }

    private func filterPRList(_ prs: [PullRequest]) -> [PullRequest] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return prs }
        let q = trimmed.lowercased()
        return prs.filter {
            $0.title.lowercased().contains(q)
                || $0.repositoryName.lowercased().contains(q)
                || $0.user.login.lowercased().contains(q)
                || "#\(String($0.number))".contains(q)
        }
    }

    private var currentRowCount: Int {
        switch selectedTab {
        case .inbox: return filteredInboxThreads.count
        case .review: return filteredReviewPRs.count
        case .mine: return flatMinePRs.count
        case .stats: return 0
        }
    }

    private var keyboardShortcutsLayer: some View {
        ZStack {
            Button("") { selectedTab = .inbox }.keyboardShortcut("1", modifiers: .command)
            Button("") { selectedTab = .review }.keyboardShortcut("2", modifiers: .command)
            Button("") { selectedTab = .mine }.keyboardShortcut("3", modifiers: .command)
            Button("") { selectedTab = .stats }.keyboardShortcut("4", modifiers: .command)
            Button("") { withSearchToggle() }.keyboardShortcut("f", modifiers: .command)
            Button("") { openSettingsWindow() }.keyboardShortcut(",", modifiers: .command)
            Button("") { moveSelection(by: -1) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { moveSelection(by: 1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { openSelectedRow() }.keyboardShortcut(.return, modifiers: [])
            Button("") { toggleExpandSelectedRow() }.keyboardShortcut(.space, modifiers: [])
            Button("") { handleEscape() }.keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    private func withSearchToggle() {
        guard selectedTab != .stats else { return }
        isSearchVisible.toggle()
        if isSearchVisible {
            isSearchFieldFocused = true
        } else {
            searchText = ""
            isSearchFieldFocused = false
        }
    }

    private func handleEscape() {
        if isSearchVisible {
            searchText = ""
            isSearchVisible = false
            isSearchFieldFocused = false
        } else {
            closePopover()
        }
    }

    private func moveSelection(by delta: Int) {
        let count = currentRowCount
        guard count > 0 else {
            selectedRowIndex = nil
            return
        }
        if let current = selectedRowIndex {
            selectedRowIndex = max(0, min(count - 1, current + delta))
        } else {
            selectedRowIndex = delta > 0 ? 0 : count - 1
        }
    }

    private func openSelectedRow() {
        guard let idx = selectedRowIndex else { return }
        switch selectedTab {
        case .inbox:
            let threads = filteredInboxThreads
            if idx < threads.count { openInboxThread(threads[idx]) }
        case .review:
            let prs = filteredReviewPRs
            if idx < prs.count { openPR(prs[idx]) }
        case .mine:
            let prs = flatMinePRs
            if idx < prs.count { openPR(prs[idx]) }
        case .stats:
            return
        }
    }

    private func toggleExpandSelectedRow() {
        guard let idx = selectedRowIndex else { return }
        switch selectedTab {
        case .inbox:
            let threads = filteredInboxThreads
            if idx < threads.count { toggleExpanded(threads[idx].prId) }
        case .review:
            let prs = filteredReviewPRs
            if idx < prs.count { toggleExpanded(prs[idx].id) }
        case .mine:
            let prs = flatMinePRs
            if idx < prs.count { toggleExpanded(prs[idx].id) }
        case .stats:
            return
        }
    }

    // MARK: - Actions

    private func toggleExpanded(_ prId: Int) {
        if expandedPRIds.contains(prId) {
            expandedPRIds.remove(prId)
        } else {
            expandedPRIds.insert(prId)
        }
    }

    private func openInboxThread(_ thread: InboxThreadGroup) {
        dataStore.markRead(thread: thread)
        if let url = URL(string: thread.targetUrl) {
            NSWorkspace.shared.open(url)
            closePopover()
        }
    }

    private func openPR(_ pr: PullRequest) {
        dataStore.markRead(prId: pr.id)
        if let url = URL(string: pr.htmlUrl) {
            NSWorkspace.shared.open(url)
            closePopover()
        }
    }

    private func closePopover() {
        NotificationCenter.default.post(name: NSNotification.Name("ClosePopover"), object: nil)
    }

    private func openSettingsWindow(tab: SettingsTab = .general) {
        closePopover()
        NotificationCenter.default.post(name: NSNotification.Name("OpenSettingsWindow"), object: tab)
    }

    private func openSetupForReauth() {
        closePopover()
        NotificationCenter.default.post(name: NSNotification.Name("OpenSetupWindow"), object: nil)
    }

    private func updatedAgoText(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }

    private func statsTimestampText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d 'at' h:mm a"
        return formatter.string(from: date)
    }

    private var localTimeZoneLabel: String {
        if let generic = TimeZone.current.localizedName(for: .generic, locale: .current) {
            return generic.replacingOccurrences(of: " Time", with: " time")
        }
        return TimeZone.current.abbreviation() ?? "Local time"
    }
}
