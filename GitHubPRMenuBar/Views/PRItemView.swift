import SwiftUI
import AppKit

struct PRItemView: View {
    let pr: PullRequest
    let summary: PRReviewSummary
    let showAuthorAvatar: Bool
    let isUnread: Bool
    let isSelected: Bool
    let isExpanded: Bool
    let isMuted: Bool
    let waitingThresholdDays: Int
    let onOpen: () -> Void
    let onToggleExpand: () -> Void
    let onMarkRead: () -> Void
    let onToggleMute: () -> Void
    @ObservedObject var dataStore: PRDataStore

    @State private var isHovered: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                leadingGlyph

                // Two-line core info
                VStack(alignment: .leading, spacing: 2) {
                    Text(pr.title)
                        .font(.body)
                        .fontWeight(.medium)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(pr.title)

                    HStack(spacing: 4) {
                        Text("\(pr.repositoryName) #\(String(pr.number))")
                        Text("·")
                        Text(pr.user.login)
                        Text("·")
                        Text(Self.shortRelativeTime(from: pr.updatedAt))
                        if isMuted {
                            Image(systemName: "bell.slash.fill")
                                .font(.caption2)
                        }
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Trailing column (hover actions OR status indicators)
                VStack(alignment: .trailing, spacing: 2) {
                    if isHovered {
                        HStack(spacing: 4) {
                            Button {
                                copyLink()
                            } label: {
                                Image(systemName: "link")
                                    .font(.caption)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.secondary)
                            .help("Copy PR link")

                            if isUnread {
                                Button {
                                    onMarkRead()
                                } label: {
                                    Image(systemName: "checkmark.circle")
                                        .font(.caption)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(.secondary)
                                .help("Mark read")
                            }

                            Button {
                                toggleExpandAnimated()
                            } label: {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.secondary)
                            .help(isExpanded ? "Hide review summary" : "Show review summary (Space)")
                        }
                    } else {
                        // Line 1 trailing: at most 2 elements (unread dot / CI / human comment count)
                        HStack(spacing: 6) {
                            if isUnread {
                                Circle()
                                    .fill(Color.blue)
                                    .frame(width: 7, height: 7)
                            }
                            if pr.checkStatus != .unknown {
                                checkStatusGlyph(pr.checkStatus)
                            }
                            if !isUnread && summary.newHumanCommentCount > 0 {
                                HStack(spacing: 2) {
                                    Text("\(summary.newHumanCommentCount)")
                                        .font(.caption)
                                        .monospacedDigit()
                                    Image(systemName: "bubble.right")
                                        .font(.caption2)
                                }
                                .foregroundColor(.secondary)
                            } else if !isUnread && pr.checkStatus == .unknown && summary.humanCommentCount > 0 {
                                HStack(spacing: 2) {
                                    Text("\(summary.humanCommentCount)")
                                        .font(.caption)
                                        .monospacedDigit()
                                    Image(systemName: "bubble.right")
                                        .font(.caption2)
                                }
                                .foregroundColor(.secondary)
                            }
                        }
                        .frame(height: 18)

                        // Line 2 trailing: review state text or quiet waiting/opened age
                        trailingStatusLabel
                            .lineLimit(1)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(rowBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .onTapGesture {
                onOpen()
            }
            .onHover { hovering in
                isHovered = hovering
            }
            .contextMenu {
                Button("Open in Browser") { onOpen() }
                Button("Copy Link") { copyLink() }
                Button("Copy `gh pr checkout \(pr.number)`") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pr.checkoutCommand, forType: .string)
                }
                if let latest = summary.latestHumanComment {
                    Button("Jump to Latest Human Comment") {
                        if let url = URL(string: latest.url) {
                            NSWorkspace.shared.open(url)
                            NotificationCenter.default.post(name: NSNotification.Name("ClosePopover"), object: nil)
                        }
                    }
                }
                Divider()
                Button(isExpanded ? "Hide Review Summary" : "Show Review Summary") {
                    toggleExpandAnimated()
                }
                if isUnread {
                    Button("Mark Read") { onMarkRead() }
                }
                Button(isMuted ? "Unmute PR" : "Mute PR") { onToggleMute() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityLabelText)
            .accessibilityAction(named: "Open in Browser") { onOpen() }
            .accessibilityAction(named: "Copy link") { copyLink() }
            .accessibilityAction(named: "Mark read") { onMarkRead() }
            .accessibilityAction(named: isMuted ? "Unmute PR" : "Mute PR") { onToggleMute() }
            .accessibilityAction(named: isExpanded ? "Hide review summary" : "Show review summary") {
                toggleExpandAnimated()
            }

            if isExpanded {
                PRReviewSummaryView(pr: pr, summary: summary, dataStore: dataStore)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var leadingGlyph: some View {
        if showAuthorAvatar {
            AuthorAvatarView(login: pr.user.login, avatarUrl: pr.user.avatarUrl, size: 20)
        } else {
            Image(systemName: prStateSymbolName)
                .font(.callout)
                .foregroundColor(prStateColor)
                .frame(width: 16, height: 16)
        }
    }

    private var prStateSymbolName: String {
        if pr.isMerged { return "arrow.triangle.merge" }
        if pr.draft { return "doc.text" }
        if pr.isClosedUnmerged { return "xmark.circle" }
        return "arrow.triangle.pull"
    }

    private var prStateColor: Color {
        if pr.isMerged { return .purple }
        if pr.draft { return .secondary }
        if pr.isClosedUnmerged { return .red }
        return .green
    }

    @ViewBuilder
    private func checkStatusGlyph(_ status: CheckStatus) -> some View {
        switch status {
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundColor(.green)
        case .failure:
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundColor(.red)
        case .pending:
            Image(systemName: "clock.fill")
                .font(.caption)
                .foregroundColor(.orange)
        case .unknown:
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailingStatusLabel: some View {
        let hasChangesRequested = pr.reviewDecision == .changesRequested
            || summary.reviewerStatuses.contains(where: { $0.state == .changesRequested })
        let isApproved = pr.reviewDecision == .approved
            || (summary.reviewerStatuses.contains(where: { $0.state == .approved }) && !hasChangesRequested)

        if pr.isMerged {
            Text("Merged")
                .font(.caption)
                .foregroundColor(.purple)
        } else if pr.draft {
            Text("Draft")
                .font(.caption)
                .foregroundColor(.secondary)
        } else if hasChangesRequested {
            Text("Changes requested")
                .font(.caption)
                .foregroundColor(.red)
        } else if isApproved {
            Text("Approved")
                .font(.caption)
                .foregroundColor(.green)
        } else if pr.isWaitingBeyondThreshold(waitingThresholdDays) {
            HStack(spacing: 3) {
                Image(systemName: "clock")
                    .font(.caption2)
                Text("Waiting \(pr.daysOpen)d")
                    .font(.caption)
                    .monospacedDigit()
            }
            .foregroundColor(.orange)
        } else {
            Text(pr.daysOpen == 0 ? "Opened today" : "Opened \(pr.daysOpen)d")
                .font(.caption)
                .foregroundColor(.secondary)
                .monospacedDigit()
        }
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
    }

    private func toggleExpandAnimated() {
        if reduceMotion {
            onToggleExpand()
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                onToggleExpand()
            }
        }
    }

    private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pr.htmlUrl, forType: .string)
    }

    private var accessibilityLabelText: String {
        var parts = [
            "Pull request \(pr.number)",
            pr.title,
            pr.repositoryName,
            "by \(pr.user.login)"
        ]
        if pr.reviewDecision == .changesRequested {
            parts.append("changes requested")
        } else if pr.reviewDecision == .approved {
            parts.append("approved")
        } else if pr.isWaitingBeyondThreshold(waitingThresholdDays) {
            parts.append("waiting \(pr.daysOpen) days")
        }
        switch pr.checkStatus {
        case .success: parts.append("checks passing")
        case .failure: parts.append("checks failing")
        case .pending: parts.append("checks pending")
        case .unknown: break
        }
        if summary.newHumanCommentCount > 0 {
            parts.append("\(summary.newHumanCommentCount) new comments")
        }
        return parts.joined(separator: ", ")
    }

    static func shortRelativeTime(from date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

// MARK: - Inbox Activity Row

struct InboxRowView: View {
    let item: InboxItem
    let pr: PullRequest?
    let summary: PRReviewSummary?
    let isUnread: Bool
    let isSelected: Bool
    let isExpanded: Bool
    let onOpen: () -> Void
    let onToggleExpand: () -> Void
    let onMarkRead: () -> Void
    let onToggleMute: () -> Void
    @ObservedObject var dataStore: PRDataStore

    @State private var isHovered: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                avatarView
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.prTitle)
                        .font(.body)
                        .fontWeight(isUnread ? .semibold : .medium)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(item.prTitle)

                    Text("\(item.actor.login) \(item.kind.actionVerb) · \(item.repositoryName) #\(String(item.prNumber)) · \(PRItemView.shortRelativeTime(from: item.timestamp))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !item.excerpt.isEmpty && item.excerpt != item.prTitle {
                        Text("\"\(item.excerpt)\"")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 4) {
                    if isHovered {
                        HStack(spacing: 4) {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(item.targetUrl, forType: .string)
                            } label: {
                                Image(systemName: "link")
                                    .font(.caption)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.secondary)
                            .help("Copy link")

                            if isUnread {
                                Button {
                                    onMarkRead()
                                } label: {
                                    Image(systemName: "checkmark.circle")
                                        .font(.caption)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(.secondary)
                                .help("Mark read")
                            }

                            if pr != nil {
                                Button {
                                    toggleExpandAnimated()
                                } label: {
                                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(.secondary)
                                .help(isExpanded ? "Hide summary" : "Show review summary (Space)")
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            if isUnread {
                                Circle()
                                    .fill(Color.blue)
                                    .frame(width: 7, height: 7)
                            }
                            if let checkStatus = pr?.checkStatus, checkStatus != .unknown {
                                checkIcon(checkStatus)
                            }
                        }
                        .frame(height: 16)

                        Text(item.kind.badgeText)
                            .font(.caption)
                            .foregroundColor(badgeColor)
                            .lineLimit(1)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .onTapGesture { onOpen() }
            .onHover { isHovered = $0 }
            .contextMenu {
                Button("Open in Browser") { onOpen() }
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.targetUrl, forType: .string)
                }
                if let pr {
                    Button("Copy `gh pr checkout \(pr.number)`") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(pr.checkoutCommand, forType: .string)
                    }
                    Divider()
                    Button(isExpanded ? "Hide Review Summary" : "Show Review Summary") {
                        toggleExpandAnimated()
                    }
                }
                if isUnread {
                    Button("Mark Read") { onMarkRead() }
                }
                Button("Mute PR") { onToggleMute() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(item.actor.login) \(item.kind.actionVerb) pull request \(item.prNumber), \(item.prTitle), \(item.repositoryName)\(isUnread ? ", unread" : "")")
            .accessibilityAction(named: "Open in Browser") { onOpen() }
            .accessibilityAction(named: "Mark read") { onMarkRead() }
            .accessibilityAction(named: "Mute PR") { onToggleMute() }

            if isExpanded, let pr, let summary {
                PRReviewSummaryView(pr: pr, summary: summary, dataStore: dataStore)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var avatarView: some View {
        AuthorAvatarView(login: item.actor.login, avatarUrl: item.actor.avatarUrl, size: 20)
    }

    @ViewBuilder
    private func checkIcon(_ status: CheckStatus) -> some View {
        switch status {
        case .success:
            Image(systemName: "checkmark.circle.fill").font(.caption).foregroundColor(.green)
        case .failure:
            Image(systemName: "xmark.circle.fill").font(.caption).foregroundColor(.red)
        case .pending:
            Image(systemName: "clock.fill").font(.caption).foregroundColor(.orange)
        case .unknown:
            EmptyView()
        }
    }

    private var badgeColor: Color {
        switch item.kind {
        case .approved: return .green
        case .changesRequested: return .red
        case .reviewRequested: return .orange
        default: return .secondary
        }
    }

    private func toggleExpandAnimated() {
        if reduceMotion {
            onToggleExpand()
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                onToggleExpand()
            }
        }
    }
}

struct AuthorAvatarView: View {
    let login: String
    let avatarUrl: String
    let size: CGFloat

    var body: some View {
        if let url = URL(string: avatarUrl), !avatarUrl.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    monogramCircle
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else {
            monogramCircle
        }
    }

    private var monogramCircle: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(0.1))
            Text(String(login.prefix(1)).uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
        }
        .frame(width: size, height: size)
    }
}
