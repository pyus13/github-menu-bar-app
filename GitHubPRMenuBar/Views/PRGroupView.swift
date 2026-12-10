import SwiftUI

struct PRGroupView: View {
    let group: PRGroup
    let prs: [PullRequest]
    let selectedPRId: Int?
    let expandedPRIds: Set<Int>
    let waitingThresholdDays: Int
    @ObservedObject var dataStore: PRDataStore
    let onOpen: (PullRequest) -> Void
    let onToggleExpand: (Int) -> Void

    @State private var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        group: PRGroup,
        prs: [PullRequest],
        selectedPRId: Int?,
        expandedPRIds: Set<Int>,
        waitingThresholdDays: Int,
        dataStore: PRDataStore,
        onOpen: @escaping (PullRequest) -> Void,
        onToggleExpand: @escaping (Int) -> Void
    ) {
        self.group = group
        self.prs = prs
        self.selectedPRId = selectedPRId
        self.expandedPRIds = expandedPRIds
        self.waitingThresholdDays = waitingThresholdDays
        self.dataStore = dataStore
        self.onOpen = onOpen
        self.onToggleExpand = onToggleExpand
        self._isExpanded = State(initialValue: group.defaultExpanded)
    }

    var body: some View {
        // Hide empty groups completely (design spec §1 & §2)
        if !prs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    if reduceMotion {
                        isExpanded.toggle()
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) {
                            isExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 10)

                        Text(group.displayName)
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.secondary)

                        Text("\(prs.count)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()

                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 16)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    ForEach(prs) { pr in
                        let summary = dataStore.summariesByPRId[pr.id]
                            ?? ReviewSummarizer.summarize(pr: pr, currentUserLogin: dataStore.currentUser?.login)
                        PRItemView(
                            pr: pr,
                            summary: summary,
                            showAuthorAvatar: false,
                            showUnreadIndicator: false,
                            isUnread: dataStore.hasUnreadActivity(for: pr.id),
                            isSelected: selectedPRId == pr.id,
                            isExpanded: expandedPRIds.contains(pr.id),
                            isMuted: AppSettings.shared.mutedPRIds.contains(pr.id),
                            waitingThresholdDays: waitingThresholdDays,
                            onOpen: { onOpen(pr) },
                            onToggleExpand: { onToggleExpand(pr.id) },
                            onMarkRead: { dataStore.markRead(prId: pr.id) },
                            onToggleMute: { dataStore.toggleMute(prId: pr.id) },
                            dataStore: dataStore
                        )
                    }
                }
            }
        }
    }
}
