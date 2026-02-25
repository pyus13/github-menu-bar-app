import SwiftUI

struct PRGroupView: View {
    let group: PRGroup
    let prs: [PullRequest]
    @State private var isExpanded: Bool = true

    // Force view to update by generating ID from PR data
    private var viewID: String {
        "\(group.rawValue)-\(prs.count)-\(prs.map { String($0.id) }.joined(separator: ","))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Section Header
            Button(action: {
                isExpanded.toggle()
            }) {
                HStack {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)

                    Text(group.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)

                    Text("(\(prs.count))")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)

                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // PR List
            if isExpanded {
                if prs.isEmpty {
                    Text("No pull requests")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 30)
                        .padding(.vertical, 4)
                } else {
                    ForEach(prs) { pr in
                        PRItemView(pr: pr)
                            .padding(.horizontal, 10)
                    }
                }
            }

            Divider()
                .padding(.vertical, 4)
        }
        .id(viewID)
    }
}
