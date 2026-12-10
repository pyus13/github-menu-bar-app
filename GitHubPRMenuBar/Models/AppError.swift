import Foundation

enum AppError: Equatable {
    case offline(lastUpdated: Date?)
    case unauthorized
    case rateLimited(resetAt: Date)
    case noToken
    case network(String)
    case decoding(String)
    case invalidConfiguration(String)

    var bannerMessage: String {
        switch self {
        case .offline(let lastUpdated):
            if let lastUpdated {
                let formatter = DateFormatter()
                formatter.timeStyle = .short
                return "Offline. Showing data from \(formatter.string(from: lastUpdated))."
            }
            return "Offline. Connect to the internet to refresh."
        case .unauthorized:
            return "Your GitHub sign-in has expired or was revoked."
        case .rateLimited(let resetAt):
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            return "GitHub rate limit reached. Resumes at \(formatter.string(from: resetAt))."
        case .noToken:
            return "Not signed in to GitHub."
        case .network(let detail):
            return "Network error: \(detail)"
        case .decoding(let detail):
            return "Couldn't read GitHub response: \(detail)"
        case .invalidConfiguration(let detail):
            return detail
        }
    }

    var requiresReauth: Bool {
        switch self {
        case .unauthorized, .noToken:
            return true
        default:
            return false
        }
    }
}

enum GitHubAPIError: Error {
    case invalidURL
    case noToken
    case unauthorized
    case networkError(Error)
    case offline
    case decodingError(Error)
    case rateLimitExceeded(resetAt: Date?)
    case graphQLErrors([String])
    case unknown(String)
}
