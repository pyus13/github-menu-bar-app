import Foundation

struct PRFetchResult {
    let viewer: GitHubUser
    let pullRequests: [PullRequest]
    let failedRepos: [String]
}

final class GitHubAPIClient {
    static let shared = GitHubAPIClient()

    private var cachedUser: GitHubUser?
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: config)
    }

    func clearCache() {
        cachedUser = nil
    }

    // MARK: - Authenticated Requests

    private func authToken() throws -> String {
        guard let token = TokenManager.shared.getToken(), !token.isEmpty else {
            throw GitHubAPIError.noToken
        }
        return token
    }

    private func createRESTRequest(endpoint: String) throws -> URLRequest {
        let base = AppSettings.shared.restAPIBaseURL
        guard let url = URL(string: "\(base)\(endpoint)") else {
            throw GitHubAPIError.invalidURL
        }
        let token = try authToken()

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return request
    }

    private func createGraphQLRequest(query: String, variables: [String: Any] = [:]) throws -> URLRequest {
        guard let url = URL(string: AppSettings.shared.graphQLEndpointURL) else {
            throw GitHubAPIError.invalidURL
        }
        let token = try authToken()

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let body: [String: Any] = [
            "query": query,
            "variables": variables
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func execute(_ request: URLRequest, isRetry: Bool = false) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw GitHubAPIError.unknown("Invalid HTTP response")
            }

            if httpResponse.statusCode == 401 {
                if !isRetry && GitHubOAuthManager.shared.hasRefreshToken() {
                    if let refreshed = try? await GitHubOAuthManager.shared.refreshAccessToken() {
                        TokenManager.shared.saveToken(refreshed)
                        var retryRequest = request
                        retryRequest.setValue("Bearer \(refreshed)", forHTTPHeaderField: "Authorization")
                        return try await execute(retryRequest, isRetry: true)
                    }
                }
                throw GitHubAPIError.unauthorized
            }

            if httpResponse.statusCode == 403 || httpResponse.statusCode == 429 {
                let remaining = httpResponse.value(forHTTPHeaderField: "X-RateLimit-Remaining")
                if remaining == "0" || httpResponse.statusCode == 429 {
                    let resetDate = parseResetHeader(httpResponse)
                    throw GitHubAPIError.rateLimitExceeded(resetAt: resetDate)
                }
            }

            return (data, httpResponse)
        } catch let apiError as GitHubAPIError {
            throw apiError
        } catch let urlError as URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                throw GitHubAPIError.offline
            default:
                throw GitHubAPIError.networkError(urlError)
            }
        } catch {
            throw GitHubAPIError.networkError(error)
        }
    }

    private func parseResetHeader(_ response: HTTPURLResponse) -> Date? {
        if let resetStr = response.value(forHTTPHeaderField: "X-RateLimit-Reset"),
           let timestamp = TimeInterval(resetStr) {
            return Date(timeIntervalSince1970: timestamp)
        }
        return Date().addingTimeInterval(60 * 15)
    }

    // MARK: - Current User & Validation

    func getCurrentUser(forceRefresh: Bool = false) async throws -> GitHubUser {
        if !forceRefresh, let cachedUser {
            return cachedUser
        }

        let request = try createRESTRequest(endpoint: "/user")
        let (data, response) = try await execute(request)

        guard response.statusCode == 200 else {
            if response.statusCode == 403 {
                throw GitHubAPIError.unauthorized
            }
            throw GitHubAPIError.unknown("HTTP \(response.statusCode)")
        }

        let user = try JSONDecoder().decode(GitHubUser.self, from: data)
        cachedUser = user
        return user
    }

    func validateToken() async -> GitHubUser? {
        try? await getCurrentUser(forceRefresh: true)
    }

    // MARK: - Primary GraphQL Pull Request Fetch

    func fetchPullRequests() async throws -> PRFetchResult {
        let settings = AppSettings.shared
        let viewer = try await getCurrentUser()

        let openLimit = min(max(settings.maxOpenPRs, 10), 100)
        let mergedLimit = min(max(settings.maxMergedPRs, 0), 50)
        let repoFilterClause = buildIncludeRepoFilter(settings.includedRepositories)

        let openQuery = "is:pr is:open involves:\(viewer.login) archived:false\(repoFilterClause)"
        AppLogger.log("GraphQL open PR query: \(openQuery)", category: "API")

        var combinedById: [Int: PullRequest] = [:]
        var failedRepos: [String] = []

        // 1. Fetch open involved PRs
        let openPRs = try await executePRSearchGraphQL(
            searchQuery: openQuery,
            limit: openLimit,
            viewerLogin: viewer.login,
            isWatchedExternal: false
        )
        for pr in openPRs {
            combinedById[pr.id] = pr
        }

        // 2. Fetch recently merged PRs (last 7 days)
        if mergedLimit > 0 {
            let sevenDaysAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            df.timeZone = TimeZone(identifier: "UTC")
            let dateStr = df.string(from: sevenDaysAgo)
            let mergedQuery = "is:pr is:merged involves:\(viewer.login) merged:>=\(dateStr) archived:false\(repoFilterClause)"

            do {
                let mergedPRs = try await executePRSearchGraphQL(
                    searchQuery: mergedQuery,
                    limit: mergedLimit,
                    viewerLogin: viewer.login,
                    isWatchedExternal: false
                )
                for pr in mergedPRs where combinedById[pr.id] == nil {
                    combinedById[pr.id] = pr
                }
            } catch {
                AppLogger.log("Merged PR search warning: \(error)", category: "API")
            }
        }

        // 3. Fetch open PRs for any explicitly watched public/external repos
        for watchedRepo in settings.watchedPublicRepositories {
            let query = "is:pr is:open repo:\(watchedRepo)"
            do {
                let watchedPRs = try await executePRSearchGraphQL(
                    searchQuery: query,
                    limit: 20,
                    viewerLogin: viewer.login,
                    isWatchedExternal: true
                )
                for pr in watchedPRs where combinedById[pr.id] == nil {
                    combinedById[pr.id] = pr
                }
            } catch GitHubAPIError.unauthorized {
                throw GitHubAPIError.unauthorized
            } catch GitHubAPIError.rateLimitExceeded(let resetAt) {
                throw GitHubAPIError.rateLimitExceeded(resetAt: resetAt)
            } catch GitHubAPIError.offline {
                throw GitHubAPIError.offline
            } catch {
                failedRepos.append(watchedRepo)
                AppLogger.log("Failed to fetch watched repo \(watchedRepo): \(error)", category: "API")
            }
        }

        // 4. Apply excluded repositories filter
        let excludedLower = Set(settings.excludedRepositories.map { $0.lowercased() })
        let filteredPRs = combinedById.values
            .filter { !excludedLower.contains($0.repositoryName.lowercased()) }
            .sorted { $0.updatedAt > $1.updatedAt }

        AppLogger.log("Fetched \(filteredPRs.count) PRs (\(failedRepos.count) failed watched repos)", category: "API")
        return PRFetchResult(viewer: viewer, pullRequests: filteredPRs, failedRepos: failedRepos)
    }

    private func buildIncludeRepoFilter(_ repos: Set<String>) -> String {
        guard !repos.isEmpty else { return "" }
        let sorted = repos.sorted()
        return " " + sorted.map { "repo:\($0)" }.joined(separator: " ")
    }

    private func executePRSearchGraphQL(
        searchQuery: String,
        limit: Int,
        viewerLogin: String,
        isWatchedExternal: Bool
    ) async throws -> [PullRequest] {
        let query = """
        query SearchPullRequests($searchQuery: String!, $limit: Int!) {
          search(query: $searchQuery, type: ISSUE, first: $limit) {
            nodes {
              ... on PullRequest {
                databaseId
                number
                title
                url
                state
                isDraft
                createdAt
                updatedAt
                mergedAt
                reviewDecision
                repository {
                  nameWithOwner
                  isPrivate
                }
                author {
                  __typename
                  login
                  avatarUrl
                  url
                }
                reviewRequests(first: 15) {
                  nodes {
                    requestedReviewer {
                      __typename
                      ... on User {
                        login
                        avatarUrl
                        url
                      }
                    }
                  }
                }
                latestOpinionatedReviews(first: 20) {
                  nodes {
                    databaseId
                    state
                    body
                    submittedAt
                    url
                    author {
                      __typename
                      login
                      avatarUrl
                      url
                    }
                  }
                }
                comments(last: 20) {
                  nodes {
                    databaseId
                    body
                    createdAt
                    url
                    author {
                      __typename
                      login
                      avatarUrl
                      url
                    }
                  }
                }
                reviewThreads(last: 25) {
                  nodes {
                    id
                    isResolved
                    isOutdated
                    path
                    line
                    comments(last: 10) {
                      nodes {
                        databaseId
                        body
                        createdAt
                        url
                        path
                        line
                        author {
                          __typename
                          login
                          avatarUrl
                          url
                        }
                      }
                    }
                  }
                }
                commits(last: 1) {
                  nodes {
                    commit {
                      oid
                      statusCheckRollup {
                        state
                      }
                    }
                  }
                }
              }
            }
          }
          rateLimit {
            remaining
            resetAt
          }
        }
        """

        let request = try createGraphQLRequest(
            query: query,
            variables: ["searchQuery": searchQuery, "limit": limit]
        )

        let (data, httpResponse) = try await execute(request)

        guard httpResponse.statusCode == 200 else {
            throw GitHubAPIError.unknown("GraphQL HTTP \(httpResponse.statusCode)")
        }

        let decoded: GraphQLSearchRoot
        do {
            decoded = try JSONDecoder().decode(GraphQLSearchRoot.self, from: data)
        } catch {
            AppLogger.log("GraphQL decode error: \(error)", category: "API")
            throw GitHubAPIError.decodingError(error)
        }

        if let errors = decoded.errors, !errors.isEmpty {
            let messages = errors.map(\.message)
            if errors.contains(where: { $0.type == "RATE_LIMITED" || $0.message.lowercased().contains("rate limit") }) {
                let resetAt = decoded.data?.rateLimit?.resetAt.flatMap(parseISO8601)
                throw GitHubAPIError.rateLimitExceeded(resetAt: resetAt)
            }
            if decoded.data?.search == nil {
                throw GitHubAPIError.graphQLErrors(messages)
            }
        }

        let nodes = decoded.data?.search?.nodes ?? []
        let viewerLower = viewerLogin.lowercased()

        return nodes.compactMap { node -> PullRequest? in
            guard let dbId = node.databaseId,
                  let number = node.number,
                  let title = node.title,
                  let url = node.url else {
                return nil
            }

            let author = node.author?.toGitHubUser() ?? GitHubUser(id: 0, login: "ghost", typeName: "User")
            let createdAt = parseISO8601(node.createdAt) ?? Date()
            let updatedAt = parseISO8601(node.updatedAt) ?? createdAt
            let mergedAt = node.mergedAt.flatMap(parseISO8601)

            let requestedReviewers: [GitHubUser] = (node.reviewRequests?.nodes ?? []).compactMap { reqNode in
                reqNode.requestedReviewer?.toGitHubUser()
            }

            let reviews: [PRReview] = (node.latestOpinionatedReviews?.nodes ?? []).compactMap { rev in
                guard let revAuthor = rev.author?.toGitHubUser() else { return nil }
                let revDate = parseISO8601(rev.submittedAt) ?? updatedAt
                let idStr = rev.databaseId.map { "review-\($0)" } ?? "review-\(dbId)-\(revAuthor.login)-\(Int(revDate.timeIntervalSince1970))"
                return PRReview(
                    id: idStr,
                    author: revAuthor,
                    state: mapReviewState(rev.state),
                    body: rev.body ?? "",
                    submittedAt: revDate,
                    url: rev.url ?? url
                )
            }

            let issueComments: [PRComment] = (node.comments?.nodes ?? []).compactMap { c in
                guard let cAuthor = c.author?.toGitHubUser() else { return nil }
                let cDate = parseISO8601(c.createdAt) ?? updatedAt
                let idStr = c.databaseId.map { "comment-\($0)" } ?? "comment-\(dbId)-\(cAuthor.login)-\(Int(cDate.timeIntervalSince1970))"
                return PRComment(
                    id: idStr,
                    author: cAuthor,
                    body: c.body ?? "",
                    createdAt: cDate,
                    url: c.url ?? url,
                    isReviewThreadComment: false,
                    isResolved: false
                )
            }

            let reviewThreads: [PRReviewThread] = (node.reviewThreads?.nodes ?? []).map { thread in
                let isResolved = thread.isResolved ?? false
                let threadComments: [PRComment] = (thread.comments?.nodes ?? []).compactMap { tc in
                    guard let tcAuthor = tc.author?.toGitHubUser() else { return nil }
                    let tcDate = parseISO8601(tc.createdAt) ?? updatedAt
                    let idStr = tc.databaseId.map { "rcomment-\($0)" } ?? "rcomment-\(dbId)-\(tcAuthor.login)-\(Int(tcDate.timeIntervalSince1970))"
                    return PRComment(
                        id: idStr,
                        author: tcAuthor,
                        body: tc.body ?? "",
                        createdAt: tcDate,
                        url: tc.url ?? url,
                        path: tc.path ?? thread.path,
                        line: tc.line ?? thread.line,
                        isReviewThreadComment: true,
                        isResolved: isResolved
                    )
                }
                return PRReviewThread(
                    id: thread.id ?? UUID().uuidString,
                    isResolved: isResolved,
                    isOutdated: thread.isOutdated ?? false,
                    path: thread.path,
                    line: thread.line,
                    comments: threadComments
                )
            }

            let commitNode = node.commits?.nodes?.last?.commit
            let checkStatus = mapCheckStatus(commitNode?.statusCheckRollup?.state)
            let decision = node.reviewDecision.flatMap { ReviewDecision(rawValue: $0) }

            let isAuthored = author.login.lowercased() == viewerLower
            let isRequested = requestedReviewers.contains { $0.login.lowercased() == viewerLower }
            let myReviewState = reviews
                .filter { $0.author.login.lowercased() == viewerLower }
                .sorted { $0.submittedAt < $1.submittedAt }
                .last?.state ?? .none

            let normalizedState: String
            if mergedAt != nil || node.state?.uppercased() == "MERGED" {
                normalizedState = "merged"
            } else {
                normalizedState = (node.state ?? "OPEN").lowercased()
            }

            return PullRequest(
                id: dbId,
                number: number,
                title: title,
                htmlUrl: url,
                state: normalizedState,
                draft: node.isDraft ?? false,
                user: author,
                createdAt: createdAt,
                updatedAt: updatedAt,
                mergedAt: mergedAt,
                repositoryName: node.repository?.nameWithOwner ?? "",
                isRepositoryPrivate: node.repository?.isPrivate ?? false,
                headSha: commitNode?.oid,
                requestedReviewers: requestedReviewers,
                reviewDecision: decision,
                checkStatus: checkStatus,
                reviews: reviews,
                comments: issueComments,
                reviewThreads: reviewThreads,
                isAuthoredByCurrentUser: isAuthored,
                isReviewRequestedForCurrentUser: isRequested,
                currentUserReviewState: myReviewState,
                isWatchedExternalRepo: isWatchedExternal
            )
        }
    }

    // MARK: - Authored PR History Stats (GraphQL)

    func fetchAuthoredPRHistory(maxPages: Int = 50) async throws -> PRStatsSnapshot {
        let query = """
        query ViewerPRHistory($after: String) {
          viewer {
            login
            createdAt
            pullRequests(first: 100, after: $after, orderBy: {field: CREATED_AT, direction: DESC}) {
              totalCount
              pageInfo {
                hasNextPage
                endCursor
              }
              nodes {
                createdAt
                state
              }
            }
          }
          rateLimit {
            remaining
            resetAt
          }
        }
        """

        var cursor: String?
        var viewerLogin: String = ""
        var accountCreatedYear: Int = Calendar.current.component(.year, from: Date())
        var totalCountOnGitHub = 0
        var nodes: [PRHistoryNode] = []

        for _ in 0..<maxPages {
            var variables: [String: Any] = [:]
            if let cursor {
                variables["after"] = cursor
            }

            let request = try createGraphQLRequest(query: query, variables: variables)
            let (data, httpResponse) = try await execute(request)

            guard httpResponse.statusCode == 200 else {
                throw GitHubAPIError.unknown("GraphQL HTTP \(httpResponse.statusCode)")
            }

            let decoded: GraphQLPRHistoryRoot
            do {
                decoded = try JSONDecoder().decode(GraphQLPRHistoryRoot.self, from: data)
            } catch {
                AppLogger.log("GraphQL PR history decode error: \(error)", category: "API")
                throw GitHubAPIError.decodingError(error)
            }

            if let errors = decoded.errors, !errors.isEmpty {
                let messages = errors.map(\.message)
                if errors.contains(where: { $0.type == "RATE_LIMITED" || $0.message.lowercased().contains("rate limit") }) {
                    let resetAt = decoded.data?.rateLimit?.resetAt.flatMap(parseISO8601)
                    throw GitHubAPIError.rateLimitExceeded(resetAt: resetAt)
                }
                if decoded.data?.viewer == nil {
                    throw GitHubAPIError.graphQLErrors(messages)
                }
            }

            guard let viewer = decoded.data?.viewer,
                  let connection = viewer.pullRequests else {
                throw GitHubAPIError.unknown("Missing viewer PR history in GraphQL response")
            }

            viewerLogin = viewer.login
            if let createdDate = parseISO8601(viewer.createdAt) {
                accountCreatedYear = Calendar.current.component(.year, from: createdDate)
            }
            totalCountOnGitHub = connection.totalCount ?? totalCountOnGitHub

            for node in connection.nodes ?? [] {
                guard let createdAt = parseISO8601(node.createdAt) else { continue }
                let state: PRHistoryState
                switch node.state?.uppercased() {
                case "MERGED": state = .merged
                case "OPEN": state = .open
                default: state = .closed
                }
                nodes.append(PRHistoryNode(createdAt: createdAt, state: state))
            }

            guard connection.pageInfo?.hasNextPage == true,
                  let nextCursor = connection.pageInfo?.endCursor,
                  !nextCursor.isEmpty else {
                break
            }
            cursor = nextCursor
        }

        AppLogger.log("Fetched \(nodes.count)/\(totalCountOnGitHub) authored PR history nodes for \(viewerLogin)", category: "API")
        return PRStatsSnapshot(
            login: viewerLogin,
            accountCreatedYear: accountCreatedYear,
            fetchedAt: Date(),
            totalCountOnGitHub: max(totalCountOnGitHub, nodes.count),
            nodes: nodes
        )
    }

    // MARK: - Repositories & Organization Access Discovery

    func fetchRepositories(maxPages: Int = 3) async throws -> [GitHubRepository] {
        var allRepos: [GitHubRepository] = []
        let decoder = JSONDecoder()

        for page in 1...maxPages {
            let endpoint = "/user/repos?per_page=100&page=\(page)&sort=updated&affiliation=owner,collaborator,organization_member"
            let request = try createRESTRequest(endpoint: endpoint)
            let (data, response) = try await execute(request)

            guard response.statusCode == 200 else {
                if page == 1 {
                    throw GitHubAPIError.unknown("HTTP \(response.statusCode)")
                }
                break
            }

            let batch = try decoder.decode([GitHubRepository].self, from: data)
            allRepos.append(contentsOf: batch)
            if batch.count < 100 {
                break
            }
        }

        return allRepos.sorted { $0.fullName.lowercased() < $1.fullName.lowercased() }
    }

    func fetchAccountAccessSummaries() async throws -> (accounts: [GitHubAccountAccess], repositories: [GitHubRepository]) {
        let user = try await getCurrentUser()
        let repos = try await fetchRepositories(maxPages: 3)

        var countsByOwner: [String: (total: Int, privateCount: Int, isOrg: Bool)] = [:]
        for repo in repos {
            let owner = repo.owner.login
            var current = countsByOwner[owner] ?? (0, 0, owner.lowercased() != user.login.lowercased())
            current.total += 1
            if repo.isPrivate { current.privateCount += 1 }
            countsByOwner[owner] = current
        }

        // Also fetch org memberships so orgs with 0 visible repos still surface with count 0
        if let orgRequest = try? createRESTRequest(endpoint: "/user/orgs?per_page=100"),
           let (orgData, orgResponse) = try? await execute(orgRequest),
           orgResponse.statusCode == 200,
           let orgs = try? JSONDecoder().decode([RESTGitHubOrg].self, from: orgData) {
            for org in orgs {
                if countsByOwner[org.login] == nil {
                    countsByOwner[org.login] = (0, 0, true)
                }
            }
        }

        if countsByOwner[user.login] == nil {
            countsByOwner[user.login] = (0, 0, false)
        }

        let accounts = countsByOwner.map { login, info in
            GitHubAccountAccess(
                login: login,
                avatarUrl: login.lowercased() == user.login.lowercased() ? user.avatarUrl : "https://\(AppSettings.shared.effectiveHost)/\(login).png?size=64",
                isOrganization: info.isOrg,
                repoCount: info.total,
                privateRepoCount: info.privateCount
            )
        }.sorted { lhs, rhs in
            if lhs.isOrganization != rhs.isOrganization {
                return !lhs.isOrganization // Personal account first
            }
            return lhs.repoCount > rhs.repoCount
        }

        return (accounts, repos)
    }

    func validateRepositoryExists(_ ownerRepo: String) async throws -> GitHubRepository {
        let request = try createRESTRequest(endpoint: "/repos/\(ownerRepo)")
        let (data, response) = try await execute(request)
        guard response.statusCode == 200 else {
            throw GitHubAPIError.unknown("Repository \(ownerRepo) not found or not accessible (HTTP \(response.statusCode)).")
        }
        return try JSONDecoder().decode(GitHubRepository.self, from: data)
    }

    // MARK: - Rate Limit Status

    func getRateLimitStatus() async throws -> (coreLimit: Int, coreRemaining: Int, coreReset: Date, graphQLLimit: Int, graphQLRemaining: Int, graphQLReset: Date) {
        let request = try createRESTRequest(endpoint: "/rate_limit")
        let (data, response) = try await execute(request)

        guard response.statusCode == 200 else {
            throw GitHubAPIError.unknown("HTTP \(response.statusCode)")
        }

        struct RateLimitResponse: Codable {
            struct Bucket: Codable {
                let limit: Int
                let remaining: Int
                let reset: Int
            }
            struct Resources: Codable {
                let core: Bucket
                let graphql: Bucket?
            }
            let resources: Resources
        }

        let parsed = try JSONDecoder().decode(RateLimitResponse.self, from: data)
        let core = parsed.resources.core
        let gql = parsed.resources.graphql ?? core

        return (
            coreLimit: core.limit,
            coreRemaining: core.remaining,
            coreReset: Date(timeIntervalSince1970: TimeInterval(core.reset)),
            graphQLLimit: gql.limit,
            graphQLRemaining: gql.remaining,
            graphQLReset: Date(timeIntervalSince1970: TimeInterval(gql.reset))
        )
    }

    // MARK: - Mapping Helpers

    private func parseISO8601(_ string: String?) -> Date? {
        guard let string else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }

    private func mapReviewState(_ raw: String?) -> ReviewState {
        switch raw?.uppercased() {
        case "APPROVED": return .approved
        case "CHANGES_REQUESTED": return .changesRequested
        case "COMMENTED": return .commented
        case "PENDING": return .pending
        case "DISMISSED": return .dismissed
        default: return .none
        }
    }

    private func mapCheckStatus(_ raw: String?) -> CheckStatus {
        switch raw?.uppercased() {
        case "SUCCESS": return .success
        case "FAILURE", "ERROR": return .failure
        case "PENDING", "EXPECTED": return .pending
        default: return .unknown
        }
    }
}

// MARK: - GraphQL Decodable DTOs

private struct RESTGitHubOrg: Codable {
    let login: String
    let avatar_url: String?
}

private struct GraphQLSearchRoot: Codable {
    let data: GraphQLSearchData?
    let errors: [GraphQLErrorItem]?
}

private struct GraphQLErrorItem: Codable {
    let message: String
    let type: String?
}

private struct GraphQLSearchData: Codable {
    let search: GraphQLSearchConnection?
    let rateLimit: GraphQLRateLimit?
}

private struct GraphQLRateLimit: Codable {
    let remaining: Int?
    let resetAt: String?
}

private struct GraphQLSearchConnection: Codable {
    let nodes: [GraphQLPRNode]?
}

private struct GraphQLActor: Codable {
    let __typename: String?
    let login: String?
    let avatarUrl: String?
    let url: String?

    func toGitHubUser() -> GitHubUser? {
        guard let login, !login.isEmpty else { return nil }
        return GitHubUser(
            id: abs(login.hashValue),
            login: login,
            avatarUrl: avatarUrl ?? "",
            url: url ?? "",
            typeName: __typename
        )
    }
}

private struct GraphQLPRNode: Codable {
    let databaseId: Int?
    let number: Int?
    let title: String?
    let url: String?
    let state: String?
    let isDraft: Bool?
    let createdAt: String?
    let updatedAt: String?
    let mergedAt: String?
    let reviewDecision: String?
    let repository: GraphQLRepository?
    let author: GraphQLActor?
    let reviewRequests: GraphQLReviewRequestConnection?
    let latestOpinionatedReviews: GraphQLReviewConnection?
    let comments: GraphQLCommentConnection?
    let reviewThreads: GraphQLReviewThreadConnection?
    let commits: GraphQLCommitConnection?
}

private struct GraphQLRepository: Codable {
    let nameWithOwner: String?
    let isPrivate: Bool?
}

private struct GraphQLReviewRequestConnection: Codable {
    let nodes: [GraphQLReviewRequestNode]?
}

private struct GraphQLReviewRequestNode: Codable {
    let requestedReviewer: GraphQLActor?
}

private struct GraphQLReviewConnection: Codable {
    let nodes: [GraphQLReviewNode]?
}

private struct GraphQLReviewNode: Codable {
    let databaseId: Int?
    let state: String?
    let body: String?
    let submittedAt: String?
    let url: String?
    let author: GraphQLActor?
}

private struct GraphQLCommentConnection: Codable {
    let nodes: [GraphQLCommentNode]?
}

private struct GraphQLCommentNode: Codable {
    let databaseId: Int?
    let body: String?
    let createdAt: String?
    let url: String?
    let path: String?
    let line: Int?
    let author: GraphQLActor?
}

private struct GraphQLReviewThreadConnection: Codable {
    let nodes: [GraphQLReviewThreadNode]?
}

private struct GraphQLReviewThreadNode: Codable {
    let id: String?
    let isResolved: Bool?
    let isOutdated: Bool?
    let path: String?
    let line: Int?
    let comments: GraphQLCommentConnection?
}

private struct GraphQLCommitConnection: Codable {
    let nodes: [GraphQLCommitNode]?
}

private struct GraphQLCommitNode: Codable {
    let commit: GraphQLCommitDetail?
}

private struct GraphQLCommitDetail: Codable {
    let oid: String?
    let statusCheckRollup: GraphQLStatusCheckRollup?
}

private struct GraphQLStatusCheckRollup: Codable {
    let state: String?
}

private struct GraphQLPRHistoryRoot: Codable {
    let data: GraphQLPRHistoryData?
    let errors: [GraphQLErrorItem]?
}

private struct GraphQLPRHistoryData: Codable {
    let viewer: GraphQLPRHistoryViewer?
    let rateLimit: GraphQLRateLimit?
}

private struct GraphQLPRHistoryViewer: Codable {
    let login: String
    let createdAt: String?
    let pullRequests: GraphQLPRHistoryConnection?
}

private struct GraphQLPRHistoryConnection: Codable {
    let totalCount: Int?
    let pageInfo: GraphQLPageInfo?
    let nodes: [GraphQLPRHistoryNode]?
}

private struct GraphQLPageInfo: Codable {
    let hasNextPage: Bool?
    let endCursor: String?
}

private struct GraphQLPRHistoryNode: Codable {
    let createdAt: String?
    let state: String?
}
