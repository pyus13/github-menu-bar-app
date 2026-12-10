import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct ReviewerStatusItem: Identifiable, Hashable {
    var id: String { login.lowercased() }
    let login: String
    let state: ReviewState // .approved, .changesRequested, .commented, .pending
}

struct AIReviewRollup: Hashable {
    let blockingCount: Int
    let suggestionCount: Int
    let totalComments: Int
    let reviewerLogins: [String]

    var summaryText: String {
        let names = reviewerLogins.joined(separator: ", ")
        var parts: [String] = []
        if blockingCount > 0 {
            parts.append("\(blockingCount) blocking")
        }
        if suggestionCount > 0 {
            parts.append("\(suggestionCount) suggestion\(suggestionCount == 1 ? "" : "s")")
        }
        if parts.isEmpty {
            parts.append("\(totalComments) comment\(totalComments == 1 ? "" : "s")")
        }
        return "\(parts.joined(separator: ", ")) (\(names))"
    }
}

struct LatestHumanComment: Hashable {
    let authorLogin: String
    let excerpt: String
    let url: String
    let timestamp: Date
    let path: String?
}

struct HiddenBotComment: Identifiable, Hashable {
    let id: String
    let authorLogin: String
    let classification: AuthorClassification
    let excerpt: String
    let timestamp: Date
    let url: String
}

struct PRReviewSummary: Hashable {
    let reviewerStatuses: [ReviewerStatusItem]
    let unresolvedHumanThreads: Int
    let unresolvedThreadsWaitingOnUser: Int
    let latestHumanComment: LatestHumanComment?
    let aiReviewRollup: AIReviewRollup?
    let hiddenBotComments: [HiddenBotComment]
    let humanCommentCount: Int
    let newHumanCommentCount: Int

    var isEmpty: Bool {
        reviewerStatuses.isEmpty
            && unresolvedHumanThreads == 0
            && latestHumanComment == nil
            && aiReviewRollup == nil
            && hiddenBotComments.isEmpty
    }
}

enum ReviewSummarizer {
    static func summarize(
        pr: PullRequest,
        currentUserLogin: String?,
        classifier: BotClassifier = .shared,
        readActivityIds: Set<String> = AppSettings.shared.readActivityIds
    ) -> PRReviewSummary {
        let currentLoginLower = currentUserLogin?.lowercased()

        // 1. Human reviewer verdicts + pending requested reviewers
        var latestByReviewer: [String: ReviewerStatusItem] = [:]

        for review in pr.reviews.sorted(by: { $0.submittedAt < $1.submittedAt }) {
            guard classifier.classify(review.author) == .human else { continue }
            guard review.author.login.lowercased() != pr.user.login.lowercased() else { continue }
            let key = review.author.login.lowercased()
            if review.state == .approved || review.state == .changesRequested {
                latestByReviewer[key] = ReviewerStatusItem(login: review.author.login, state: review.state)
            } else if latestByReviewer[key] == nil, review.state == .commented {
                latestByReviewer[key] = ReviewerStatusItem(login: review.author.login, state: .commented)
            }
        }

        for requested in pr.requestedReviewers {
            guard classifier.classify(requested) == .human else { continue }
            let key = requested.login.lowercased()
            if latestByReviewer[key] == nil {
                latestByReviewer[key] = ReviewerStatusItem(login: requested.login, state: .pending)
            }
        }

        let reviewerStatuses = latestByReviewer.values.sorted { lhs, rhs in
            statePriority(lhs.state) < statePriority(rhs.state)
        }

        // 2. Unresolved threads (human-participated)
        var unresolvedHumanThreads = 0
        var waitingOnUserThreads = 0

        for thread in pr.reviewThreads where !thread.isResolved {
            let humanThreadComments = thread.comments.filter { classifier.classify($0.author) == .human }
            guard !humanThreadComments.isEmpty else { continue }
            unresolvedHumanThreads += 1

            if let currentLoginLower,
               let lastHuman = humanThreadComments.last,
               lastHuman.author.login.lowercased() != currentLoginLower {
                // Waiting on current user if they authored the PR or participated in the thread
                let userParticipated = pr.isAuthoredByCurrentUser
                    || humanThreadComments.contains(where: { $0.author.login.lowercased() == currentLoginLower })
                if userParticipated {
                    waitingOnUserThreads += 1
                }
            }
        }

        // 3. Classify all comments & review bodies into Human / AI Reviewer / Automation
        var humanEntries: [(id: String, author: GitHubUser, text: String, date: Date, url: String, path: String?)] = []
        var aiComments: [PRComment] = []
        var hiddenBotComments: [HiddenBotComment] = []

        for comment in pr.allComments {
            let kind = classifier.classify(comment.author)
            let cleaned = cleanExcerpt(comment.body)
            switch kind {
            case .human:
                if !cleaned.isEmpty {
                    humanEntries.append((comment.id, comment.author, cleaned, comment.createdAt, comment.url, comment.path))
                }
            case .aiReviewer:
                aiComments.append(comment)
                hiddenBotComments.append(
                    HiddenBotComment(
                        id: comment.id,
                        authorLogin: comment.author.login,
                        classification: .aiReviewer,
                        excerpt: cleaned,
                        timestamp: comment.createdAt,
                        url: comment.url
                    )
                )
            case .automation:
                hiddenBotComments.append(
                    HiddenBotComment(
                        id: comment.id,
                        authorLogin: comment.author.login,
                        classification: .automation,
                        excerpt: cleaned,
                        timestamp: comment.createdAt,
                        url: comment.url
                    )
                )
            }
        }

        // Include non-empty review bodies too
        for review in pr.reviews {
            let cleaned = cleanExcerpt(review.body)
            guard !cleaned.isEmpty else { continue }
            let kind = classifier.classify(review.author)
            switch kind {
            case .human:
                humanEntries.append((review.id, review.author, cleaned, review.submittedAt, review.url, nil))
            case .aiReviewer:
                let synthetic = PRComment(
                    id: review.id,
                    author: review.author,
                    body: review.body,
                    createdAt: review.submittedAt,
                    url: review.url
                )
                aiComments.append(synthetic)
                hiddenBotComments.append(
                    HiddenBotComment(
                        id: review.id,
                        authorLogin: review.author.login,
                        classification: .aiReviewer,
                        excerpt: cleaned,
                        timestamp: review.submittedAt,
                        url: review.url
                    )
                )
            case .automation:
                hiddenBotComments.append(
                    HiddenBotComment(
                        id: review.id,
                        authorLogin: review.author.login,
                        classification: .automation,
                        excerpt: cleaned,
                        timestamp: review.submittedAt,
                        url: review.url
                    )
                )
            }
        }

        humanEntries.sort { $0.date > $1.date }
        hiddenBotComments.sort { $0.timestamp > $1.timestamp }

        // Prefer latest human comment from someone other than current user; fallback to latest human comment
        let otherHumanEntries = humanEntries.filter {
            $0.author.login.lowercased() != currentLoginLower
        }
        let chosenLatest = otherHumanEntries.first ?? humanEntries.first
        let latestHumanComment = chosenLatest.map {
            LatestHumanComment(
                authorLogin: $0.author.login,
                excerpt: $0.text,
                url: $0.url,
                timestamp: $0.date,
                path: $0.path
            )
        }

        let newHumanCount = otherHumanEntries.filter { !readActivityIds.contains($0.id) }.count

        // 4. AI reviewer rollup
        let aiRollup = buildAIRollup(from: aiComments, pr: pr, classifier: classifier)

        return PRReviewSummary(
            reviewerStatuses: reviewerStatuses,
            unresolvedHumanThreads: unresolvedHumanThreads,
            unresolvedThreadsWaitingOnUser: waitingOnUserThreads,
            latestHumanComment: latestHumanComment,
            aiReviewRollup: aiRollup,
            hiddenBotComments: hiddenBotComments,
            humanCommentCount: otherHumanEntries.count,
            newHumanCommentCount: newHumanCount
        )
    }

    private static func buildAIRollup(
        from aiComments: [PRComment],
        pr: PullRequest,
        classifier: BotClassifier
    ) -> AIReviewRollup? {
        guard !aiComments.isEmpty else { return nil }

        var blocking = 0
        var suggestions = 0
        var logins: [String] = []

        for comment in aiComments {
            let login = classifier.normalizedLogin(comment.author.login)
            if !logins.contains(login) {
                logins.append(login)
            }

            let lower = comment.body.lowercased()
            if lower.contains("high severity")
                || lower.contains("critical")
                || lower.contains("blocking")
                || lower.contains("bug:")
                || lower.contains("security")
                || lower.contains("must fix") {
                blocking += 1
            } else if lower.contains("suggestion")
                || lower.contains("nit")
                || lower.contains("medium severity")
                || lower.contains("low severity")
                || lower.contains("consider")
                || comment.isReviewThreadComment {
                suggestions += 1
            }
        }

        // Also count changes-requested reviews from AI reviewers
        for review in pr.reviews where classifier.classify(review.author) == .aiReviewer && review.state == .changesRequested {
            blocking = max(blocking, 1)
        }

        return AIReviewRollup(
            blockingCount: blocking,
            suggestionCount: suggestions,
            totalComments: aiComments.count,
            reviewerLogins: logins
        )
    }

    private static func statePriority(_ state: ReviewState) -> Int {
        switch state {
        case .changesRequested: return 0
        case .approved: return 1
        case .pending: return 2
        case .commented: return 3
        default: return 4
        }
    }

    // MARK: - Markdown Excerpt Cleanup

    static func cleanExcerpt(_ raw: String, maxLength: Int = 180) -> String {
        var text = raw
        // Strip HTML comments (e.g., <!-- bugbot ... -->)
        text = text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: " ", options: .regularExpression)
        // Strip HTML tags
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        // Strip fenced code blocks to concise marker
        text = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: "[code]", options: .regularExpression)
        // Convert markdown links [label](url) -> label
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^\\)]+\\)", with: "$1", options: .regularExpression)
        // Strip markdown formatting characters
        text = text.replacingOccurrences(of: "[#*_~`>]", with: "", options: .regularExpression)
        // Collapse whitespace/newlines
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if text.count > maxLength {
            let idx = text.index(text.startIndex, offsetBy: maxLength)
            return String(text[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return text
    }

    // MARK: - Optional On-Device Prose Summary (macOS 26+ Foundation Models)

    static var isOnDeviceSummarizationAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    static func generateOnDeviceProseSummary(for pr: PullRequest, classifier: BotClassifier = .shared) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return nil }

            var snippets: [String] = []
            for review in pr.reviews where classifier.classify(review.author) != .automation {
                let cleaned = cleanExcerpt(review.body, maxLength: 240)
                if !cleaned.isEmpty {
                    snippets.append("\(review.author.login) (\(review.state.rawValue)): \(cleaned)")
                }
            }
            for thread in pr.reviewThreads where !thread.isResolved {
                for comment in thread.comments where classifier.classify(comment.author) != .automation {
                    let cleaned = cleanExcerpt(comment.body, maxLength: 240)
                    if !cleaned.isEmpty {
                        let loc = comment.path.map { " on \($0)" } ?? ""
                        snippets.append("\(comment.author.login)\(loc): \(cleaned)")
                    }
                }
            }
            for comment in pr.comments where classifier.classify(comment.author) != .automation {
                let cleaned = cleanExcerpt(comment.body, maxLength: 240)
                if !cleaned.isEmpty {
                    snippets.append("\(comment.author.login): \(cleaned)")
                }
            }

            guard !snippets.isEmpty else { return nil }

            let prompt = """
            Summarize the actionable review feedback on pull request #\(pr.number) ("\(pr.title)") in one short, plain sentence (max 25 words). Example style: "2 asks: back off the retry loop, rename handleAuth."
            Feedback:
            \(snippets.prefix(12).joined(separator: "\n"))
            """

            do {
                let session = LanguageModelSession(
                    instructions: "You summarize GitHub pull request review feedback concisely in one sentence under 25 words. Focus on concrete asks from reviewers."
                )
                let response = try await session.respond(to: prompt)
                let cleaned = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? nil : cleaned
            } catch {
                AppLogger.log("On-device summarization failed: \(error.localizedDescription)", category: "Summary")
                return nil
            }
        }
        #endif
        return nil
    }
}
