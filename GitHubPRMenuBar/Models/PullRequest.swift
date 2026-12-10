import Foundation

enum CheckStatus: String, Codable, Hashable {
    case unknown = "unknown"
    case pending = "pending"
    case success = "success"
    case failure = "failure"
}

enum ReviewState: String, Codable, Hashable {
    case none = "none"
    case approved = "approved"
    case changesRequested = "changes_requested"
    case commented = "commented"
    case pending = "pending"
    case dismissed = "dismissed"
}

enum ReviewDecision: String, Codable, Hashable {
    case approved = "APPROVED"
    case changesRequested = "CHANGES_REQUESTED"
    case reviewRequired = "REVIEW_REQUIRED"
}

struct PRReview: Codable, Identifiable, Hashable {
    let id: String
    let author: GitHubUser
    let state: ReviewState
    let body: String
    let submittedAt: Date
    let url: String
}

struct PRComment: Codable, Identifiable, Hashable {
    let id: String
    let author: GitHubUser
    let body: String
    let createdAt: Date
    let url: String
    let path: String?
    let line: Int?
    let isReviewThreadComment: Bool
    let isResolved: Bool

    init(
        id: String,
        author: GitHubUser,
        body: String,
        createdAt: Date,
        url: String,
        path: String? = nil,
        line: Int? = nil,
        isReviewThreadComment: Bool = false,
        isResolved: Bool = false
    ) {
        self.id = id
        self.author = author
        self.body = body
        self.createdAt = createdAt
        self.url = url
        self.path = path
        self.line = line
        self.isReviewThreadComment = isReviewThreadComment
        self.isResolved = isResolved
    }
}

struct PRReviewThread: Codable, Identifiable, Hashable {
    let id: String
    let isResolved: Bool
    let isOutdated: Bool
    let path: String?
    let line: Int?
    let comments: [PRComment]
}

struct PullRequest: Codable, Identifiable, Hashable {
    let id: Int
    let number: Int
    let title: String
    let htmlUrl: String
    let state: String // "open", "closed", "merged"
    let draft: Bool
    let user: GitHubUser
    let createdAt: Date
    let updatedAt: Date
    let mergedAt: Date?
    let repositoryName: String
    let isRepositoryPrivate: Bool
    let headSha: String?

    var requestedReviewers: [GitHubUser]
    var reviewDecision: ReviewDecision?
    var checkStatus: CheckStatus
    var reviews: [PRReview]
    var comments: [PRComment]
    var reviewThreads: [PRReviewThread]

    var isAuthoredByCurrentUser: Bool
    var isReviewRequestedForCurrentUser: Bool
    var currentUserReviewState: ReviewState
    var isWatchedExternalRepo: Bool

    init(
        id: Int,
        number: Int,
        title: String,
        htmlUrl: String,
        state: String,
        draft: Bool,
        user: GitHubUser,
        createdAt: Date,
        updatedAt: Date,
        mergedAt: Date?,
        repositoryName: String,
        isRepositoryPrivate: Bool = false,
        headSha: String? = nil,
        requestedReviewers: [GitHubUser] = [],
        reviewDecision: ReviewDecision? = nil,
        checkStatus: CheckStatus = .unknown,
        reviews: [PRReview] = [],
        comments: [PRComment] = [],
        reviewThreads: [PRReviewThread] = [],
        isAuthoredByCurrentUser: Bool = false,
        isReviewRequestedForCurrentUser: Bool = false,
        currentUserReviewState: ReviewState = .none,
        isWatchedExternalRepo: Bool = false
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.htmlUrl = htmlUrl
        self.state = state
        self.draft = draft
        self.user = user
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.mergedAt = mergedAt
        self.repositoryName = repositoryName
        self.isRepositoryPrivate = isRepositoryPrivate
        self.headSha = headSha
        self.requestedReviewers = requestedReviewers
        self.reviewDecision = reviewDecision
        self.checkStatus = checkStatus
        self.reviews = reviews
        self.comments = comments
        self.reviewThreads = reviewThreads
        self.isAuthoredByCurrentUser = isAuthoredByCurrentUser
        self.isReviewRequestedForCurrentUser = isReviewRequestedForCurrentUser
        self.currentUserReviewState = currentUserReviewState
        self.isWatchedExternalRepo = isWatchedExternalRepo
    }

    var isMerged: Bool {
        mergedAt != nil || state.lowercased() == "merged"
    }

    var isOpen: Bool {
        state.lowercased() == "open" && !isMerged
    }

    var isClosedUnmerged: Bool {
        state.lowercased() == "closed" && !isMerged
    }

    var daysOpen: Int {
        max(0, Calendar.current.dateComponents([.day], from: createdAt, to: Date()).day ?? 0)
    }

    var daysSinceUpdated: Int {
        max(0, Calendar.current.dateComponents([.day], from: updatedAt, to: Date()).day ?? 0)
    }

    func isWaitingBeyondThreshold(_ thresholdDays: Int) -> Bool {
        guard isOpen, !draft, thresholdDays > 0 else { return false }
        return daysOpen >= thresholdDays
    }

    var checkoutCommand: String {
        if repositoryName.isEmpty {
            return "gh pr checkout \(number)"
        }
        return "gh pr checkout \(number) -R \(repositoryName)"
    }

    var allComments: [PRComment] {
        let threadComments = reviewThreads.flatMap { $0.comments }
        return (comments + threadComments).sorted { $0.createdAt < $1.createdAt }
    }
}

// MARK: - Inbox Activity Model

enum InboxItemKind: String, Codable, Hashable {
    case comment
    case threadReply
    case reviewRequested
    case approved
    case changesRequested
    case reviewCommented

    var actionVerb: String {
        switch self {
        case .comment:
            return "commented on"
        case .threadReply:
            return "replied on"
        case .reviewRequested:
            return "requested your review on"
        case .approved:
            return "approved"
        case .changesRequested:
            return "requested changes on"
        case .reviewCommented:
            return "reviewed"
        }
    }

    var shortVerb: String {
        switch self {
        case .comment:
            return "commented"
        case .threadReply:
            return "replied"
        case .reviewRequested:
            return "requested review"
        case .approved:
            return "approved"
        case .changesRequested:
            return "requested changes"
        case .reviewCommented:
            return "reviewed"
        }
    }

    var badgeText: String {
        switch self {
        case .comment:
            return "Commented"
        case .threadReply:
            return "Replied"
        case .reviewRequested:
            return "Review requested"
        case .approved:
            return "Approved"
        case .changesRequested:
            return "Changes requested"
        case .reviewCommented:
            return "Reviewed"
        }
    }

    var verdictPriority: Int {
        switch self {
        case .changesRequested: return 4
        case .reviewRequested: return 3
        case .approved: return 2
        case .reviewCommented, .threadReply, .comment: return 1
        }
    }
}

struct InboxItem: Identifiable, Hashable, Codable {
    let id: String
    let prId: Int
    let prNumber: Int
    let prTitle: String
    let repositoryName: String
    let prUrl: String
    let targetUrl: String
    let kind: InboxItemKind
    let actor: GitHubUser
    let excerpt: String
    let timestamp: Date
}

/// One grouped Inbox row per PR (newest human event + strongest verdict + all human events for expanded view)
struct InboxThreadGroup: Identifiable, Hashable {
    var id: Int { prId }
    let prId: Int
    let prNumber: Int
    let prTitle: String
    let repositoryName: String
    let prUrl: String
    let latestItem: InboxItem
    let strongestKind: InboxItemKind
    let latestCommentExcerpt: String
    let otherActorLogins: [String]
    let events: [InboxItem]

    var activityIds: [String] {
        events.map(\.id)
    }

    var timestamp: Date {
        latestItem.timestamp
    }

    var targetUrl: String {
        latestItem.targetUrl
    }

    /// Clean line 2 copy, e.g. "carol requested changes · alice, bob +2 · acme/mobile-app #3021 · 2h"
    var subtitleLine: String {
        var actorClause = "\(latestItem.actor.login) \(latestItem.kind.shortVerb)"
        if !otherActorLogins.isEmpty {
            let shown = otherActorLogins.prefix(2).joined(separator: ", ")
            let extraEvents = max(0, events.count - 1)
            actorClause += " · \(shown) +\(extraEvents)"
        } else if events.count > 1 {
            actorClause += " (+\(events.count - 1))"
        }
        return "\(actorClause) · \(repositoryName) #\(String(prNumber))"
    }
}

// MARK: - Repository & Organization Models

struct GitHubRepository: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let fullName: String
    let owner: GitHubRepositoryOwner
    let isPrivate: Bool
    let htmlUrl: String
    let description: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case fullName = "full_name"
        case owner
        case isPrivate = "private"
        case htmlUrl = "html_url"
        case description
    }

    var displayName: String { fullName }
}

struct GitHubRepositoryOwner: Codable, Hashable {
    let login: String
    let id: Int
}

struct GitHubAccountAccess: Identifiable, Hashable, Codable {
    var id: String { login }
    let login: String
    let avatarUrl: String
    let isOrganization: Bool
    let repoCount: Int
    let privateRepoCount: Int
}
