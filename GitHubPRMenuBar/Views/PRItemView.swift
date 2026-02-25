import SwiftUI

struct PRItemView: View {
    let pr: PullRequest

    var body: some View {
        Button(action: {
            openPRInBrowser()
        }) {
            HStack(spacing: 10) {
                // User avatar
                AsyncImage(url: URL(string: pr.user.avatarUrl)) { phase in
                    switch phase {
                    case .empty:
                        Circle()
                            .fill(Color.gray.opacity(0.2))
                            .frame(width: 24, height: 24)
                            .overlay(ProgressView().scaleEffect(0.4))
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 24, height: 24)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
                    case .failure:
                        Circle()
                            .fill(Color.gray.opacity(0.2))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Image(systemName: "person.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundColor(.gray)
                            )
                    @unknown default:
                        Circle()
                            .fill(Color.gray.opacity(0.2))
                            .frame(width: 24, height: 24)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(pr.displayTitle)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .foregroundColor(.primary)

                    Text(pr.repositoryName)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Spacer()

                // Right side indicators
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        // Check status icon
                        if pr.checkStatus != .unknown {
                            checkStatusIcon(for: pr.checkStatus)
                        }
                        // Days open
                        Text("\(pr.daysOpen)d")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                    }

                    // Overdue badge
                    if pr.isOverdue {
                        Text("OVERDUE")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red)
                            .cornerRadius(3)
                    }
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pr.title)
    }

    @ViewBuilder
    private func checkStatusIcon(for status: CheckStatus) -> some View {
        switch status {
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
                .font(.system(size: 12))
        case .failure:
            Image(systemName: "xmark.circle.fill")
                .foregroundColor(.red)
                .font(.system(size: 12))
        case .pending:
            Image(systemName: "clock.fill")
                .foregroundColor(.orange)
                .font(.system(size: 12))
        case .unknown:
            EmptyView()
        }
    }

    private func openPRInBrowser() {
        if let url = URL(string: pr.htmlUrl) {
            NSWorkspace.shared.open(url)
            // Close the popover after opening the link
            NotificationCenter.default.post(name: NSNotification.Name("ClosePopover"), object: nil)
        }
    }
}
