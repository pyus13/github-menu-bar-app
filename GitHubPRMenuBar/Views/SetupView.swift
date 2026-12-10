import SwiftUI
import AppKit

struct SetupView: View {
    enum Step: Int, CaseIterable {
        case signIn = 0
        case repositories = 1
        case notifications = 2

        var title: String {
            switch self {
            case .signIn: return "Sign in"
            case .repositories: return "Repository access"
            case .notifications: return "Notifications"
            }
        }
    }

    @ObservedObject var settings = AppSettings.shared
    @State private var step: Step = .signIn
    @State private var hasStartedSetup: Bool = false
    @State private var showingQuitConfirm: Bool = false

    // Step 1: Sign-in
    @State private var detectedGHSession: DetectedGHCLISession?
    @State private var isCheckingGH: Bool = true
    @State private var isValidatingAuth: Bool = false
    @State private var signedInUser: GitHubUser?
    @State private var showPATInput: Bool = false
    @State private var patInput: String = ""
    @State private var showEnterpriseField: Bool = false
    @State private var enterpriseHostInput: String = ""
    @State private var showDeviceAuthSheet: Bool = false
    @State private var authError: String?

    // Step 2: Repository access
    @State private var accounts: [GitHubAccountAccess] = []
    @State private var isLoadingAccounts: Bool = false
    @State private var publicRepoInput: String = ""
    @State private var publicRepoMessage: String?

    // Step 3: Notifications
    @State private var notificationStatusMessage: String?

    var onSetupComplete: () -> Void

    init(
        previewDetectedGH: DetectedGHCLISession? = nil,
        onSetupComplete: @escaping () -> Void
    ) {
        self._detectedGHSession = State(initialValue: previewDetectedGH)
        self._isCheckingGH = State(initialValue: previewDetectedGH == nil)
        self.onSetupComplete = onSetupComplete
    }

    var body: some View {
        VStack(spacing: 0) {
            stepIndicatorHeader
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case .signIn:
                        signInStepView
                    case .repositories:
                        repositoryAccessStepView
                    case .notifications:
                        notificationsStepView
                    }
                }
                .padding(24)
            }

            Divider()
            footerActions
        }
        .frame(width: 480, height: 520)
        .onAppear {
            enterpriseHostInput = settings.enterpriseHost
            if detectedGHSession == nil {
                detectGitHubCLI()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if step == .repositories && TokenManager.shared.hasToken() {
                loadAccountAccess()
            }
        }
        .sheet(isPresented: $showDeviceAuthSheet) {
            DeviceAuthView { user in
                signedInUser = user
                hasStartedSetup = true
                advanceToRepositories()
            }
        }
        .confirmationDialog(
            "Quit setup?",
            isPresented: $showingQuitConfirm,
            titleVisibility: .visible
        ) {
            Button("Quit", role: .destructive) {
                NSApplication.shared.terminate(nil)
            }
            Button("Continue Setup", role: .cancel) {}
        } message: {
            Text("You can finish setting up GitHub PR Menu Bar anytime by reopening the app.")
        }
    }

    // MARK: - Step Indicator Header

    private var stepIndicatorHeader: some View {
        HStack(spacing: 12) {
            ForEach(Step.allCases, id: \.rawValue) { item in
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(stepColor(for: item))
                            .frame(width: 20, height: 20)
                        if item.rawValue < step.rawValue {
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                        } else {
                            Text("\(item.rawValue + 1)")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(item == step ? .white : .secondary)
                                .monospacedDigit()
                        }
                    }

                    Text(item.title)
                        .font(.caption)
                        .fontWeight(item == step ? .semibold : .regular)
                        .foregroundColor(item == step ? .primary : .secondary)
                }

                if item != .notifications {
                    Spacer(minLength: 4)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func stepColor(for item: Step) -> Color {
        if item.rawValue < step.rawValue { return .green }
        if item == step { return .accentColor }
        return Color.primary.opacity(0.1)
    }

    // MARK: - Step 1: Sign In (§5)

    private var signInStepView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to GitHub PR Menu Bar")
                    .font(.title2)
                    .fontWeight(.semibold)

                Text("Quiet, human-first pull request tracking for public and private repositories.")
                    .font(.callout)
                    .foregroundColor(.secondary)
            }

            // Step 0: gh CLI auto-detected card (shown first when detected)
            if let ghSession = detectedGHSession {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "terminal.fill")
                            .font(.title2)
                            .foregroundColor(.accentColor)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use your GitHub CLI sign-in\(ghSession.login.map { " · @\($0)" } ?? "")")
                                .font(.headline)
                            Text("Imports your existing `gh` credentials for public and private repos into the Keychain.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Button {
                        signInWithGHCLI(ghSession)
                    } label: {
                        HStack {
                            if isValidatingAuth {
                                ProgressView().controlSize(.small)
                            }
                            Text("Continue with GitHub CLI")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isValidatingAuth)
                }
                .padding(16)
                .background(Color.accentColor.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
                )
                .cornerRadius(8)

                Text("Other ways to sign in")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.secondary)
                    .padding(.top, 4)
            } else if isCheckingGH {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking for GitHub CLI sign-in…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            // Primary OAuth Device Flow button (when OAuth App client ID is bundled/configured)
            if GitHubOAuthManager.shared.isDeviceFlowConfigured {
                Button {
                    hasStartedSetup = true
                    applyEnterpriseHost()
                    showDeviceAuthSheet = true
                } label: {
                    Label("Sign in with GitHub", systemImage: "person.badge.key")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            // Personal Access Token option (always works for public + private repos)
            VStack(alignment: .leading, spacing: 8) {
                Button(showPATInput ? "Hide personal access token" : "Use a personal access token instead") {
                    hasStartedSetup = true
                    showPATInput.toggle()
                }
                .buttonStyle(.link)
                .font(.callout)

                if showPATInput || (!GitHubOAuthManager.shared.isDeviceFlowConfigured && detectedGHSession == nil && !isCheckingGH) {
                    VStack(alignment: .leading, spacing: 8) {
                        SecureField("ghp_… or github_pat_…", text: $patInput)
                            .textFieldStyle(.roundedBorder)

                        HStack(spacing: 8) {
                            Button("Create token on GitHub") {
                                let urlStr = "\(settings.webBaseURL)/settings/tokens/new?description=GitHub%20PR%20Menu%20Bar&scopes=repo,read:user,read:org"
                                if let url = URL(string: urlStr) {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                            .font(.caption)

                            Spacer()

                            Button {
                                signInWithPAT()
                            } label: {
                                if isValidatingAuth {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Sign In")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(patInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isValidatingAuth)
                        }

                        Text("Select `repo` (for private repos) or `public_repo` (for public only), plus `read:user`. Stored in macOS Keychain.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.04))
                    .cornerRadius(8)
                }
            }

            // GitHub Enterprise option
            VStack(alignment: .leading, spacing: 8) {
                Button("GitHub Enterprise…") {
                    showEnterpriseField.toggle()
                }
                .buttonStyle(.link)
                .font(.caption)

                if showEnterpriseField {
                    TextField("github.mycompany.com (leave blank for github.com)", text: $enterpriseHostInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .onChange(of: enterpriseHostInput) { _ in
                            applyEnterpriseHost()
                            detectGitHubCLI()
                        }
                }
            }

            if let authError {
                Text(authError)
                    .font(.caption)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Step 2: Repository Access (§5)

    private var repositoryAccessStepView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Repository access")
                    .font(.title2)
                    .fontWeight(.semibold)

                Text("Review which accounts and organizations your token can see, or add any public repository.")
                    .font(.callout)
                    .foregroundColor(.secondary)
            }

            if isLoadingAccounts {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Scanning accessible accounts and organizations…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            } else if !accounts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(accounts) { account in
                        HStack(spacing: 10) {
                            Image(systemName: account.isOrganization ? "building.2" : "person.circle")
                                .foregroundColor(.secondary)
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(account.login)
                                    .font(.body)
                                    .fontWeight(.medium)
                                Text(account.isOrganization ? "Organization" : "Personal account")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            Text("\(account.repoCount) repo\(account.repoCount == 1 ? "" : "s")\(account.privateRepoCount > 0 ? " · \(account.privateRepoCount) private" : "")")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if account.id != accounts.last?.id {
                            Divider()
                        }
                    }
                }
                .background(Color.primary.opacity(0.04))
                .cornerRadius(8)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button("Add repositories or orgs") {
                        let urlStr = "\(settings.webBaseURL)/settings/connections/applications"
                        if let url = URL(string: urlStr) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)

                    Button("Rescan") {
                        loadAccountAccess()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }

                Text("Org not listed? Its owner may need to approve the app or enable SSO on your token.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Watch any public repo by URL
            VStack(alignment: .leading, spacing: 8) {
                Text("Watch a public repository")
                    .font(.headline)

                Text("Track open PRs from public repositories you don't belong to by pasting their URL or `owner/repo`.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    TextField("https://github.com/owner/repo", text: $publicRepoInput)
                        .textFieldStyle(.roundedBorder)

                    Button("Add") {
                        addWatchedRepo()
                    }
                    .disabled(publicRepoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let publicRepoMessage {
                    Text(publicRepoMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if !settings.watchedPublicRepositories.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(settings.watchedPublicRepositories, id: \.self) { repo in
                            HStack {
                                Image(systemName: "globe")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text(repo)
                                    .font(.caption)
                                Spacer()
                                Button {
                                    settings.removeWatchedPublicRepo(repo)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.04))
                    .cornerRadius(6)
                }
            }
        }
    }

    // MARK: - Step 3: Notifications (§5 & §7)

    private var notificationsStepView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Human-only notifications")
                    .font(.title2)
                    .fontWeight(.semibold)

                Text("Get native macOS notifications when a human comments or reviews. Automation bots stay quiet.")
                    .font(.callout)
                    .foregroundColor(.secondary)
            }

            // Live notification banner preview
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.triangle.pull")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor.opacity(0.12))
                    .cornerRadius(6)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("alice requested changes on #3021")
                            .font(.callout)
                            .fontWeight(.semibold)
                        Spacer()
                        Text("now")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Text("owner/repo")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("Can we back off this retry loop when the device is offline?")
                        .font(.caption)
                        .foregroundColor(.primary)
                        .lineLimit(2)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .cornerRadius(10)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Enable native macOS notifications", isOn: $settings.notificationsEnabled)
                    .fontWeight(.medium)

                if settings.notificationsEnabled {
                    Group {
                        Toggle("Human comments on your PR", isOn: $settings.notifyHumanComment)
                        Toggle("Replies in a thread you're in", isOn: $settings.notifyThreadReply)
                        Toggle("Review requested from you", isOn: $settings.notifyReviewRequested)
                        Toggle("Your PR is approved or changes requested", isOn: Binding(
                            get: { settings.notifyApproved && settings.notifyChangesRequested },
                            set: {
                                settings.notifyApproved = $0
                                settings.notifyChangesRequested = $0
                            }
                        ))
                    }
                    .padding(.leading, 16)
                    .font(.callout)
                }
            }

            if let notificationStatusMessage {
                Text(notificationStatusMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Footer

    private var footerActions: some View {
        HStack {
            Button("Quit") {
                if hasStartedSetup {
                    showingQuitConfirm = true
                } else {
                    NSApplication.shared.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
            .foregroundColor(.secondary)

            Spacer()

            if step != .signIn {
                Button("Back") {
                    if let prev = Step(rawValue: step.rawValue - 1) {
                        step = prev
                    }
                }
            }

            switch step {
            case .signIn:
                EmptyView()
            case .repositories:
                Button("Continue") {
                    step = .notifications
                }
                .buttonStyle(.borderedProminent)
            case .notifications:
                Button("Finish Setup") {
                    finishSetup()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    // MARK: - Actions

    private func detectGitHubCLI() {
        isCheckingGH = true
        let host = AppSettings.normalizedHost(enterpriseHostInput)
        Task {
            let detected = await GHCLIDetector.detect(host: host.isEmpty ? "github.com" : host)
            await MainActor.run {
                detectedGHSession = detected
                isCheckingGH = false
            }
        }
    }

    private func applyEnterpriseHost() {
        settings.enterpriseHost = AppSettings.normalizedHost(enterpriseHostInput)
    }

    private func signInWithGHCLI(_ session: DetectedGHCLISession) {
        hasStartedSetup = true
        authError = nil
        isValidatingAuth = true
        applyEnterpriseHost()

        TokenManager.shared.saveToken(session.token)
        settings.authMethod = .ghCLI
        GitHubAPIClient.shared.clearCache()

        Task {
            let user = await GitHubAPIClient.shared.validateToken()
            await MainActor.run {
                isValidatingAuth = false
                if let user {
                    signedInUser = user
                    advanceToRepositories()
                } else {
                    TokenManager.shared.deleteToken()
                    authError = "The GitHub CLI token could not be verified. Try running `gh auth login` or use a Personal Access Token."
                }
            }
        }
    }

    private func signInWithPAT() {
        hasStartedSetup = true
        authError = nil
        let token = patInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }

        isValidatingAuth = true
        applyEnterpriseHost()
        TokenManager.shared.saveToken(token)
        settings.authMethod = .personalAccessToken
        GitHubAPIClient.shared.clearCache()

        Task {
            let user = await GitHubAPIClient.shared.validateToken()
            await MainActor.run {
                isValidatingAuth = false
                if let user {
                    signedInUser = user
                    advanceToRepositories()
                } else {
                    TokenManager.shared.deleteToken()
                    authError = "Token validation failed. Check that the token is active and has `read:user` plus `repo` (or `public_repo`)."
                }
            }
        }
    }

    private func advanceToRepositories() {
        step = .repositories
        loadAccountAccess()
    }

    private func loadAccountAccess() {
        isLoadingAccounts = true
        Task {
            do {
                let result = try await GitHubAPIClient.shared.fetchAccountAccessSummaries()
                await MainActor.run {
                    accounts = result.accounts
                    isLoadingAccounts = false
                }
            } catch {
                await MainActor.run {
                    isLoadingAccounts = false
                }
            }
        }
    }

    private func addWatchedRepo() {
        if let normalized = settings.addWatchedPublicRepo(publicRepoInput) {
            publicRepoInput = ""
            publicRepoMessage = "Added \(normalized)"
        } else {
            publicRepoMessage = "Enter a GitHub repository URL or owner/repo."
        }
    }

    private func finishSetup() {
        settings.hasCompletedSetup = true
        Task {
            if settings.notificationsEnabled {
                let granted = await NotificationManager.shared.requestAuthorization()
                await MainActor.run {
                    notificationStatusMessage = granted ? nil : "Notifications can be enabled later in macOS System Settings."
                }
            }
            await MainActor.run {
                onSetupComplete()
            }
        }
    }
}
