import Foundation

enum CheckStatus: String, Codable {
    case unknown = "unknown"
    case pending = "pending"
    case success = "success"
    case failure = "failure"
}

struct PullRequest: Codable, Identifiable {
    let id: Int
    let number: Int
    let title: String
    let htmlUrl: String
    let state: String
    let draft: Bool
    let user: GitHubUser
    let createdAt: Date
    let updatedAt: Date
    let mergedAt: Date?
    var requestedReviewers: [GitHubUser]?
    let repositoryUrl: String

    var reviewState: ReviewState = .none
    var isAuthoredByCurrentUser: Bool = false
    var isAssignedToCurrentUser: Bool = false
    var checkStatus: CheckStatus = .unknown

    enum CodingKeys: String, CodingKey {
        case id
        case number
        case title
        case htmlUrl = "html_url"
        case state
        case draft
        case user
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case mergedAt = "merged_at"
        case requestedReviewers = "requested_reviewers"
        case repositoryUrl = "repository_url"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        number = try container.decode(Int.self, forKey: .number)
        title = try container.decode(String.self, forKey: .title)
        htmlUrl = try container.decode(String.self, forKey: .htmlUrl)
        state = try container.decode(String.self, forKey: .state)
        draft = try container.decodeIfPresent(Bool.self, forKey: .draft) ?? false
        user = try container.decode(GitHubUser.self, forKey: .user)
        repositoryUrl = try container.decode(String.self, forKey: .repositoryUrl)

        // Parse dates
        let dateFormatter = ISO8601DateFormatter()
        let createdAtString = try container.decode(String.self, forKey: .createdAt)
        createdAt = dateFormatter.date(from: createdAtString) ?? Date()

        let updatedAtString = try container.decode(String.self, forKey: .updatedAt)
        updatedAt = dateFormatter.date(from: updatedAtString) ?? Date()

        if let mergedAtString = try container.decodeIfPresent(String.self, forKey: .mergedAt) {
            mergedAt = dateFormatter.date(from: mergedAtString)
        } else {
            mergedAt = nil
        }

        requestedReviewers = try container.decodeIfPresent([GitHubUser].self, forKey: .requestedReviewers)
    }

    var repositoryName: String {
        // Extract repo name from URL: https://api.github.com/repos/owner/repo
        let components = repositoryUrl.components(separatedBy: "/")
        if components.count >= 2 {
            let owner = components[components.count - 2]
            let repo = components[components.count - 1]
            return "\(owner)/\(repo)"
        }
        return ""
    }

    var displayTitle: String {
        return "#\(number): \(title)"
    }

    var daysOpen: Int {
        let calendar = Calendar.current
        let now = Date()
        let components = calendar.dateComponents([.day], from: createdAt, to: now)
        return components.day ?? 0
    }

    var isOverdue: Bool {
        let threshold = UserDefaults.standard.integer(forKey: "overdueThresholdDays")
        return threshold > 0 && daysOpen > threshold
    }
}

enum ReviewState: String {
    case none = "none"
    case approved = "approved"
    case changesRequested = "changes_requested"
    case commented = "commented"
    case pending = "pending"
}

struct GitHubSearchResponse: Codable {
    let totalCount: Int
    let incompleteResults: Bool
    let items: [PullRequest]

    enum CodingKeys: String, CodingKey {
        case totalCount = "total_count"
        case incompleteResults = "incomplete_results"
        case items
    }
}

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

    var displayName: String {
        return fullName
    }
}

struct GitHubRepositoryOwner: Codable, Hashable {
    let login: String
    let id: Int
}

struct GitHubReview: Codable {
    let id: Int
    let user: GitHubUser
    let state: String
    let submittedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case user
        case state
        case submittedAt = "submitted_at"
    }
}

struct GitHubCheckRunsResponse: Codable {
    let totalCount: Int
    let checkRuns: [GitHubCheckRun]

    enum CodingKeys: String, CodingKey {
        case totalCount = "total_count"
        case checkRuns = "check_runs"
    }
}

struct GitHubCheckRun: Codable {
    let id: Int
    let name: String
    let status: String
    let conclusion: String?
}

struct PRDetails: Codable {
    let head: PRHead
    let requestedReviewers: [GitHubUser]?

    enum CodingKeys: String, CodingKey {
        case head
        case requestedReviewers = "requested_reviewers"
    }
}

struct PRHead: Codable {
    let sha: String
}

// Commit Status API (older, used by Kochiku and legacy CI)
struct GitHubCommitStatus: Codable {
    let state: String  // "pending", "success", "failure", "error"
    let statuses: [GitHubStatus]
    let totalCount: Int

    enum CodingKeys: String, CodingKey {
        case state
        case statuses
        case totalCount = "total_count"
    }
}

struct GitHubStatus: Codable {
    let id: Int
    let state: String  // "pending", "success", "failure", "error"
    let description: String?
    let targetUrl: String?
    let context: String  // CI name like "Kochiku", "continuous-integration/jenkins"
    let createdAt: String
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case state
        case description
        case targetUrl = "target_url"
        case context
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}
