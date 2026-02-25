import Foundation

enum GitHubAPIError: Error {
    case invalidURL
    case noToken
    case unauthorized
    case networkError(Error)
    case decodingError(Error)
    case rateLimitExceeded
    case unknown
}

class GitHubAPIClient {
    static let shared = GitHubAPIClient()

    private let baseURL = "https://api.github.com"
    private var currentUser: GitHubUser?
    private var authProvider: GitHubAuthProvider

    private init() {
        // Always use PAT provider (works for both PAT and OAuth tokens)
        authProvider = PATAuthProvider()
    }

    private func createRequest(for endpoint: String) async throws -> URLRequest {
        guard let url = URL(string: "\(baseURL)\(endpoint)") else {
            throw GitHubAPIError.invalidURL
        }

        // Get token from auth provider
        let token = try await authProvider.getAuthToken()

        var request = URLRequest(url: url)
        // GitHub API uses "token" prefix for OAuth tokens (including device flow)
        request.setValue("token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")

        return request
    }

    /// Execute request with automatic token refresh on 401
    private func executeRequest(_ request: URLRequest, isRetry: Bool = false) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                print("❌ Invalid HTTP response")
                throw GitHubAPIError.unknown
            }

            // Log response for debugging
            if httpResponse.statusCode != 200 {
                let responseBody = String(data: data, encoding: .utf8) ?? "Unable to decode response"
                print("❌ API Error \(httpResponse.statusCode): \(responseBody)")
            }

            // If unauthorized, try to refresh token before giving up
            if httpResponse.statusCode == 401 {
                print("🔒 Unauthorized - token may be invalid or expired")

                // Don't retry if this is already a retry attempt
                if !isRetry && GitHubOAuthManager.shared.hasRefreshToken() {
                    print("🔄 Attempting to refresh token...")
                    do {
                        let newToken = try await GitHubOAuthManager.shared.refreshAccessToken()
                        // Save the new access token
                        _ = TokenManager.shared.saveToken(newToken)
                        print("✅ Token refreshed successfully, retrying request...")

                        // Recreate the request with the new token
                        var newRequest = request
                        newRequest.setValue("token \(newToken)", forHTTPHeaderField: "Authorization")

                        // Retry the request (with isRetry flag to prevent infinite loop)
                        return try await executeRequest(newRequest, isRetry: true)
                    } catch {
                        print("❌ Token refresh failed: \(error)")
                        // Fall through to throw unauthorized error
                    }
                }

                throw GitHubAPIError.unauthorized
            }

            return (data, httpResponse)
        } catch let error as GitHubAPIError {
            // Re-throw GitHub API errors
            throw error
        } catch {
            // Wrap network errors
            print("❌ Network error in executeRequest: \(error.localizedDescription)")
            throw GitHubAPIError.networkError(error)
        }
    }

    func getRateLimitStatus() async throws -> (limit: Int, remaining: Int, reset: Date) {
        let request = try await createRequest(for: "/rate_limit")
        let (data, httpResponse) = try await executeRequest(request)

        guard httpResponse.statusCode == 200 else {
            throw GitHubAPIError.unknown
        }

        struct RateLimitResponse: Codable {
            let resources: Resources

            struct Resources: Codable {
                let core: RateLimit
            }

            struct RateLimit: Codable {
                let limit: Int
                let remaining: Int
                let reset: Int
            }
        }

        let decoder = JSONDecoder()
        let rateLimitResponse = try decoder.decode(RateLimitResponse.self, from: data)
        let resetDate = Date(timeIntervalSince1970: TimeInterval(rateLimitResponse.resources.core.reset))

        return (
            limit: rateLimitResponse.resources.core.limit,
            remaining: rateLimitResponse.resources.core.remaining,
            reset: resetDate
        )
    }

    func switchAuthProvider(_ provider: GitHubAuthProvider) {
        authProvider = provider
        clearCache()
    }

    func getCurrentUser() async throws -> GitHubUser {
        if let user = currentUser {
            return user
        }

        let request = try await createRequest(for: "/user")
        let (data, httpResponse) = try await executeRequest(request)

        // Log rate limit info
        logRateLimitInfo(from: httpResponse)

        if httpResponse.statusCode == 403 {
            // Check if it's a rate limit issue
            if let remaining = httpResponse.value(forHTTPHeaderField: "X-RateLimit-Remaining"),
               remaining == "0" {
                throw GitHubAPIError.rateLimitExceeded
            }
            throw GitHubAPIError.unauthorized
        }

        let decoder = JSONDecoder()
        do {
            let user = try decoder.decode(GitHubUser.self, from: data)
            currentUser = user
            return user
        } catch {
            throw GitHubAPIError.decodingError(error)
        }
    }

    private func logRateLimitInfo(from response: HTTPURLResponse) {
        if let limit = response.value(forHTTPHeaderField: "X-RateLimit-Limit"),
           let remaining = response.value(forHTTPHeaderField: "X-RateLimit-Remaining"),
           let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset") {
            print("⚠️ Rate Limit Info: \(remaining)/\(limit) remaining (resets at \(reset))")
        }
    }

    func fetchPullRequests() async throws -> [PullRequest] {
        // Start fresh log with header
        startDebugLog()

        let user = try await getCurrentUser()

        // Get limits from UserDefaults
        let maxOpen = UserDefaults.standard.integer(forKey: "maxOpenPRs")
        let openLimit = maxOpen > 0 ? maxOpen : 30

        let maxMerged = UserDefaults.standard.integer(forKey: "maxMergedPRs")
        let mergedLimit = maxMerged >= 0 ? maxMerged : 20

        // Get selected repositories filter
        let repoFilter = getRepositoryFilter()

        // Log user info and queries
        let queryInfo = """
        📋 API REQUEST INFO
        \(String(repeating: "=", count: 80))
        Current User: \(user.login)
        Max Open PRs: \(openLimit)
        Max Merged PRs: \(mergedLimit)
        Repository Filter: \(repoFilter.isEmpty ? "None (all repos)" : repoFilter)
        \(String(repeating: "-", count: 80))
        """
        print(queryInfo)
        appendToDebugLog(queryInfo)

        // Fetch open PRs using involves (same as GitHub web interface)
        // involves: catches authored, assigned, mentioned, or commented PRs
        // archived:false filters out archived repos
        let openQuery = "is:open is:pr involves:\(user.login) archived:false\(repoFilter)"

        let openQueryLog = """
        🔍 OPEN PRS QUERY:
        Raw: \(openQuery)
        URL Encoded: \(openQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? openQuery)
        Limit: \(openLimit)
        \(String(repeating: "-", count: 80))
        """
        print(openQueryLog)
        appendToDebugLog(openQueryLog)

        let openPRs = try await searchPullRequests(query: openQuery, limit: openLimit)

        // Fetch recently merged PRs (last 7 days)
        let mergedPRs: [PullRequest]
        if mergedLimit > 0 {
            let sevenDaysAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date())!
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd"
            let dateString = dateFormatter.string(from: sevenDaysAgo)

            let mergedQuery = "is:merged is:pr involves:\(user.login) merged:>=\(dateString)\(repoFilter)"

            let mergedQueryLog = """
            🔍 MERGED PRS QUERY:
            Raw: \(mergedQuery)
            URL Encoded: \(mergedQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? mergedQuery)
            Limit: \(mergedLimit)
            \(String(repeating: "-", count: 80))
            """
            print(mergedQueryLog)
            appendToDebugLog(mergedQueryLog)

            mergedPRs = try await searchPullRequests(query: mergedQuery, limit: mergedLimit)
        } else {
            mergedPRs = []
        }

        var allPRs = openPRs + mergedPRs

        let summary = """
        📊 PR FETCH SUMMARY
        Total: \(openPRs.count) open + \(mergedPRs.count) merged = \(allPRs.count) PRs
        \(String(repeating: "-", count: 80))
        """
        print(summary)
        appendToDebugLog(summary)

        // Set user flags and fetch review status for all non-authored PRs
        for i in 0..<allPRs.count {
            allPRs[i].isAuthoredByCurrentUser = allPRs[i].user.login == user.login

            // For PRs not authored by user, check their review state
            // This catches PRs where you were requested but already reviewed (removed from requested_reviewers)
            if !allPRs[i].isAuthoredByCurrentUser {
                // Fetch review state to see if user has reviewed this PR
                allPRs[i].reviewState = try await fetchReviewState(for: allPRs[i], currentUser: user)

                // Consider user "assigned" if they're in requested_reviewers OR have already reviewed
                let inRequestedReviewers = allPRs[i].requestedReviewers?.contains(where: { $0.login == user.login }) ?? false
                let hasReviewed = allPRs[i].reviewState != .none
                allPRs[i].isAssignedToCurrentUser = inRequestedReviewers || hasReviewed
            } else {
                allPRs[i].isAssignedToCurrentUser = false
            }
        }

        // Fetch check status ONLY for open PRs authored by current user
        // (skip checks for PRs where you're just a reviewer - saves 2 API calls per PR)
        let authoredOpenPRs = allPRs.filter { $0.state == "open" && $0.isAuthoredByCurrentUser }

        await withTaskGroup(of: (Int, CheckStatus).self) { group in
            for pr in authoredOpenPRs {
                group.addTask {
                    let status = (try? await self.fetchCheckStatus(for: pr)) ?? .unknown
                    return (pr.id, status)
                }
            }

            for await (prId, status) in group {
                if let index = allPRs.firstIndex(where: { $0.id == prId }) {
                    allPRs[index].checkStatus = status
                }
            }
        }

        return allPRs
    }

    private func searchPullRequests(query: String, limit: Int = 50) async throws -> [PullRequest] {
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let endpoint = "/search/issues?q=\(encodedQuery)&sort=updated&order=desc&per_page=\(limit)"

        let request = try await createRequest(for: endpoint)
        let (data, httpResponse) = try await executeRequest(request)

        if httpResponse.statusCode == 403 {
            throw GitHubAPIError.rateLimitExceeded
        }

        // Log the full API response
        let responseLog = """
        📥 API RESPONSE:
        Status Code: \(httpResponse.statusCode)
        Response Size: \(data.count) bytes
        Raw JSON:
        \(String(data: data, encoding: .utf8) ?? "Unable to decode response")
        \(String(repeating: "-", count: 80))
        """
        print(responseLog)
        appendToDebugLog(responseLog)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        do {
            let searchResponse = try decoder.decode(GitHubSearchResponse.self, from: data)

            let resultLog = """
            ✅ DECODED RESULTS:
            Total Count: \(searchResponse.totalCount)
            Incomplete Results: \(searchResponse.incompleteResults)
            Items Returned: \(searchResponse.items.count)
            \(String(repeating: "-", count: 80))
            """
            print(resultLog)
            appendToDebugLog(resultLog)

            // Fetch full PR details for each result to get requested_reviewers
            // The search API doesn't include this field
            var enrichedPRs: [PullRequest] = []

            let enrichLog = """
            🔄 ENRICHING PR DATA:
            Fetching full details for \(searchResponse.items.count) PRs to get reviewer info...
            \(String(repeating: "-", count: 80))
            """
            print(enrichLog)
            appendToDebugLog(enrichLog)

            for pr in searchResponse.items {
                // Extract owner/repo from repository_url
                let repoPath = pr.repositoryUrl.replacingOccurrences(of: "https://api.github.com/repos/", with: "")
                let components = repoPath.split(separator: "/")

                if components.count >= 2 {
                    let owner = String(components[0])
                    let repo = String(components[1])

                    do {
                        let fullDetails = try await fetchPRDetails(owner: owner, repo: repo, number: pr.number)

                        // Create enriched PR with requested_reviewers
                        var enrichedPR = pr
                        enrichedPR.requestedReviewers = fullDetails.requestedReviewers
                        enrichedPRs.append(enrichedPR)

                        let reviewerNames = fullDetails.requestedReviewers?.map { $0.login }.joined(separator: ", ") ?? "none"
                        let prLog = """
                          PR #\(pr.number): \(reviewerNames)
                        """
                        print(prLog)
                        appendToDebugLog(prLog)
                    } catch {
                        // If we can't fetch details, use the PR as-is
                        print("  ⚠️ PR #\(pr.number): Failed to fetch details, using search result")
                        enrichedPRs.append(pr)
                    }
                } else {
                    enrichedPRs.append(pr)
                }
            }

            let enrichCompleteLog = """
            ✅ ENRICHMENT COMPLETE:
            Successfully enriched \(enrichedPRs.count)/\(searchResponse.items.count) PRs
            \(String(repeating: "-", count: 80))
            """
            print(enrichCompleteLog)
            appendToDebugLog(enrichCompleteLog)

            return enrichedPRs
        } catch {
            let errorLog = """
            ❌ DECODING ERROR:
            \(error)
            \(String(repeating: "-", count: 80))
            """
            print(errorLog)
            appendToDebugLog(errorLog)
            throw GitHubAPIError.decodingError(error)
        }
    }

    private func fetchReviewState(for pr: PullRequest, currentUser: GitHubUser) async throws -> ReviewState {
        // Extract owner and repo from repository URL
        let components = pr.repositoryUrl.components(separatedBy: "/")
        guard components.count >= 2 else {
            return .none
        }

        let owner = components[components.count - 2]
        let repo = components[components.count - 1]

        let endpoint = "/repos/\(owner)/\(repo)/pulls/\(pr.number)/reviews"

        do {
            let request = try await createRequest(for: endpoint)
            let (data, httpResponse) = try await executeRequest(request)

            if httpResponse.statusCode != 200 {
                return .none
            }

            let decoder = JSONDecoder()
            let reviews = try decoder.decode([GitHubReview].self, from: data)

            // Find the latest review by the current user
            let userReviews = reviews.filter { $0.user.login == currentUser.login }
            guard let latestReview = userReviews.last else {
                return .none
            }

            switch latestReview.state.uppercased() {
            case "APPROVED":
                return .approved
            case "CHANGES_REQUESTED":
                return .changesRequested
            case "COMMENTED":
                return .commented
            default:
                return .none
            }
        } catch {
            // If we can't fetch reviews, just return none
            return .none
        }
    }

    private func fetchPRDetails(owner: String, repo: String, number: Int) async throws -> PRDetails {
        let endpoint = "/repos/\(owner)/\(repo)/pulls/\(number)"
        let request = try await createRequest(for: endpoint)
        let (data, httpResponse) = try await executeRequest(request)

        guard httpResponse.statusCode == 200 else {
            throw GitHubAPIError.unknown
        }

        return try JSONDecoder().decode(PRDetails.self, from: data)
    }

    func fetchCheckStatus(for pr: PullRequest) async throws -> CheckStatus {
        // Extract owner/repo from repositoryUrl
        let repoPath = pr.repositoryUrl.replacingOccurrences(of: "https://api.github.com/repos/", with: "")
        let components = repoPath.split(separator: "/")
        guard components.count >= 2 else { return .unknown }

        let owner = String(components[0])
        let repo = String(components[1])

        // Get PR head SHA
        let prDetails = try await fetchPRDetails(owner: owner, repo: repo, number: pr.number)

        // Fetch both check runs AND commit statuses (for legacy CI systems like Kochiku)
        // Check Runs API (newer)
        let checkRunsEndpoint = "/repos/\(owner)/\(repo)/commits/\(prDetails.head.sha)/check-runs"
        let checkRunsRequest = try await createRequest(for: checkRunsEndpoint)
        let (checkRunsData, checkRunsResponse) = try await executeRequest(checkRunsRequest)

        // Commit Status API (older - used by Kochiku and other legacy CI)
        let statusEndpoint = "/repos/\(owner)/\(repo)/commits/\(prDetails.head.sha)/status"
        let statusRequest = try await createRequest(for: statusEndpoint)
        let (statusData, statusResponse) = try await executeRequest(statusRequest)

        var hasCheckRuns = false
        var hasCommitStatuses = false
        var checkRunsStatus: CheckStatus = .unknown
        var commitStatusResult: CheckStatus = .unknown

        // Process Check Runs
        if checkRunsResponse.statusCode == 200,
           let checkRuns = try? JSONDecoder().decode(GitHubCheckRunsResponse.self, from: checkRunsData) {
            hasCheckRuns = checkRuns.totalCount > 0
            checkRunsStatus = processCheckRuns(checkRuns, prNumber: pr.number)
        }

        // Process Commit Statuses (includes Kochiku)
        if statusResponse.statusCode == 200,
           let commitStatus = try? JSONDecoder().decode(GitHubCommitStatus.self, from: statusData) {
            hasCommitStatuses = commitStatus.totalCount > 0
            commitStatusResult = processCommitStatus(commitStatus, prNumber: pr.number)
        }

        // Combine results: if either shows failure, return failure
        if checkRunsStatus == .failure || commitStatusResult == .failure {
            return .failure
        }
        if checkRunsStatus == .pending || commitStatusResult == .pending {
            return .pending
        }
        if checkRunsStatus == .success || commitStatusResult == .success {
            return .success
        }

        return .unknown
    }

    private func processCheckRuns(_ checkRuns: GitHubCheckRunsResponse, prNumber: Int) -> CheckStatus {

        // Log check runs for debugging
        print("📊 Check Runs for PR #\(prNumber):")
        print("   Total count: \(checkRuns.totalCount)")
        for check in checkRuns.checkRuns {
            let conclusionStr = check.conclusion ?? "none"
            print("   - \(check.name): status=\(check.status), conclusion=\(conclusionStr)")
        }

        // Aggregate status
        if checkRuns.totalCount == 0 {
            return .unknown
        }

        let allCompleted = checkRuns.checkRuns.allSatisfy { $0.status == "completed" }
        if !allCompleted {
            let pendingChecks = checkRuns.checkRuns.filter { $0.status != "completed" }.map { $0.name }
            print("   ⏳ Pending check runs: \(pendingChecks.joined(separator: ", "))")
            return .pending
        }

        // Check for failures
        let failedChecks = checkRuns.checkRuns.filter {
            $0.conclusion == "failure" || $0.conclusion == "cancelled" || $0.conclusion == "timed_out"
        }

        if !failedChecks.isEmpty {
            let failedNames = failedChecks.map { $0.name }
            print("   ❌ Failed check runs: \(failedNames.joined(separator: ", "))")
            return .failure
        }

        print("   ✅ All check runs passed")
        return .success
    }

    private func processCommitStatus(_ commitStatus: GitHubCommitStatus, prNumber: Int) -> CheckStatus {
        print("📊 Commit Statuses for PR #\(prNumber):")
        print("   State: \(commitStatus.state)")
        print("   Total count: \(commitStatus.totalCount)")

        for status in commitStatus.statuses {
            print("   - \(status.context): state=\(status.state), description=\(status.description ?? "none")")
        }

        if commitStatus.totalCount == 0 {
            return .unknown
        }

        // Overall state can be: "pending", "success", "failure", "error"
        switch commitStatus.state {
        case "pending":
            let pendingContexts = commitStatus.statuses.filter { $0.state == "pending" }.map { $0.context }
            print("   ⏳ Pending statuses: \(pendingContexts.joined(separator: ", "))")
            return .pending
        case "failure", "error":
            let failedContexts = commitStatus.statuses.filter { $0.state == "failure" || $0.state == "error" }.map { $0.context }
            print("   ❌ Failed statuses: \(failedContexts.joined(separator: ", "))")
            return .failure
        case "success":
            print("   ✅ All commit statuses passed")
            return .success
        default:
            return .unknown
        }
    }

    func validateToken() async -> Bool {
        return await authProvider.validateAuth()
    }

    func clearCache() {
        currentUser = nil
    }

    private func getRepositoryFilter() -> String {
        // Get selected repositories from UserDefaults
        guard let selectedRepos = UserDefaults.standard.array(forKey: "selectedRepositories") as? [String],
              !selectedRepos.isEmpty else {
            return ""
        }

        // Build repo filter query: (repo:owner/repo1 OR repo:owner/repo2)
        let repoQueries = selectedRepos.map { "repo:\($0)" }
        return " (\(repoQueries.joined(separator: " OR ")))"
    }

    func fetchRepositories() async throws -> [GitHubRepository] {
        // Fetch repositories the user has access to
        // This fetches repos where user has push access (can create PRs)
        let endpoint = "/user/repos?per_page=100&sort=updated&affiliation=owner,collaborator,organization_member"

        print("🔍 Fetching repositories from: \(endpoint)")
        let request = try await createRequest(for: endpoint)
        let (data, httpResponse) = try await executeRequest(request)

        print("📊 Repository fetch response: \(httpResponse.statusCode)")

        if httpResponse.statusCode == 403 {
            throw GitHubAPIError.rateLimitExceeded
        }

        guard httpResponse.statusCode == 200 else {
            print("❌ Unexpected status code: \(httpResponse.statusCode)")
            print("Response: \(String(data: data, encoding: .utf8) ?? "Unable to decode")")
            throw GitHubAPIError.unknown
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        do {
            let repos = try decoder.decode([GitHubRepository].self, from: data)
            print("✅ Successfully decoded \(repos.count) repositories")
            return repos.sorted { $0.fullName.lowercased() < $1.fullName.lowercased() }
        } catch {
            print("❌ Decoding error: \(error)")
            print("Response data: \(String(data: data, encoding: .utf8) ?? "Unable to decode")")
            throw GitHubAPIError.decodingError(error)
        }
    }

    private func startDebugLog() {
        // Check if debug logging is enabled
        guard UserDefaults.standard.bool(forKey: "enableDebugLogging") else {
            return
        }

        let timestamp = ISO8601DateFormatter().string(from: Date())
        let logPath = NSHomeDirectory() + "/Desktop/GitHubPRMenuBar-debug.log"

        let header = """
        ================================================================================
        GitHub PR Menu Bar Debug Log
        Timestamp: \(timestamp)
        ================================================================================

        """

        do {
            try header.write(toFile: logPath, atomically: true, encoding: .utf8)
            print("📝 Started new debug log at: \(logPath)")
        } catch {
            print("❌ Failed to start debug log: \(error)")
        }
    }

    private func appendToDebugLog(_ content: String) {
        // Check if debug logging is enabled
        guard UserDefaults.standard.bool(forKey: "enableDebugLogging") else {
            return
        }

        let logPath = NSHomeDirectory() + "/Desktop/GitHubPRMenuBar-debug.log"

        do {
            if FileManager.default.fileExists(atPath: logPath) {
                let fileHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: logPath))
                fileHandle.seekToEndOfFile()
                if let data = content.data(using: .utf8) {
                    fileHandle.write(data)
                }
                fileHandle.closeFile()
            } else {
                try content.write(toFile: logPath, atomically: true, encoding: .utf8)
            }
        } catch {
            print("❌ Failed to append to debug log: \(error)")
        }
    }
}
