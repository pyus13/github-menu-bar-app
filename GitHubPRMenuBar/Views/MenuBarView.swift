import SwiftUI
import AppKit

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct MenuBarView: View {
    @ObservedObject var dataStore = PRDataStore.shared
    @State private var showingSettings = false
    @State private var showingProfileMenu = false
    @State private var rateLimitInfo: String = ""
    @State private var refreshTrigger = UUID()

    let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("GitHub Pull Requests")
                    .font(.headline)

                Spacer()

                if dataStore.isLoading {
                    ProgressView()
                        .scaleEffect(0.7)
                }

                Button(action: {
                    Task {
                        await dataStore.refresh()
                    }
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .help("Refresh")
                .keyboardShortcut("r", modifiers: .command)

                Button(action: { showingProfileMenu.toggle() }) {
                    if let avatarUrl = dataStore.currentUser?.avatarUrl,
                       let url = URL(string: avatarUrl) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "person.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .frame(width: 22, height: 22)
                        .clipShape(Circle())
                    } else {
                        Image(systemName: "person.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help(dataStore.currentUser.map { "Signed in as \($0.login)" } ?? "Profile")
                .popover(isPresented: $showingProfileMenu, arrowEdge: .bottom) {
                    VStack(spacing: 0) {
                        Button(action: {
                            showingProfileMenu = false
                            if let url = URL(string: "https://square.cloud.looker.com/dashboards/41012") {
                                NSWorkspace.shared.open(url)
                            }
                        }) {
                            HStack(spacing: 8) {
                                Image(systemName: "chart.bar.fill")
                                Text("My contributions")
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)

                        Divider()

                        Button(action: {
                            showingProfileMenu = false
                            if let url = URL(string: "https://square.cloud.looker.com/dashboards/39892") {
                                NSWorkspace.shared.open(url)
                            }
                        }) {
                            HStack(spacing: 8) {
                                Image(systemName: "chart.line.uptrend.xyaxis")
                                Text("Org Trend")
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(minWidth: 160)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            // Error Message Banner (outside ScrollView for better accessibility)
            if let error = dataStore.error {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                            .font(.system(size: 14))

                        Text(error)
                            .font(.system(size: 12))
                            .foregroundColor(.red)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer()
                    }

                    if error.contains("token") || error.contains("Invalid") || error.contains("expired") {
                        Button(action: {
                            showingSettings = true
                        }) {
                            Text("Open Settings")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.red.opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.red.opacity(0.3), lineWidth: 1)
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 6)

                Divider()
            }

            // Scrollable Content Area
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // PR Groups
                    ForEach(PRGroup.allCases, id: \.self) { group in
                        if let prs = dataStore.groupedPRs[group] {
                            PRGroupView(group: group, prs: prs)
                        }
                    }
                }
                .id(refreshTrigger)
            }

            Divider()

            // Footer
            VStack(spacing: 4) {
                if !rateLimitInfo.isEmpty {
                    Text(rateLimitInfo)
                        .font(.system(size: 9))
                        .foregroundColor(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack {
                    if let lastRefresh = dataStore.lastRefreshTime {
                        Text("Updated \(timeAgo(lastRefresh))")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button("Rate Limit") {
                        checkRateLimit()
                    }
                    .font(.system(size: 11))

                    Button("Settings") {
                        showingSettings = true
                    }
                    .font(.system(size: 11))

                    Button("Quit") {
                        NSApplication.shared.terminate(nil)
                    }
                    .font(.system(size: 11))
                    .keyboardShortcut("q", modifiers: .command)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .frame(width: 650)
        .background(
            ZStack {
                // Native macOS blur/vibrancy (real frosted glass effect)
                VisualEffectView(material: .menu, blendingMode: .behindWindow)

                // Dark overlay for black tinted transparency
                Color.black.opacity(0.30)
            }
        )
        .overlay(
            // Glassmorphic border with gradient
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.25),
                            Color.white.opacity(0.10),
                            Color.white.opacity(0.15)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.5
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: Color.black.opacity(0.2), radius: 24, x: 0, y: 12)
        .shadow(color: Color.black.opacity(0.1), radius: 8, x: 0, y: 4)
        .onReceive(timer) { _ in
            // Update refresh trigger every minute to recalculate days/overdue status
            refreshTrigger = UUID()

            // Recalculate overdue status to update menu bar icon
            dataStore.updateOverdueStatus()
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
    }

    private func timeAgo(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))

        if seconds < 60 {
            return "just now"
        } else if seconds < 3600 {
            let minutes = seconds / 60
            return "\(minutes)m ago"
        } else if seconds < 86400 {
            let hours = seconds / 3600
            return "\(hours)h ago"
        } else {
            let days = seconds / 86400
            return "\(days)d ago"
        }
    }

    private func checkRateLimit() {
        Task {
            do {
                let (limit, remaining, reset) = try await GitHubAPIClient.shared.getRateLimitStatus()
                let formatter = DateFormatter()
                formatter.timeStyle = .short
                let resetTime = formatter.string(from: reset)

                await MainActor.run {
                    rateLimitInfo = "Rate Limit: \(remaining)/\(limit) (resets at \(resetTime))"

                    // Auto-hide after 10 seconds
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                        rateLimitInfo = ""
                    }
                }
            } catch {
                await MainActor.run {
                    rateLimitInfo = "Failed to check rate limit: \(error.localizedDescription)"

                    DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                        rateLimitInfo = ""
                    }
                }
            }
        }
    }
}
