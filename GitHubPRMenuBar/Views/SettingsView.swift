import SwiftUI

struct SettingsView: View {
    @State private var refreshInterval: Double = 5.0
    @State private var overdueThreshold: Int = 3
    @State private var maxOpenPRs: Int = 30
    @State private var maxMergedPRs: Int = 20
    @State private var successMessage: String?
    @State private var errorMessage: String?
    @State private var repositories: [GitHubRepository] = []
    @State private var selectedRepositories: Set<String> = []
    @State private var isFetchingRepos: Bool = false
    @State private var repoSearchText: String = ""
    @State private var showDeviceAuth: Bool = false
    @State private var enableDebugLogging: Bool = false
    @State private var slackEnabled: Bool = false
    @State private var slackWebhookURL: String = ""
    @State private var slackNotifyOnlyMyPRs: Bool = true
    @State private var isTestingSlack: Bool = false
    @State private var slackTestResult: String?
    @State private var slackTestSuccess: Bool = false
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text("Settings")
                .font(.title)
                .bold()
                .padding(.top, 20)
                .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(spacing: 20) {
                    // Authentication Section
            VStack(alignment: .leading, spacing: 8) {
                Text("Authentication")
                    .font(.headline)

                HStack {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("Signed in with GitHub Device Flow")
                    Spacer()
                    Button("Sign Out") {
                        signOut()
                    }
                    .buttonStyle(.borderless)
                    .foregroundColor(.red)
                }
                .padding(.vertical, 8)

                Button("Re-authenticate") {
                    showDeviceAuth = true
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }

            // Refresh Interval Section
            VStack(alignment: .leading, spacing: 8) {
                Text("Auto-refresh Interval")
                    .font(.headline)

                HStack {
                    Slider(value: $refreshInterval, in: 1...60, step: 1)
                        .frame(width: 300)

                    Text("\(Int(refreshInterval)) min")
                        .frame(width: 60, alignment: .leading)
                        .foregroundColor(.secondary)
                }

                Text("How often to automatically fetch new PRs")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // Overdue Threshold Section
            VStack(alignment: .leading, spacing: 8) {
                Text("Review Overdue Threshold")
                    .font(.headline)

                HStack {
                    Stepper(value: $overdueThreshold, in: 0...30, step: 1) {
                        Text("Mark PRs overdue after")
                    }

                    Text("\(overdueThreshold) days")
                        .frame(width: 60, alignment: .leading)
                        .foregroundColor(.secondary)
                }

                Text("Set to 0 to disable overdue flagging")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // PR Limits Section
            VStack(alignment: .leading, spacing: 8) {
                Text("PR Limits (Reduce to Lower API Usage)")
                    .font(.headline)

                HStack {
                    Stepper(value: $maxOpenPRs, in: 10...100, step: 10) {
                        Text("Max open PRs to fetch")
                    }

                    Text("\(maxOpenPRs)")
                        .frame(width: 60, alignment: .leading)
                        .foregroundColor(.secondary)
                }

                HStack {
                    Stepper(value: $maxMergedPRs, in: 0...50, step: 10) {
                        Text("Max merged PRs to fetch")
                    }

                    Text("\(maxMergedPRs)")
                        .frame(width: 60, alignment: .leading)
                        .foregroundColor(.secondary)
                }

                // Estimate: 3 base + reviews for assigned PRs + checks for authored PRs
                let estimatedAuthored = Int(Double(maxOpenPRs) * 0.3)
                let estimatedAssigned = Int(Double(maxOpenPRs) * 0.4) // Rough estimate of assigned PRs
                let estimatedAPICalls = 3 + estimatedAssigned + (estimatedAuthored * 2)
                Text("Estimated API calls per refresh: ~\(estimatedAPICalls)")
                    .font(.caption)
                    .foregroundColor(.orange)
                Text("(Only fetches reviews for assigned PRs & checks for authored PRs)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // Repository Filter Section
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Repository Filter (Optional)")
                        .font(.headline)

                    Spacer()

                    Button(isFetchingRepos ? "Loading..." : "Fetch Repos") {
                        fetchRepositories()
                    }
                    .disabled(isFetchingRepos)
                    .font(.caption)
                }

                Text("Filter PRs to specific repositories to reduce API calls")
                    .font(.caption)
                    .foregroundColor(.secondary)

                if !repositories.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        // Search box
                        TextField("Search repositories...", text: $repoSearchText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 400)

                        // Select All / Deselect All
                        HStack {
                            Button("Select All") {
                                selectedRepositories = Set(filteredRepositories.map { $0.fullName })
                            }
                            .font(.caption)

                            Button("Deselect All") {
                                selectedRepositories.removeAll()
                            }
                            .font(.caption)

                            Spacer()

                            Text("\(selectedRepositories.count) selected")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        // Scrollable list of repositories
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(filteredRepositories) { repo in
                                    Toggle(isOn: Binding(
                                        get: { selectedRepositories.contains(repo.fullName) },
                                        set: { isSelected in
                                            if isSelected {
                                                selectedRepositories.insert(repo.fullName)
                                            } else {
                                                selectedRepositories.remove(repo.fullName)
                                            }
                                        }
                                    )) {
                                        Text(repo.fullName)
                                            .font(.system(size: 11))
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                        }
                        .frame(height: 150)
                        .border(Color.gray.opacity(0.3))

                        Text("Leave all unchecked to fetch PRs from all repositories")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }

            // Debug Logging Section
            VStack(alignment: .leading, spacing: 8) {
                Text("Debug Logging")
                    .font(.headline)

                Toggle("Write debug logs to Desktop", isOn: $enableDebugLogging)

                Text("When enabled, logs are written to ~/Desktop/GitHubPRMenuBar-debug.log")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // Slack Notifications Section
            VStack(alignment: .leading, spacing: 8) {
                Text("Slack Notifications")
                    .font(.headline)

                Toggle("Enable overdue PR notifications", isOn: $slackEnabled)

                if slackEnabled {
                    Toggle("Only notify for PRs I created or am assigned to", isOn: $slackNotifyOnlyMyPRs)
                        .padding(.leading, 20)
                        .help("Reduces duplicate notifications when multiple team members use this app")

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Slack Webhook URL")
                            .font(.subheadline)

                        HStack {
                            SecureField("https://hooks.slack.com/services/...", text: $slackWebhookURL)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 350)

                            Button(isTestingSlack ? "Testing..." : "Test") {
                                testSlackConnection()
                            }
                            .disabled(slackWebhookURL.isEmpty || isTestingSlack)
                        }

                        if let testResult = slackTestResult {
                            Text(testResult)
                                .font(.caption)
                                .foregroundColor(slackTestSuccess ? .green : .red)
                        }

                        Text("Get webhook URL from: Slack → Apps → Incoming Webhooks")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Text("Notifications sent Mon-Thu at 9 AM until PR is approved")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.leading, 20)
                }
            }
                }
                .padding(.horizontal, 30)
                .padding(.top, 20)
            }

            Spacer()

            if let success = successMessage {
                Text(success)
                    .font(.caption)
                    .foregroundColor(.green)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }

            if let error = errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }

            Divider()

            HStack(spacing: 12) {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    saveSettings()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 30)
            .padding(.bottom, 20)
        }
        .frame(width: 500, height: 700)
        .onAppear {
            loadSettings()
        }
        .sheet(isPresented: $showDeviceAuth) {
            DeviceAuthView {
                // Refresh data after auth
                Task {
                    await PRDataStore.shared.refresh()
                }
            }
        }
    }

    private var filteredRepositories: [GitHubRepository] {
        if repoSearchText.isEmpty {
            return repositories
        }
        return repositories.filter {
            $0.fullName.lowercased().contains(repoSearchText.lowercased())
        }
    }

    private func fetchRepositories() {
        isFetchingRepos = true
        errorMessage = nil

        Task {
            do {
                print("📦 Fetching repositories...")
                let repos = try await GitHubAPIClient.shared.fetchRepositories()
                print("✅ Fetched \(repos.count) repositories")
                await MainActor.run {
                    repositories = repos
                    isFetchingRepos = false
                }
            } catch let apiError as GitHubAPIError {
                print("❌ Repository fetch failed: \(apiError)")
                await MainActor.run {
                    isFetchingRepos = false
                    switch apiError {
                    case .unauthorized:
                        errorMessage = "Authentication failed. Please check your credentials."
                    case .rateLimitExceeded:
                        errorMessage = "Rate limit exceeded. Please try again later."
                    default:
                        errorMessage = "Failed to fetch repositories: \(apiError)"
                    }
                }
            } catch {
                print("❌ Repository fetch failed: \(error)")
                await MainActor.run {
                    isFetchingRepos = false
                    errorMessage = "Failed to fetch repositories: \(error.localizedDescription)"
                }
            }
        }
    }

    private func loadSettings() {
        // Load refresh interval
        let interval = UserDefaults.standard.double(forKey: "refreshInterval")
        refreshInterval = interval > 0 ? interval / 60 : 5.0

        // Load overdue threshold
        let threshold = UserDefaults.standard.integer(forKey: "overdueThresholdDays")
        overdueThreshold = threshold > 0 ? threshold : 3

        // Load PR limits
        let openLimit = UserDefaults.standard.integer(forKey: "maxOpenPRs")
        maxOpenPRs = openLimit > 0 ? openLimit : 30

        let mergedLimit = UserDefaults.standard.integer(forKey: "maxMergedPRs")
        maxMergedPRs = mergedLimit >= 0 ? mergedLimit : 20

        // Load selected repositories
        if let repos = UserDefaults.standard.array(forKey: "selectedRepositories") as? [String] {
            selectedRepositories = Set(repos)
        }

        // Load debug logging preference
        enableDebugLogging = UserDefaults.standard.bool(forKey: "enableDebugLogging")

        // Load Slack settings
        slackEnabled = SlackNotificationManager.shared.isEnabled()
        slackWebhookURL = SlackNotificationManager.shared.getWebhookURL() ?? ""
        slackNotifyOnlyMyPRs = SlackNotificationManager.shared.getNotifyOnlyMyPRs()
    }

    private func saveSettings() {
        // Save settings
        saveRefreshInterval()

        successMessage = "Settings saved successfully!"

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            dismiss()
        }
    }

    private func saveRefreshInterval() {
        let intervalInSeconds = refreshInterval * 60
        PRDataStore.shared.updateRefreshInterval(intervalInSeconds)

        // Check if threshold changed (reset notification state if so)
        let currentThreshold = UserDefaults.standard.integer(forKey: "overdueThresholdDays")
        if currentThreshold != overdueThreshold {
            SlackNotificationManager.shared.resetNotificationState()
        }

        // Save overdue threshold
        UserDefaults.standard.set(overdueThreshold, forKey: "overdueThresholdDays")

        // Save PR limits
        UserDefaults.standard.set(maxOpenPRs, forKey: "maxOpenPRs")
        UserDefaults.standard.set(maxMergedPRs, forKey: "maxMergedPRs")

        // Save selected repositories
        UserDefaults.standard.set(Array(selectedRepositories), forKey: "selectedRepositories")

        // Save debug logging preference
        UserDefaults.standard.set(enableDebugLogging, forKey: "enableDebugLogging")

        // Save Slack settings
        SlackNotificationManager.shared.setEnabled(slackEnabled)
        SlackNotificationManager.shared.setNotifyOnlyMyPRs(slackNotifyOnlyMyPRs)
        if !slackWebhookURL.isEmpty && slackEnabled {
            let saved = SlackNotificationManager.shared.saveWebhookURL(slackWebhookURL)
            if !saved {
                errorMessage = "Invalid webhook URL. Must start with https://hooks.slack.com/services/"
            }
        }
    }

    private func signOut() {
        GitHubOAuthManager.shared.clearTokens()
        TokenManager.shared.deleteToken()
        UserDefaults.standard.removeObject(forKey: "authType")

        // Terminate app to show setup window again
        NSApplication.shared.terminate(nil)
    }

    private func testSlackConnection() {
        isTestingSlack = true
        slackTestResult = nil

        // Save the webhook URL first
        let saved = SlackNotificationManager.shared.saveWebhookURL(slackWebhookURL)
        if !saved {
            isTestingSlack = false
            slackTestResult = "❌ Invalid webhook URL format"
            slackTestSuccess = false
            return
        }

        Task {
            let result = await SlackNotificationManager.shared.testConnection()
            await MainActor.run {
                isTestingSlack = false
                switch result {
                case .success:
                    slackTestResult = "✅ Connection successful!"
                    slackTestSuccess = true
                case .failure(let error):
                    slackTestResult = "❌ \(error.localizedDescription)"
                    slackTestSuccess = false
                }
            }
        }
    }
}
