import Foundation

enum PRGroup: String, CaseIterable {
    case needsYourReview = "Needs your review"
    case returnedToYou = "Returned to you"
    case approved = "Approved"
    case waitingForReviewers = "Waiting for reviewers"
    case drafts = "Drafts"
    case mergingAndMerged = "Merging and recently merged"
    case waitingForAuthor = "Waiting for author"

    var displayName: String {
        return self.rawValue
    }
}
