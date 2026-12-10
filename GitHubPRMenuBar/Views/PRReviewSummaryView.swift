import SwiftUI
import AppKit

struct PRReviewSummaryView: View {
    let pr: PullRequest
    let summary: PRReviewSummary
    var recentHumanEvents: [InboxItem] = []
    @ObservedObject var dataStore: PRDataStore
    @State private var showingHiddenBots: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 1. Human Reviewers Verdict Row
            if !summary.reviewerStatuses.isEmpty {
                summaryRow(label: "Reviews") {
                    FlowWrapLayout(spacing: 8) {
                        ForEach(summary.reviewerStatuses) { reviewer in
                            reviewerChip(reviewer)
                        }
                    }
                }
            }

            // 2. Unresolved Threads Row
            if summary.unresolvedHumanThreads > 0 {
                summaryRow(label: "Threads") {
                    HStack(spacing: 4) {
                        Text("\(summary.unresolvedHumanThreads) unresolved")
                            .foregroundColor(.primary)
                            .monospacedDigit()
                        if summary.unresolvedThreadsWaitingOnUser > 0 {
                            Text("·")
                                .foregroundColor(.secondary)
                            HStack(spacing: 3) {
                                Image(systemName: "clock")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                                Text("\(summary.unresolvedThreadsWaitingOnUser) waiting on you")
                                    .foregroundColor(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .font(.caption)
                }
            }

            // 3. Individual Human Activity Timeline (when expanded from Inbox with multiple events)
            if recentHumanEvents.count > 1 {
                summaryRow(label: "Activity") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(recentHumanEvents.prefix(5)) { event in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(event.actor.login) \(event.kind.shortVerb)")
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                if !event.excerpt.isEmpty && event.excerpt != event.prTitle {
                                    Text("— \"\(event.excerpt)\"")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                Spacer(minLength: 4)
                                Text(PRItemView.shortRelativeTime(from: event.timestamp))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .monospacedDigit()
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
            } else if let latest = summary.latestHumanComment {
                // 3b. Latest Human Comment Excerpt
                summaryRow(label: "Latest") {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(latest.authorLogin): \"\(latest.excerpt)\"")
                                .font(.caption)
                                .foregroundColor(.primary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            if let path = latest.path, !path.isEmpty {
                                Text(path)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        Spacer(minLength: 4)

                        Button("Open") {
                            openURL(latest.url)
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }

            // 4. AI Reviewer Rollup
            if let aiRollup = summary.aiReviewRollup {
                summaryRow(label: "AI review") {
                    Text(aiRollup.summaryText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }

            // 5. Optional On-Device Prose Summary (macOS 26+ Foundation Models)
            if let prose = dataStore.proseSummariesByPRId[pr.id] {
                summaryRow(label: "Summary") {
                    Text(prose)
                        .font(.caption)
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if ReviewSummarizer.isOnDeviceSummarizationAvailable && !summary.isEmpty {
                summaryRow(label: "Summary") {
                    if dataStore.summarizingPRIds.contains(pr.id) {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Summarizing on device…")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Button("Summarize") {
                            dataStore.requestOnDeviceSummary(for: pr)
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }

            // 6. Hidden Bot Comments + Show Toggle
            if !summary.hiddenBotComments.isEmpty {
                summaryRow(label: "Hidden") {
                    HStack(spacing: 8) {
                        Text("\(summary.hiddenBotComments.count) bot comment\(summary.hiddenBotComments.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()

                        Button(showingHiddenBots ? "Hide" : "Show") {
                            if reduceMotion {
                                showingHiddenBots.toggle()
                            } else {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    showingHiddenBots.toggle()
                                }
                            }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }

                if showingHiddenBots {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(summary.hiddenBotComments.prefix(6)) { botComment in
                            HStack(alignment: .top, spacing: 6) {
                                Text(botComment.authorLogin)
                                    .font(.caption2)
                                    .fontWeight(.medium)
                                    .foregroundColor(.secondary)
                                Text(botComment.excerpt.isEmpty ? "(no text)" : botComment.excerpt)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(2)
                                Spacer(minLength: 4)
                                Button("Open") {
                                    openURL(botComment.url)
                                }
                                .buttonStyle(.link)
                                .font(.caption2)
                            }
                        }
                    }
                    .padding(.leading, 68)
                }
            }

            if summary.isEmpty {
                Text("No human reviews or comments yet.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // Secondary Quick Actions Bar inside expanded summary
            HStack(spacing: 12) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pr.checkoutCommand, forType: .string)
                } label: {
                    Label("Copy checkout", systemImage: "terminal")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundColor(.secondary)
                .frame(minHeight: 24)

                if let latest = summary.latestHumanComment {
                    Button {
                        openURL(latest.url)
                    } label: {
                        Label("Latest comment", systemImage: "text.bubble")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundColor(.secondary)
                    .frame(minHeight: 24)
                }

                Spacer()

                let isMuted = AppSettings.shared.mutedPRIds.contains(pr.id)
                Button {
                    dataStore.toggleMute(prId: pr.id)
                } label: {
                    Label(isMuted ? "Unmute PR" : "Mute PR", systemImage: isMuted ? "bell" : "bell.slash")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundColor(.secondary)
                .frame(minHeight: 24)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(6)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func summaryRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .frame(width: 60, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func reviewerChip(_ reviewer: ReviewerStatusItem) -> some View {
        HStack(spacing: 3) {
            switch reviewer.state {
            case .approved:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.caption2)
                Text(reviewer.login)
                    .font(.caption)
                    .foregroundColor(.primary)
            case .changesRequested:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundColor(.red)
                    .font(.caption2)
                Text("\(reviewer.login) (changes requested)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            case .pending:
                Image(systemName: "circle.dashed")
                    .foregroundColor(.secondary)
                    .font(.caption2)
                Text("\(reviewer.login) pending")
                    .font(.caption)
                    .foregroundColor(.secondary)
            default:
                Image(systemName: "text.bubble")
                    .foregroundColor(.secondary)
                    .font(.caption2)
                Text(reviewer.login)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func openURL(_ raw: String) {
        if let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
            NotificationCenter.default.post(name: NSNotification.Name("ClosePopover"), object: nil)
        }
    }
}

/// Compact wrapping layout for reviewer pills on macOS 13+
struct FlowWrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 280
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + 4
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + 4
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
