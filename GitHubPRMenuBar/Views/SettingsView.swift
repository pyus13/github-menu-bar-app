import SwiftUI
import AppKit

enum SettingsTab: String, CaseIterable, Hashable, Identifiable {
    case general = "General"
    case notifications = "Notifications"
    case accounts = "Accounts"
    case bots = "Bots"
    case advanced = "Advanced"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .notifications: return "bell"
        case .accounts: return "person.crop.circle"
        case .bots: return "cpu"
        case .advanced: return "wrench.and.screwdriver"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var dataStore = PRDataStore.shared
    @ObservedObject var classifier = BotClassifier.shared
    @ObservedObject var updateManager = UpdateManager.shared

    @State private var selectedTab: SettingsTab

    // Accounts & Repos state
    @State private var accounts: [GitHubAccountAccess] = []
    @State private var repositories: [GitHubRepository] = []
    @State private var isLoadingRepos: Bool = false
    @State private var repoSearchText: String = ""
    @State private var newWatchedRepo: String = ""
    @State private var newPAT: String = ""
    @State private var authStatusMessage: String?
    @State private var detectedGH: DetectedGHCLISession?

    // Bots state
    @State private var botSearchText: String = ""
    @State private var newBotLogin: String = ""

    // Notifications state
    @State private var testNotificationStatus: String?

    // Advanced state
    @State private var rateLimitText: String?
    @State private var isCheckingRateLimit: Bool = false
    @State private var slackEnabled: Bool = false
    @State private var slackWebhookURL: String = ""
    @State private var slackNotifyOnlyMyPRs: Bool = true
    @State private var slackTestResult: String?
    @State private var isTestingSlack: Bool = false

    init(initialTab: SettingsTab = .general) {
        self._selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Native-style macOS Preferences tab bar with uniform icon frames
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tab.symbol)
                                .imageScale(.large)
                                .frame(width: 24, height: 24)
                            Text(tab.rawValue)
                                .font(.caption)
                        }
                        .foregroundColor(selectedTab == tab ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(selectedTab == tab ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            Group {
                switch selectedTab {
                case .general:
                    generalTab
                case .notifications:
                    notificationsTab
                case .accounts:
                    accountsTab
                case .bots:
                    botsTab
                case .advanced:
                    advancedTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 600)
        .onAppear {
            settings.syncLaunchAtLoginState()
            slackEnabled = SlackNotificationManager.shared.isEnabled()
            slackWebhookURL = SlackNotificationManager.shared.getWebhookURL() ?? ""
            slackNotifyOnlyMyPRs = SlackNotificationManager.shared.getNotifyOnlyMyPRs()
            Task {
                detectedGH = await GHCLIDetector.detect(host: settings.effectiveHost)
            }
        }
    }

    // MARK: - 1. General Tab

    private var generalTab: some View {
        Form {
            Section("Startup & Menu Bar") {
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))

                Toggle("Show unread count in menu bar", isOn: $settings.showMenuBarCount)
            }

            Section("Refresh & Pull Requests") {
                Picker("Auto-refresh interval", selection: $settings.refreshIntervalMinutes) {
                    Text("Every 1 minute").tag(1)
                    Text("Every 2 minutes").tag(2)
                    Text("Every 5 minutes").tag(5)
                    Text("Every 10 minutes").tag(10)
                    Text("Every 15 minutes").tag(15)
                }
                .onChange(of: settings.refreshIntervalMinutes) { _ in
                    dataStore.updateRefreshInterval()
                }

                Stepper(value: $settings.waitingThresholdDays, in: 0...30) {
                    HStack {
                        Text("Highlight waiting PRs after")
                        Spacer()
                        Text(settings.waitingThresholdDays == 0 ? "Off" : "\(settings.waitingThresholdDays)d")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }

                Stepper(value: $settings.maxOpenPRs, in: 10...100, step: 10) {
                    HStack {
                        Text("Max open PRs")
                        Spacer()
                        Text("\(settings.maxOpenPRs)")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }

                Stepper(value: $settings.maxMergedPRs, in: 0...50, step: 10) {
                    HStack {
                        Text("Max recently merged PRs")
                        Spacer()
                        Text("\(settings.maxMergedPRs)")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            Section("Software Update") {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Version \(updateManager.currentVersionString) (\(updateManager.currentBuildString))")
                            .font(.body)
                            .monospacedDigit()
                        Text(updateStatusCaption)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    if case .updateAvailable(let release) = updateManager.state {
                        Button("Install v\(release.version.description)") {
                            Task { await updateManager.installUpdate(release) }
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button(updateManager.state.isBusy ? "Working…" : "Check Now") {
                            Task { await updateManager.checkForUpdates(manual: true) }
                        }
                        .disabled(updateManager.state.isBusy)
                    }
                }

                Toggle("Check for updates automatically", isOn: $settings.autoCheckForUpdates)
                    .onChange(of: settings.autoCheckForUpdates) { _ in
                        updateManager.startScheduledChecks()
                    }

                Toggle("Install updates silently in the background", isOn: $settings.autoInstallUpdates)
                    .disabled(!settings.autoCheckForUpdates)

                if settings.autoInstallUpdates {
                    Text("Downloads, verifies SHA-256 checksum, and relaunches automatically when the popover is closed.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var updateStatusCaption: String {
        switch updateManager.state {
        case .idle:
            return "Checks GitHub Releases every 6 hours"
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate(let checkedAt):
            let df = DateFormatter()
            df.timeStyle = .short
            return "You're up to date (checked \(df.string(from: checkedAt)))"
        case .updateAvailable(let release):
            return "Version \(release.version.description) is ready to install"
        case .downloading(let release):
            return "Downloading v\(release.version.description)…"
        case .verifying(let release):
            return "Verifying SHA-256 for v\(release.version.description)…"
        case .installing:
            return "Installing update and relaunching…"
        case .error(let msg):
            return msg
        }
    }

    // MARK: - 2. Notifications Tab

    private var notificationsTab: some View {
        Form {
            Section {
                Toggle("Enable native macOS notifications", isOn: $settings.notificationsEnabled)
            }

            Section("Human Activity (On by default)") {
                Toggle("Human comments on your PR", isOn: $settings.notifyHumanComment)
                Toggle("Replies in a thread you're in", isOn: $settings.notifyThreadReply)
                Toggle("Review requested from you", isOn: $settings.notifyReviewRequested)
                Toggle("Your PR is approved", isOn: $settings.notifyApproved)
                Toggle("Changes requested on your PR", isOn: $settings.notifyChangesRequested)
            }
            .disabled(!settings.notificationsEnabled)

            Section("Other Events (Off by default)") {
                Toggle("CI checks failed on your PR", isOn: $settings.notifyCIFailed)
                Toggle("Your PR was merged", isOn: $settings.notifyPRMerged)
                Toggle("AI reviewer finished reviewing", isOn: $settings.notifyAIReviewFinished)
            }
            .disabled(!settings.notificationsEnabled)

            Section("Quiet Hours") {
                Toggle("Mute notifications during quiet hours", isOn: $settings.quietHoursEnabled)

                if settings.quietHoursEnabled {
                    HStack {
                        Picker("From", selection: $settings.quietHoursStartHour) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }
                        Picker("To", selection: $settings.quietHoursEndHour) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }
                    }
                }

                Text("Events on the same PR within 2 minutes are coalesced into one notification. macOS Focus modes are always respected.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .disabled(!settings.notificationsEnabled)

            Section {
                HStack {
                    Button("Send test notification") {
                        Task {
                            let ok = await NotificationManager.shared.sendTestNotification()
                            await MainActor.run {
                                testNotificationStatus = ok
                                    ? "Test notification sent."
                                    : "Notifications aren't authorized. Enable them in System Settings › Notifications."
                            }
                        }
                    }

                    if let testNotificationStatus {
                        Text(testNotificationStatus)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 3. Accounts & Repos Tab

    private var accountsTab: some View {
        Form {
            Section("Signed-in Account") {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(dataStore.currentUser.map { "@\($0.login)" } ?? "Signed in")
                            .font(.body)
                            .fontWeight(.medium)
                        Text("\(settings.authMethod.displayName) · \(settings.effectiveHost)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button("Sign Out", role: .destructive) {
                        signOut()
                    }
                }

                if let gh = detectedGH {
                    Button("Refresh token from GitHub CLI\(gh.login.map { " (@\($0))" } ?? "")") {
                        TokenManager.shared.saveToken(gh.token)
                        settings.authMethod = .ghCLI
                        GitHubAPIClient.shared.clearCache()
                        authStatusMessage = "Updated token from GitHub CLI."
                        Task { await dataStore.refresh(manual: true) }
                    }
                    .font(.caption)
                }

                HStack(spacing: 8) {
                    SecureField("Replace with Personal Access Token…", text: $newPAT)
                        .textFieldStyle(.roundedBorder)
                    Button("Update") {
                        updatePAT()
                    }
                    .disabled(newPAT.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                TextField("GitHub Enterprise host (blank for github.com)", text: $settings.enterpriseHost)

                if let authStatusMessage {
                    Text(authStatusMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section("Repository Access & Filters") {
                HStack {
                    Button(isLoadingRepos ? "Loading…" : "Scan Accessible Repos") {
                        loadRepositories()
                    }
                    .disabled(isLoadingRepos)

                    Spacer()

                    Button("Add access on GitHub") {
                        if let url = URL(string: "\(settings.webBaseURL)/settings/connections/applications") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                if !accounts.isEmpty {
                    ForEach(accounts) { account in
                        HStack {
                            Text(account.login)
                                .font(.callout)
                            Spacer()
                            Text("\(account.repoCount) repos")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                    }
                }

                if !repositories.isEmpty {
                    TextField("Search repositories…", text: $repoSearchText)
                        .textFieldStyle(.roundedBorder)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(filteredRepositories) { repo in
                                HStack(spacing: 8) {
                                    Text(repo.fullName)
                                        .font(.caption)
                                        .lineLimit(1)
                                    if repo.isPrivate {
                                        Image(systemName: "lock.fill")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()

                                    Picker("", selection: repoFilterBinding(for: repo.fullName)) {
                                        Text("Default").tag(RepoFilterMode.normal)
                                        Text("Include").tag(RepoFilterMode.included)
                                        Text("Exclude").tag(RepoFilterMode.excluded)
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    .frame(width: 170)
                                }
                            }
                        }
                    }
                    .frame(height: 120)

                    HStack {
                        Text("\(settings.includedRepositories.count) included · \(settings.excludedRepositories.count) excluded")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                        Spacer()
                        Button("Clear filters") {
                            settings.includedRepositories.removeAll()
                            settings.excludedRepositories.removeAll()
                            Task { await dataStore.refresh(manual: true) }
                        }
                        .font(.caption)
                        .buttonStyle(.link)
                    }
                }
            }

            Section("Watched Public Repositories") {
                HStack(spacing: 8) {
                    TextField("https://github.com/owner/repo or owner/repo", text: $newWatchedRepo)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        if settings.addWatchedPublicRepo(newWatchedRepo) != nil {
                            newWatchedRepo = ""
                            Task { await dataStore.refresh(manual: true) }
                        }
                    }
                    .disabled(newWatchedRepo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ForEach(settings.watchedPublicRepositories, id: \.self) { repo in
                    HStack {
                        Image(systemName: "globe")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(repo)
                            .font(.callout)
                        Spacer()
                        Button(role: .destructive) {
                            settings.removeWatchedPublicRepo(repo)
                            Task { await dataStore.refresh(manual: true) }
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 4. Bots Tab (§4 & §8)

    private var botsTab: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Classify accounts into Humans (Inbox & notifications), AI Reviewers (collapsed in summary), or Automation (hidden by default).")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    TextField("Search logins seen in the last 30 days…", text: $botSearchText)
                        .textFieldStyle(.roundedBorder)

                    Button("Reset Defaults") {
                        classifier.resetDefaults()
                    }
                    .font(.caption)
                }

                HStack(spacing: 8) {
                    TextField("Add GitHub login (e.g. my-ci-bot)", text: $newBotLogin)
                        .textFieldStyle(.roundedBorder)

                    Button("Add as Automation") {
                        let login = newBotLogin.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !login.isEmpty else { return }
                        classifier.setClassification(.automation, for: login)
                        newBotLogin = ""
                    }
                    .disabled(newBotLogin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(16)

            Divider()

            List(filteredKnownLogins) { record in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(record.login)
                            .font(.callout)
                            .fontWeight(.medium)
                        if record.lastSeenAt > Date.distantPast {
                            Text("Seen \(PRItemView.shortRelativeTime(from: record.lastSeenAt)) ago")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        } else {
                            Text("Built-in default")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()

                    Picker("", selection: Binding(
                        get: { classifier.classify(login: record.login, typeName: record.typeName) },
                        set: { classifier.setClassification($0, for: record.login, typeName: record.typeName) }
                    )) {
                        ForEach(AuthorClassification.allCases) { cls in
                            Text(cls.displayName).tag(cls)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - 5. Advanced Tab (§8)

    private var advancedTab: some View {
        Form {
            Section("GitHub API Rate Limit") {
                HStack {
                    Button(isCheckingRateLimit ? "Checking…" : "Check Rate Limit") {
                        checkRateLimit()
                    }
                    .disabled(isCheckingRateLimit)

                    Spacer()

                    if let rateLimitText {
                        Text(rateLimitText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            Section("Diagnostics") {
                Toggle("Write debug logs", isOn: $settings.enableDebugLogging)

                HStack {
                    Text(AppLogger.logFileURL.path)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Open Logs Folder") {
                        try? FileManager.default.createDirectory(at: AppLogger.logsDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(AppLogger.logsDirectory)
                    }
                    .font(.caption)
                }
            }

            Section("Optional Slack Webhook (Off by default)") {
                Toggle("Send Mon–Thu 9 AM overdue PR alerts to Slack", isOn: $slackEnabled)
                    .onChange(of: slackEnabled) { value in
                        SlackNotificationManager.shared.setEnabled(value)
                    }

                if slackEnabled {
                    Toggle("Only notify for PRs I created or am requested on", isOn: $slackNotifyOnlyMyPRs)
                        .onChange(of: slackNotifyOnlyMyPRs) { value in
                            SlackNotificationManager.shared.setNotifyOnlyMyPRs(value)
                        }

                    HStack {
                        SecureField("https://hooks.slack.com/services/…", text: $slackWebhookURL)
                            .textFieldStyle(.roundedBorder)

                        Button(isTestingSlack ? "Testing…" : "Test") {
                            testSlack()
                        }
                        .disabled(slackWebhookURL.isEmpty || isTestingSlack)
                    }

                    if let slackTestResult {
                        Text(slackTestResult)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Helpers

    private enum RepoFilterMode: Hashable {
        case normal, included, excluded
    }

    private func repoFilterBinding(for fullName: String) -> Binding<RepoFilterMode> {
        Binding(
            get: {
                if settings.includedRepositories.contains(fullName) { return .included }
                if settings.excludedRepositories.contains(fullName) { return .excluded }
                return .normal
            },
            set: { mode in
                settings.includedRepositories.remove(fullName)
                settings.excludedRepositories.remove(fullName)
                switch mode {
                case .included: settings.includedRepositories.insert(fullName)
                case .excluded: settings.excludedRepositories.insert(fullName)
                case .normal: break
                }
                Task { await dataStore.refresh(manual: true) }
            }
        )
    }

    private var filteredRepositories: [GitHubRepository] {
        guard !repoSearchText.isEmpty else { return repositories }
        let q = repoSearchText.lowercased()
        return repositories.filter { $0.fullName.lowercased().contains(q) }
    }

    private var filteredKnownLogins: [SeenAuthorRecord] {
        let all = classifier.allKnownLogins()
        let trimmed = botSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return all }
        return all.filter { $0.login.lowercased().contains(trimmed) }
    }

    private func formatHour(_ hour: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h a"
        var comps = DateComponents()
        comps.hour = hour
        let date = Calendar.current.date(from: comps) ?? Date()
        return formatter.string(from: date)
    }

    private func loadRepositories() {
        isLoadingRepos = true
        Task {
            do {
                let result = try await GitHubAPIClient.shared.fetchAccountAccessSummaries()
                await MainActor.run {
                    accounts = result.accounts
                    repositories = result.repositories
                    isLoadingRepos = false
                }
            } catch {
                await MainActor.run {
                    isLoadingRepos = false
                    authStatusMessage = "Couldn't load repositories: \(error.localizedDescription)"
                }
            }
        }
    }

    private func updatePAT() {
        let trimmed = newPAT.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        TokenManager.shared.saveToken(trimmed)
        settings.authMethod = .personalAccessToken
        GitHubAPIClient.shared.clearCache()
        newPAT = ""

        Task {
            if let user = await GitHubAPIClient.shared.validateToken() {
                await MainActor.run {
                    authStatusMessage = "Signed in as @\(user.login)."
                }
                await dataStore.refresh(manual: true)
            } else {
                await MainActor.run {
                    authStatusMessage = "Token validation failed."
                }
            }
        }
    }

    private func signOut() {
        GitHubOAuthManager.shared.clearTokens()
        TokenManager.shared.deleteToken()
        GitHubAPIClient.shared.clearCache()
        dataStore.stopAutoRefresh()
        dataStore.resetAllData()
        settings.hasCompletedSetup = false
        NotificationCenter.default.post(name: NSNotification.Name("OpenSetupWindow"), object: nil)
    }

    private func checkRateLimit() {
        isCheckingRateLimit = true
        Task {
            do {
                let status = try await GitHubAPIClient.shared.getRateLimitStatus()
                let formatter = DateFormatter()
                formatter.timeStyle = .short
                await MainActor.run {
                    rateLimitText = "GraphQL \(status.graphQLRemaining)/\(status.graphQLLimit) · Core \(status.coreRemaining)/\(status.coreLimit) (resets \(formatter.string(from: status.graphQLReset)))"
                    isCheckingRateLimit = false
                }
            } catch {
                await MainActor.run {
                    rateLimitText = "Failed to check rate limit."
                    isCheckingRateLimit = false
                }
            }
        }
    }

    private func testSlack() {
        isTestingSlack = true
        slackTestResult = nil
        guard SlackNotificationManager.shared.saveWebhookURL(slackWebhookURL) else {
            isTestingSlack = false
            slackTestResult = "Webhook URL must start with https://hooks.slack.com/services/"
            return
        }
        Task {
            let result = await SlackNotificationManager.shared.testConnection()
            await MainActor.run {
                isTestingSlack = false
                switch result {
                case .success:
                    slackTestResult = "Connection successful."
                case .failure(let err):
                    slackTestResult = err.localizedDescription
                }
            }
        }
    }
}
