import Foundation

enum PRHistoryState: String, Codable, Equatable {
    case open
    case merged
    case closed
}

struct PRHistoryNode: Codable, Equatable {
    let createdAt: Date
    let state: PRHistoryState
}

struct PRPeriodCounts: Codable, Equatable {
    var merged: Int
    var open: Int
    var closed: Int

    var total: Int { merged + open + closed }

    static let zero = PRPeriodCounts(merged: 0, open: 0, closed: 0)

    mutating func record(_ state: PRHistoryState) {
        switch state {
        case .merged: merged += 1
        case .open: open += 1
        case .closed: closed += 1
        }
    }

    mutating func add(_ other: PRPeriodCounts) {
        merged += other.merged
        open += other.open
        closed += other.closed
    }
}

struct PRStatsSnapshot: Codable, Equatable {
    let login: String
    let accountCreatedYear: Int
    let fetchedAt: Date
    let totalCountOnGitHub: Int
    let nodes: [PRHistoryNode]

    var isTruncated: Bool {
        nodes.count < totalCountOnGitHub
    }

    func allTimeCounts() -> PRPeriodCounts {
        var counts = PRPeriodCounts.zero
        for node in nodes {
            counts.record(node.state)
        }
        return counts
    }

    func counts(forYear year: Int, calendar: Calendar = .current) -> PRPeriodCounts {
        var counts = PRPeriodCounts.zero
        for node in nodes where calendar.component(.year, from: node.createdAt) == year {
            counts.record(node.state)
        }
        return counts
    }

    func counts(forYear year: Int, month: Int, calendar: Calendar = .current) -> PRPeriodCounts {
        var counts = PRPeriodCounts.zero
        for node in nodes {
            let comps = calendar.dateComponents([.year, .month], from: node.createdAt)
            if comps.year == year && comps.month == month {
                counts.record(node.state)
            }
        }
        return counts
    }

    func monthlyCounts(forYear year: Int, upToMonth maxMonth: Int, calendar: Calendar = .current) -> [Int: PRPeriodCounts] {
        var buckets: [Int: PRPeriodCounts] = [:]
        for month in 1...max(1, min(12, maxMonth)) {
            buckets[month] = .zero
        }
        for node in nodes {
            let comps = calendar.dateComponents([.year, .month], from: node.createdAt)
            if comps.year == year, let month = comps.month, month >= 1, month <= maxMonth {
                buckets[month, default: .zero].record(node.state)
            }
        }
        return buckets
    }

    func yearlyCounts(calendar: Calendar = .current) -> [Int: PRPeriodCounts] {
        var buckets: [Int: PRPeriodCounts] = [:]
        for node in nodes {
            let year = calendar.component(.year, from: node.createdAt)
            buckets[year, default: .zero].record(node.state)
        }
        return buckets
    }

    func availableYears(referenceDate: Date = Date(), calendar: Calendar = .current) -> [Int] {
        let currentYear = calendar.component(.year, from: referenceDate)
        let earliestNodeYear = nodes.map { calendar.component(.year, from: $0.createdAt) }.min()
        let startYear = min(currentYear, min(accountCreatedYear, earliestNodeYear ?? currentYear))
        return Array((startYear...currentYear).reversed())
    }

    /// Builds a GitHub Pull Requests search URL for all-time, a specific local year, or a specific local month.
    func searchURL(
        webBaseURL: String,
        year: Int? = nil,
        month: Int? = nil,
        calendar: Calendar = .current
    ) -> URL? {
        var parts = ["is:pr", "author:\(login)"]
        if let year {
            let startComps = DateComponents(year: year, month: month ?? 1, day: 1)
            let endComps: DateComponents
            if let month {
                endComps = month == 12
                    ? DateComponents(year: year + 1, month: 1, day: 1)
                    : DateComponents(year: year, month: month + 1, day: 1)
            } else {
                endComps = DateComponents(year: year + 1, month: 1, day: 1)
            }
            if let startDate = calendar.date(from: startComps),
               let nextStart = calendar.date(from: endComps) {
                let endDate = nextStart.addingTimeInterval(-1)
                let formatter = ISO8601DateFormatter()
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.formatOptions = [.withInternetDateTime]
                parts.append("created:\(formatter.string(from: startDate))..\(formatter.string(from: endDate))")
            }
        }

        var components = URLComponents(string: "\(webBaseURL)/pulls")
        components?.queryItems = [URLQueryItem(name: "q", value: parts.joined(separator: " "))]
        return components?.url
    }
}
