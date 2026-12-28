import SwiftUI
import AppKit

struct PRStatsView: View {
    @ObservedObject var dataStore: PRDataStore
    @ObservedObject var settings: AppSettings

    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var byYear: Bool
    @State private var hoveredRowId: String?

    init(dataStore: PRDataStore, settings: AppSettings, initialByYear: Bool = false) {
        self.dataStore = dataStore
        self.settings = settings
        self._byYear = State(initialValue: initialByYear)
    }

    private let muted = Color.primary.opacity(0.68)

    private struct StatRow: Identifiable {
        let id: String
        let label: String
        let counts: PRPeriodCounts
        let year: Int
        let month: Int?
    }

    private var currentYear: Int {
        Calendar.current.component(.year, from: Date())
    }

    private var currentMonth: Int {
        Calendar.current.component(.month, from: Date())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("PRs you opened")
                    .font(.headline)
                Spacer()
                Text("All repositories")
                    .font(.callout)
                    .foregroundStyle(muted)
            }
            .padding(.top, 12)

            if let stats = dataStore.prStats {
                loadedContent(stats)
            } else if dataStore.isLoadingStats {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading PR history…")
                        .font(.callout)
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 190)
            } else if let error = dataStore.statsError {
                VStack(spacing: 8) {
                    Image(systemName: isOfflineError(error) ? "wifi.slash" : "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(muted)
                    Text("Couldn’t load your PR history")
                        .font(.headline)
                    Button("Try again") {
                        Task { await dataStore.refreshStatsIfNeeded(force: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(dataStore.isLoadingStats)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 190)
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading PR history…")
                        .font(.callout)
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 190)
            }
        }
        .padding(.horizontal, 16)
        .monospacedDigit()
        .task {
            await dataStore.refreshStatsIfNeeded(force: false)
            syncSelectedYearIfNeeded()
        }
        .onChange(of: dataStore.prStats?.fetchedAt) { _ in
            syncSelectedYearIfNeeded()
        }
    }

    @ViewBuilder
    private func loadedContent(_ stats: PRStatsSnapshot) -> some View {
        let thisMonthCounts = stats.counts(forYear: currentYear, month: currentMonth)
        let thisYearCounts = stats.counts(forYear: currentYear)
        let allTimeCounts = stats.allTimeCounts()
        let years = stats.availableYears()

        HStack(spacing: 0) {
            metricButton(
                title: "This month",
                count: thisMonthCounts.total,
                url: stats.searchURL(webBaseURL: settings.webBaseURL, year: currentYear, month: currentMonth)
            )
            Divider().frame(height: 32)
            metricButton(
                title: "This year",
                count: thisYearCounts.total,
                url: stats.searchURL(webBaseURL: settings.webBaseURL, year: currentYear)
            )
            Divider().frame(height: 32)
            metricButton(
                title: "All time",
                count: allTimeCounts.total,
                url: stats.searchURL(webBaseURL: settings.webBaseURL)
            )
        }
        .padding(.vertical, 12)

        Divider()

        if allTimeCounts.total == 0 {
            emptyMessage("No PRs yet", "Your history starts when you open a pull request.")
        } else {
            HStack {
                if byYear {
                    Text("Years with PRs")
                        .font(.callout.weight(.medium))
                } else {
                    Picker("Year", selection: $selectedYear) {
                        ForEach(years, id: \.self) { year in
                            Text(String(year)).tag(year)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Spacer()
                Picker("Group by", selection: $byYear) {
                    Text("Months").tag(false)
                    Text("Years").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .frame(height: 42)

            let summaryCounts = byYear ? allTimeCounts : stats.counts(forYear: selectedYear)
            if summaryCounts.total == 0 {
                emptyMessage(
                    "No PRs opened in \(String(selectedYear))",
                    "Choose another year to see your history."
                )
            } else {
                let rows = buildRows(for: stats, years: years)
                let maxTotal = rows.map { $0.counts.total }.max() ?? 1

                HStack(spacing: 0) {
                    Text(byYear ? "Year" : "Month")
                    Spacer()
                    Text("Opened").frame(width: 57, alignment: .trailing)
                    Text("Merged")
                        .frame(width: 63, alignment: .trailing)
                        .help("PRs from this period that have since merged")
                    Text("Still open").frame(width: 60, alignment: .trailing)
                    Text("Closed")
                        .frame(width: 56, alignment: .trailing)
                        .help("Closed without merging")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
                .frame(height: 20)

                if rows.count > 12 {
                    ScrollView {
                        rowsStack(rows: rows, maxTotal: maxTotal, stats: stats)
                    }
                    .frame(maxHeight: 260)
                } else {
                    rowsStack(rows: rows, maxTotal: maxTotal, stats: stats)
                }

                Divider()

                dataRow(
                    label: "Total",
                    counts: summaryCounts,
                    maximum: 0,
                    isHovered: false
                )
                .frame(height: 32)
            }
        }
    }

    private func rowsStack(rows: [StatRow], maxTotal: Int, stats: PRStatsSnapshot) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                let isClickable = row.counts.total > 0
                Button {
                    guard isClickable,
                          let url = stats.searchURL(webBaseURL: settings.webBaseURL, year: row.year, month: row.month) else {
                        return
                    }
                    openURL(url)
                } label: {
                    dataRow(
                        label: row.label,
                        counts: row.counts,
                        maximum: maxTotal,
                        isHovered: isClickable && hoveredRowId == row.id
                    )
                }
                .buttonStyle(.plain)
                .disabled(!isClickable)
                .onHover { hovering in
                    hoveredRowId = (hovering && isClickable) ? row.id : (hoveredRowId == row.id ? nil : hoveredRowId)
                }
                .help(isClickable ? "View these PRs on GitHub" : "")
            }
        }
        .padding(.vertical, 4)
    }

    private func buildRows(for stats: PRStatsSnapshot, years: [Int]) -> [StatRow] {
        if byYear {
            let yearly = stats.yearlyCounts()
            return years.compactMap { year in
                guard let counts = yearly[year], counts.total > 0 else { return nil }
                return StatRow(id: String(year), label: String(year), counts: counts, year: year, month: nil)
            }
        }

        let shortMonths = Calendar.current.shortMonthSymbols
        let endMonth = selectedYear == currentYear ? currentMonth : 12
        let monthly = stats.monthlyCounts(forYear: selectedYear, upToMonth: endMonth)
        return (1...endMonth).reversed().map { month in
            let counts = monthly[month] ?? .zero
            let label = (month - 1 < shortMonths.count) ? shortMonths[month - 1] : "\(month)"
            return StatRow(
                id: String(format: "%04d-%02d", selectedYear, month),
                label: label,
                counts: counts,
                year: selectedYear,
                month: month
            )
        }
    }

    private func metricButton(title: String, count: Int, url: URL?) -> some View {
        Button {
            if let url { openURL(url) }
        } label: {
            VStack(spacing: 2) {
                Text(count.formatted())
                    .font(.title.weight(.semibold))
                Text(title)
                    .font(.callout)
                    .foregroundStyle(muted)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(url == nil)
        .help(url != nil ? "Open on GitHub" : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(count) pull requests opened")
    }

    private func emptyMessage(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.bar")
                .font(.title2)
                .foregroundStyle(muted)
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 150)
    }

    private func dataRow(label: String, counts: PRPeriodCounts, maximum: Int, isHovered: Bool) -> some View {
        HStack(spacing: 0) {
            Text(label)
                .frame(width: 38, alignment: .leading)
            if maximum > 0 {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(nsColor: .linkColor))
                        .frame(
                            width: counts.total > 0
                                ? max(1.5, geo.size.width * CGFloat(counts.total) / CGFloat(maximum))
                                : 0
                        )
                        .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 7)
            } else {
                Spacer()
            }
            Text(counts.total.formatted())
                .fontWeight(.semibold)
                .frame(width: 57, alignment: .trailing)
            Text(counts.total == 0 ? "" : counts.merged.formatted())
                .frame(width: 63, alignment: .trailing)
            Text(counts.total == 0 ? "" : counts.open.formatted())
                .frame(width: 60, alignment: .trailing)
            Text(counts.total == 0 ? "" : counts.closed.formatted())
                .frame(width: 56, alignment: .trailing)
        }
        .font(.callout.weight(maximum == 0 ? .semibold : .regular))
        .foregroundStyle(counts.total == 0 ? muted : .primary)
        .frame(height: 21)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .padding(.horizontal, -4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(counts.total) opened, \(counts.merged) merged, \(counts.open) still open, \(counts.closed) closed without merging")
    }

    private func syncSelectedYearIfNeeded() {
        guard let stats = dataStore.prStats else { return }
        let years = stats.availableYears()
        if !years.contains(selectedYear), let newest = years.first {
            selectedYear = newest
        }
    }

    private func isOfflineError(_ error: AppError) -> Bool {
        if case .offline = error { return true }
        return false
    }

    private func openURL(_ url: URL) {
        NSWorkspace.shared.open(url)
        NotificationCenter.default.post(name: NSNotification.Name("ClosePopover"), object: nil)
    }
}
