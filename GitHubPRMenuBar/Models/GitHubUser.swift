import Foundation

enum AuthorClassification: String, Codable, CaseIterable, Identifiable {
    case human = "human"
    case aiReviewer = "ai_reviewer"
    case automation = "automation"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .human:
            return "Human"
        case .aiReviewer:
            return "AI Reviewer"
        case .automation:
            return "Automation"
        }
    }

    var description: String {
        switch self {
        case .human:
            return "Shows in Inbox and triggers notifications"
        case .aiReviewer:
            return "Collapsed into PR review summary"
        case .automation:
            return "Hidden by default"
        }
    }
}

struct GitHubUser: Codable, Identifiable, Hashable {
    let id: Int
    let login: String
    let avatarUrl: String
    let url: String
    let typeName: String?
    let name: String?

    enum CodingKeys: String, CodingKey {
        case id
        case login
        case avatarUrl = "avatar_url"
        case url
        case typeName = "type"
        case name
    }

    init(
        id: Int,
        login: String,
        avatarUrl: String = "",
        url: String = "",
        typeName: String? = nil,
        name: String? = nil
    ) {
        self.id = id
        self.login = login
        self.avatarUrl = avatarUrl
        self.url = url
        self.typeName = typeName
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        login = try container.decode(String.self, forKey: .login)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? abs(login.hashValue)
        avatarUrl = try container.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        typeName = try container.decodeIfPresent(String.self, forKey: .typeName)
        name = try container.decodeIfPresent(String.self, forKey: .name)
    }
}
