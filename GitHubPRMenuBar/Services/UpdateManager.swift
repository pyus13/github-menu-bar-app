import Foundation
import CryptoKit
import AppKit
import Combine

// MARK: - Semantic Version

struct AppSemVer: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    var description: String {
        "\(major).\(minor).\(patch)"
    }

    init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init?(string: String) {
        var cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("v") {
            cleaned.removeFirst()
        }
        // Strip pre-release or build metadata suffix (e.g. "2.1.0-beta.1")
        if let dashIndex = cleaned.firstIndex(of: "-") {
            cleaned = String(cleaned[..<dashIndex])
        }
        if let plusIndex = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIndex])
        }

        let parts = cleaned.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        self.major = parts[0]
        self.minor = parts.count > 1 ? parts[1] : 0
        self.patch = parts.count > 2 ? parts[2] : 0
    }

    static func < (lhs: AppSemVer, rhs: AppSemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

// MARK: - Release Metadata & State

struct AppReleaseInfo: Equatable {
    let version: AppSemVer
    let tagName: String
    let title: String
    let releaseNotes: String
    let htmlURL: URL
    let zipDownloadURL: URL?
    let zipAssetName: String?
    let checksumsDownloadURL: URL?
    let publishedAt: Date?
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case updateAvailable(AppReleaseInfo)
    case downloading(AppReleaseInfo)
    case verifying(AppReleaseInfo)
    case installing(AppReleaseInfo)
    case error(String)

    var availableRelease: AppReleaseInfo? {
        switch self {
        case .updateAvailable(let info),
             .downloading(let info),
             .verifying(let info),
             .installing(let info):
            return info
        default:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }
}

// MARK: - Update Manager

@MainActor
final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()

    static let repoOwner = "pyus13"
    static let repoName = "github-menu-bar-app"
    private static let checkIntervalSeconds: TimeInterval = 6 * 3600 // 6 hours

    @Published var state: UpdateState = .idle
    @Published var lastCheckedAt: Date?

    /// Provided by AppDelegate so silent auto-updates never interrupt an active popover session.
    var isPopoverOpenProvider: () -> Bool = { false }

    private var timer: Timer?
    private var initialCheckTask: Task<Void, Never>?
    private let session: URLSession

    var currentVersionString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "2.0.0"
    }

    var currentBuildString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }

    var currentVersion: AppSemVer {
        AppSemVer(string: currentVersionString) ?? AppSemVer(2, 0, 0)
    }

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        self.session = URLSession(configuration: config)
    }

    // MARK: - Scheduling

    func startScheduledChecks() {
        stopScheduledChecks()

        // Notify once if we just relaunched from an automatic update
        let updatedVersion = AppSettings.shared.justUpdatedToVersion
        if !updatedVersion.isEmpty {
            AppSettings.shared.justUpdatedToVersion = ""
            if updatedVersion == currentVersionString {
                NotificationManager.shared.notifyAppUpdate(
                    title: "Updated to GitHub PR Menu Bar v\(currentVersionString)",
                    body: "You're now running the latest version.",
                    urlString: "https://github.com/\(Self.repoOwner)/\(Self.repoName)/releases/latest"
                )
            }
        }

        guard AppSettings.shared.autoCheckForUpdates else { return }

        initialCheckTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.checkForUpdates(manual: false)
        }

        timer = Timer.scheduledTimer(withTimeInterval: Self.checkIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkForUpdates(manual: false)
            }
        }
    }

    func stopScheduledChecks() {
        initialCheckTask?.cancel()
        initialCheckTask = nil
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Check for Updates

    func checkForUpdates(manual: Bool) async {
        guard !state.isBusy else { return }

        if manual {
            state = .checking
        }

        let endpoint = "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/releases/latest"
        guard let url = URL(string: endpoint) else { return }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("GitHubPRMenuBar/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                if manual { state = .error("Invalid response from GitHub.") }
                return
            }

            let now = Date()
            lastCheckedAt = now

            // 404 means no release has been published yet
            if httpResponse.statusCode == 404 {
                state = manual ? .upToDate(checkedAt: now) : .idle
                return
            }

            guard httpResponse.statusCode == 200 else {
                if manual {
                    state = .error("Could not check for updates (HTTP \(httpResponse.statusCode)).")
                }
                return
            }

            let dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
            guard !dto.draft, !dto.prerelease,
                  let releaseVersion = AppSemVer(string: dto.tag_name),
                  let htmlURL = URL(string: dto.html_url) else {
                state = manual ? .upToDate(checkedAt: now) : .idle
                return
            }

            guard releaseVersion > currentVersion else {
                state = manual ? .upToDate(checkedAt: now) : .idle
                return
            }

            // Respect skipped version on background checks (manual check always surfaces it)
            if !manual && AppSettings.shared.skippedUpdateVersion == releaseVersion.description {
                state = .idle
                return
            }

            let zipAsset = dto.assets.first { $0.name.lowercased().hasSuffix(".zip") }
            let checksumsAsset = dto.assets.first { $0.name.lowercased() == "checksums.txt" }
            let publishedDate = dto.published_at.flatMap { ISO8601DateFormatter().date(from: $0) }

            let release = AppReleaseInfo(
                version: releaseVersion,
                tagName: dto.tag_name,
                title: dto.name?.isEmpty == false ? dto.name! : dto.tag_name,
                releaseNotes: dto.body ?? "",
                htmlURL: htmlURL,
                zipDownloadURL: zipAsset.flatMap { URL(string: $0.browser_download_url) },
                zipAssetName: zipAsset?.name,
                checksumsDownloadURL: checksumsAsset.flatMap { URL(string: $0.browser_download_url) },
                publishedAt: publishedDate
            )

            // Silent background auto-install if opted in and user isn't interacting with the popover
            if !manual && AppSettings.shared.autoInstallUpdates && release.zipDownloadURL != nil && !isPopoverOpenProvider() {
                AppLogger.log("Silent auto-update triggered for v\(release.version)", category: "Updates")
                await installUpdate(release, silent: true)
                return
            }

            state = .updateAvailable(release)

            // Fire a native notification once per newly discovered version
            if !manual && AppSettings.shared.lastNotifiedUpdateVersion != release.version.description {
                AppSettings.shared.lastNotifiedUpdateVersion = release.version.description
                NotificationManager.shared.notifyAppUpdate(
                    title: "GitHub PR Menu Bar v\(release.version) is available",
                    body: "Open the menu bar popover to install and relaunch.",
                    urlString: release.htmlURL.absoluteString
                )
            }
        } catch {
            AppLogger.log("Update check failed: \(error.localizedDescription)", category: "Updates")
            if manual {
                state = .error("Update check failed: \(error.localizedDescription)")
            }
        }
    }

    func dismissUpdate(_ release: AppReleaseInfo) {
        AppSettings.shared.skippedUpdateVersion = release.version.description
        state = .idle
    }

    // MARK: - Download, Verify SHA-256, Swap & Relaunch

    func installUpdate(_ release: AppReleaseInfo, silent: Bool = false) async {
        guard let zipURL = release.zipDownloadURL else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        // Only perform in-place bundle swap when running from a real .app bundle
        let currentAppURL = Bundle.main.bundleURL
        guard currentAppURL.pathExtension == "app" else {
            NSWorkspace.shared.open(release.htmlURL)
            state = .error("Open GitHub Releases to download v\(release.version).")
            return
        }

        // Verify the parent directory is writable before downloading
        let parentDir = currentAppURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            if !silent {
                NSWorkspace.shared.open(release.htmlURL)
                state = .error("Cannot write to \(parentDir.path). Opened GitHub Releases instead.")
            }
            return
        }

        state = .downloading(release)

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GitHubPRMenuBar-Update-\(UUID().uuidString)", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            // 1. Download release .zip
            let zipLocalURL = stagingDir.appendingPathComponent(release.zipAssetName ?? "update.zip")
            let (tempFileURL, downloadResponse) = try await session.download(from: zipURL)
            guard let httpResp = downloadResponse as? HTTPURLResponse, httpResp.statusCode == 200 else {
                throw UpdateError.downloadFailed("Server returned an unexpected status.")
            }
            try FileManager.default.moveItem(at: tempFileURL, to: zipLocalURL)

            // 2. Verify SHA-256 against release checksums.txt
            state = .verifying(release)
            if let checksumsURL = release.checksumsDownloadURL, let assetName = release.zipAssetName {
                try await verifySHA256(fileURL: zipLocalURL, assetName: assetName, checksumsURL: checksumsURL)
            }

            // 3. Extract with ditto and validate bundle identifier
            let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try runCommand("/usr/bin/ditto", arguments: ["-xk", zipLocalURL.path, extractDir.path])

            guard let stagedAppURL = findAppBundle(in: extractDir) else {
                throw UpdateError.invalidArchive("No .app bundle found in release archive.")
            }

            let stagedBundle = Bundle(url: stagedAppURL)
            let expectedBundleId = Bundle.main.bundleIdentifier ?? "com.githubprmenubar"
            guard stagedBundle?.bundleIdentifier == expectedBundleId else {
                throw UpdateError.invalidArchive("Bundle identifier mismatch in downloaded update.")
            }

            // Clear quarantine on the verified update bundle so macOS doesn't block relaunch
            _ = try? runCommand("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedAppURL.path])

            // 4. Atomically swap & relaunch via detached helper script
            state = .installing(release)
            AppSettings.shared.justUpdatedToVersion = release.version.description
            AppSettings.shared.skippedUpdateVersion = ""

            try launchSwapHelperAndQuit(
                currentAppPath: currentAppURL.path,
                stagedAppPath: stagedAppURL.path,
                stagingDirPath: stagingDir.path
            )
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            AppLogger.log("Update install failed: \(error.localizedDescription)", category: "Updates")
            if silent {
                // Fall back to showing the update banner so user can install manually
                state = .updateAvailable(release)
            } else {
                state = .error(error.localizedDescription)
            }
        }
    }

    private func verifySHA256(fileURL: URL, assetName: String, checksumsURL: URL) async throws {
        let (checksumsData, response) = try await session.data(from: checksumsURL)
        guard let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 200,
              let checksumsText = String(data: checksumsData, encoding: .utf8) else {
            throw UpdateError.checksumVerificationFailed("Could not download checksums.txt.")
        }

        var expectedHash: String?
        for line in checksumsText.components(separatedBy: .newlines) {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            if parts.count >= 2 && String(parts[1]).hasSuffix(assetName) {
                expectedHash = String(parts[0]).lowercased()
                break
            }
        }

        guard let expectedHash else {
            throw UpdateError.checksumVerificationFailed("No SHA-256 entry found for \(assetName).")
        }

        let fileData = try Data(contentsOf: fileURL)
        let digest = SHA256.hash(data: fileData)
        let actualHash = digest.map { String(format: "%02x", $0) }.joined()

        guard actualHash == expectedHash else {
            throw UpdateError.checksumVerificationFailed("SHA-256 mismatch — update aborted for safety.")
        }
    }

    private func findAppBundle(in directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for case let itemURL as URL in enumerator {
            if itemURL.pathExtension == "app" {
                return itemURL
            }
        }
        return nil
    }

    private func launchSwapHelperAndQuit(
        currentAppPath: String,
        stagedAppPath: String,
        stagingDirPath: String
    ) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptURL = URL(fileURLWithPath: stagingDirPath).appendingPathComponent("apply-update.sh")

        let script = """
        #!/bin/sh
        set -e
        TARGET="$1"
        STAGED="$2"
        STAGING_DIR="$3"
        OLD_PID="$4"
        BACKUP="${TARGET}.previous"

        # Wait for the running app process to exit cleanly
        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ $i -lt 50 ]; do
          sleep 0.2
          i=$((i + 1))
        done

        rm -rf "$BACKUP"
        mv "$TARGET" "$BACKUP"
        if mv "$STAGED" "$TARGET"; then
          rm -rf "$BACKUP"
        else
          mv "$BACKUP" "$TARGET"
          rm -rf "$STAGING_DIR"
          exit 1
        fi

        touch "$TARGET"
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" 2>/dev/null || true

        rm -rf "$STAGING_DIR"
        open -n "$TARGET"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path, currentAppPath, stagedAppPath, stagingDirPath, "\(pid)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        NSApplication.shared.terminate(nil)
    }

    @discardableResult
    private func runCommand(_ executable: String, arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.commandFailed("\(executable) exited with status \(process.terminationStatus).")
        }
        return process.terminationStatus
    }
}

private enum UpdateError: LocalizedError {
    case downloadFailed(String)
    case checksumVerificationFailed(String)
    case invalidArchive(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .downloadFailed(let msg): return msg
        case .checksumVerificationFailed(let msg): return msg
        case .invalidArchive(let msg): return msg
        case .commandFailed(let msg): return msg
        }
    }
}

private struct GitHubReleaseDTO: Codable {
    struct Asset: Codable {
        let name: String
        let browser_download_url: String
    }
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let draft: Bool
    let prerelease: Bool
    let published_at: String?
    let assets: [Asset]
}
