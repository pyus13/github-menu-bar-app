import Foundation

enum PopoverTab: String, CaseIterable, Identifiable {
    case inbox = "Inbox"
    case review = "Review"
    case mine = "Mine"
    case stats = "Stats"

    var id: String { rawValue }
}

enum PRGroup: String, CaseIterable, Identifiable {
    case returnedToYou = "Returned to you"
    case approved = "Approved & ready"
    case waitingForReviewers = "Waiting for reviewers"
    case drafts = "Drafts"
    case recentlyMerged = "Recently merged"

    var id: String { rawValue }

    var displayName: String { rawValue }

    var defaultExpanded: Bool {
        self != .recentlyMerged
    }
}
