import SwiftUI
import AppKit

struct PRItemView: View {
    let pr: PullRequest
    let summary: PRReviewSummary
    let showAuthorAvatar: Bool
    let showUnreadIndicator: Bool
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
                // Optional leading unread dot (Mail-style) left of the 20 pt icon/avatar column
                if showUnreadIndicator {
                    Circle()
                        .fill(isUnread ? Color.blue : Color.clear)
                        .frame(width: 8, height: 8)
                }

                // Consistent 20 pt leading glyph/avatar column across Review & Mine tabs
                leadingGlyph
                    .frame(width: 20, height: 20)

                // Two-line core info
                VStack(alignment: .leading, spacing: 2) {
                    Text(pr.title)
                        .font(.body)
                        .fontWeight(showUnreadIndicator && isUnread ? .semibold : .regular)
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

                // Trailing column (hover actions OR CI glyph + accessible status label)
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

                            if showUnreadIndicator && isUnread {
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
                        // Line 1 trailing: CI glyph + human comment count (never an unread dot here)
                        HStack(spacing: 6) {
                            if pr.checkStatus != .unknown {
                                checkStatusGlyph(pr.checkStatus)
                            }
                            if summary.newHumanCommentCount > 0 {
                                HStack(spacing: 2) {
                                    Text("\(summary.newHumanCommentCount)")
                                        .font(.caption)
                                        .monospacedDigit()
                                    Image(systemName: "bubble.right")
                                        .font(.caption2)
                                }
                                .foregroundColor(.secondary)
                            } else if summary.humanCommentCount > 0 {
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

                        // Line 2 trailing: colored SF Symbol + .secondary text (≥4.5:1 in light & dark)
                        trailingStatusLabel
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
                    .fill(isHovered ? Color.primary.opacity(0.06) : (isSelected ? Color.accentColor.opacity(0.10) : Color.clear))
            )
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
                Button("Copy `gh pr checkout \(String(pr.number))`") {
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
                if showUnreadIndicator && isUnread {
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
                .font(.body)
                .foregroundColor(prStateColor)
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
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.merge")
                    .font(.caption2)
                    .foregroundColor(.purple)
                Text("Merged")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } else if pr.draft {
            Text("Draft")
                .font(.caption)
                .foregroundColor(.secondary)
        } else if hasChangesRequested {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption2)
                    .foregroundColor(.red)
                Text("Changes requested")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } else if isApproved {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundColor(.green)
                Text("Approved")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } else if pr.isWaitingBeyondThreshold(waitingThresholdDays) {
            HStack(spacing: 3) {
                Image(systemName: "clock")
                    .font(.caption2)
                    .foregroundColor(.orange)
                Text("Waiting \(pr.daysOpen)d")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
        } else {
            Text(pr.daysOpen == 0 ? "Opened today" : "Opened \(pr.daysOpen)d")
                .font(.caption)
                .foregroundColor(.secondary)
                .monospacedDigit()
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

    private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pr.htmlUrl, forType: .string)
    }

    private var accessibilityLabelText: String {
        var parts = [
            "Pull request \(String(pr.number))",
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

// MARK: - Grouped Inbox Row (One row per PR)

struct InboxRowView: View {
    let thread: InboxThreadGroup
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
                // Mail-style 8 pt leading unread dot (reserves consistent column for alignment)
                Circle()
                    .fill(isUnread ? Color.blue : Color.clear)
                    .frame(width: 8, height: 8)
                    .padding(.top, 7)

                AuthorAvatarView(login: thread.latestItem.actor.login, avatarUrl: thread.latestItem.actor.avatarUrl, size: 20)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(thread.prTitle)
                        .font(.body)
                        .fontWeight(isUnread ? .semibold : .regular)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(thread.prTitle)

                    Text("\(thread.subtitleLine) · \(PRItemView.shortRelativeTime(from: thread.timestamp))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !thread.latestCommentExcerpt.isEmpty {
                        Text("\"\(thread.latestCommentExcerpt)\"")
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
                                NSPasteboard.general.setString(thread.targetUrl, forType: .string)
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
                        // Line 1 trailing: CI glyph + human event count if multiple
                        HStack(spacing: 6) {
                            if let checkStatus = pr?.checkStatus, checkStatus != .unknown {
                                checkIcon(checkStatus)
                            }
                            if thread.events.count > 1 {
                                HStack(spacing: 2) {
                                    Text("\(thread.events.count)")
                                        .font(.caption)
                                        .monospacedDigit()
                                    Image(systemName: "bubble.right")
                                        .font(.caption2)
                                }
                                .foregroundColor(.secondary)
                            }
                        }
                        .frame(height: 16)

                        // Line 2 trailing: omit when strongest verdict repeats line 2's verb
                        if shouldShowTrailingVerdict {
                            strongestVerdictLabel
                                .lineLimit(1)
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Color.primary.opacity(0.06) : (isSelected ? Color.accentColor.opacity(0.10) : Color.clear))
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
                    NSPasteboard.general.setString(thread.targetUrl, forType: .string)
                }
                if let pr {
                    Button("Copy `gh pr checkout \(String(pr.number))`") {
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
            .accessibilityLabel(Self.accessibilityLabel(for: thread, pr: pr, isUnread: isUnread))
            .accessibilityAction(named: "Open in Browser") { onOpen() }
            .accessibilityAction(named: "Copy link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(thread.targetUrl, forType: .string)
            }
            .accessibilityAction(named: "Mark read") { onMarkRead() }
            .accessibilityAction(named: "Mute PR") { onToggleMute() }

            if isExpanded, let pr, let summary {
                PRReviewSummaryView(
                    pr: pr,
                    summary: summary,
                    recentHumanEvents: thread.events,
                    dataStore: dataStore
                )
                .transition(.opacity)
            }
        }
    }

    private var shouldShowTrailingVerdict: Bool {
        // Drop trailing state text when it repeats line 2's verb (e.g. "alice approved" + "Approved")
        guard thread.strongestKind != thread.latestItem.kind else { return false }
        return thread.strongestKind == .changesRequested
            || thread.strongestKind == .approved
            || thread.strongestKind == .reviewRequested
    }

    @ViewBuilder
    private var strongestVerdictLabel: some View {
        switch thread.strongestKind {
        case .changesRequested:
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption2)
                    .foregroundColor(.red)
                Text("Changes requested")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        case .approved:
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundColor(.green)
                Text("Approved")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        case .reviewRequested:
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.bubble.fill")
                    .font(.caption2)
                    .foregroundColor(.orange)
                Text("Review requested")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        default:
            EmptyView()
        }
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

    private func toggleExpandAnimated() {
        if reduceMotion {
            onToggleExpand()
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                onToggleExpand()
            }
        }
    }

    static func accessibilityLabel(for thread: InboxThreadGroup, pr: PullRequest?, isUnread: Bool) -> String {
        var parts = [
            "Pull request \(String(thread.prNumber))",
            thread.prTitle,
            thread.repositoryName,
            "\(thread.latestItem.actor.login) \(thread.latestItem.kind.shortVerb)"
        ]
        if thread.strongestKind != thread.latestItem.kind {
            parts.append(thread.strongestKind.badgeText.lowercased())
        }
        if let checkStatus = pr?.checkStatus {
            switch checkStatus {
            case .success: parts.append("checks passing")
            case .failure: parts.append("checks failing")
            case .pending: parts.append("checks pending")
            case .unknown: break
            }
        }
        if thread.events.count > 1 {
            parts.append("\(thread.events.count) human updates")
        }
        if isUnread {
            parts.append("unread")
        }
        return parts.joined(separator: ", ")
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
