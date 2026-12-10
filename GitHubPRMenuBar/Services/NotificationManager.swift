import Foundation
import UserNotifications
import AppKit

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private let categoryIdentifier = "PR_ACTIVITY"
    private let openActionIdentifier = "OPEN_PR"
    private let markReadActionIdentifier = "MARK_READ"
    private let muteActionIdentifier = "MUTE_PR"

    private let coalescingWindowSeconds: TimeInterval = 120 // 2 minutes per design spec §7

    struct PendingEvent {
        let prId: Int
        let prNumber: Int
        let prTitle: String
        let repositoryName: String
        let prUrl: String
        let targetUrl: String
        let activityId: String
        let actorLogin: String
        let kind: InboxItemKind
        let excerpt: String
    }

    private var pendingByPR: [Int: [PendingEvent]] = [:]
    private var flushTasks: [Int: Task<Void, Never>] = [:]
    private let queue = DispatchQueue(label: "com.githubprmenubar.notifications")

    private override init() {
        super.init()
    }

    func configure() {
        guard isBundleAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let openAction = UNNotificationAction(
            identifier: openActionIdentifier,
            title: "Open",
            options: [.foreground]
        )
        let markReadAction = UNNotificationAction(
            identifier: markReadActionIdentifier,
            title: "Mark read",
            options: []
        )
        let muteAction = UNNotificationAction(
            identifier: muteActionIdentifier,
            title: "Mute PR",
            options: [.destructive]
        )

        let category = UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [openAction, markReadAction, muteAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    func requestAuthorization() async -> Bool {
        guard isBundleAvailable else { return false }
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            AppLogger.log("Notification authorization failed: \(error.localizedDescription)", category: "Notifications")
            return false
        }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        guard isBundleAvailable else { return .notDetermined }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    /// Enqueues a human activity event with 2-minute per-PR coalescing.
    func enqueue(item: InboxItem) {
        let settings = AppSettings.shared
        guard settings.notificationsEnabled else { return }
        guard !settings.isInQuietHours else { return }
        guard !settings.mutedPRIds.contains(item.prId) else { return }
        guard shouldNotify(kind: item.kind, settings: settings) else { return }

        let event = PendingEvent(
            prId: item.prId,
            prNumber: item.prNumber,
            prTitle: item.prTitle,
            repositoryName: item.repositoryName,
            prUrl: item.prUrl,
            targetUrl: item.targetUrl,
            activityId: item.id,
            actorLogin: item.actor.login,
            kind: item.kind,
            excerpt: item.excerpt
        )

        queue.async { [weak self] in
            guard let self else { return }
            let isFirstForPR = (self.pendingByPR[event.prId] == nil)
            self.pendingByPR[event.prId, default: []].append(event)

            if isFirstForPR {
                // Deliver immediately for the first event, then coalesce follow-ups within 2 minutes.
                self.deliverBatch([event])
                self.pendingByPR[event.prId] = []

                self.flushTasks[event.prId]?.cancel()
                self.flushTasks[event.prId] = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(self?.coalescingWindowSeconds ?? 120) * 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.flushPending(for: event.prId)
                }
            }
        }
    }

    func notifyOptionalEvent(
        title: String,
        subtitle: String,
        body: String,
        prId: Int,
        prUrl: String,
        identifier: String
    ) {
        let settings = AppSettings.shared
        guard settings.notificationsEnabled, !settings.isInQuietHours, !settings.mutedPRIds.contains(prId) else {
            return
        }
        postNotification(
            identifier: identifier,
            title: title,
            subtitle: subtitle,
            body: body,
            threadIdentifier: prUrl,
            userInfo: [
                "prId": prId,
                "prUrl": prUrl,
                "targetUrl": prUrl
            ]
        )
    }

    func notifyAppUpdate(title: String, body: String, urlString: String) {
        guard AppSettings.shared.notificationsEnabled else { return }
        postNotification(
            identifier: "app-update-\(UUID().uuidString)",
            title: title,
            subtitle: "Software Update",
            body: body,
            threadIdentifier: "app-update",
            userInfo: ["targetUrl": urlString]
        )
    }

    func sendTestNotification() async -> Bool {
        let granted = await requestAuthorization()
        guard granted else { return false }

        postNotification(
            identifier: "test-\(UUID().uuidString)",
            title: "alice requested changes on #3021",
            subtitle: "owner/repo",
            body: "Can we add backoff to this retry loop so it doesn't spin when offline?",
            threadIdentifier: "test-pr",
            userInfo: ["targetUrl": "https://github.com"]
        )
        return true
    }

    // MARK: - Private Delivery

    private func flushPending(for prId: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            let events = self.pendingByPR.removeValue(forKey: prId) ?? []
            self.flushTasks.removeValue(forKey: prId)
            guard !events.isEmpty else { return }
            self.deliverBatch(events)
        }
    }

    private func deliverBatch(_ events: [PendingEvent]) {
        guard let latest = events.last else { return }

        let title: String
        let body: String

        if events.count == 1 {
            title = "\(latest.actorLogin) \(latest.kind.actionVerb) #\(latest.prNumber)"
            body = latest.excerpt.isEmpty ? latest.prTitle : latest.excerpt
        } else {
            let uniqueActors = Array(NSOrderedSet(array: events.map(\.actorLogin))) as? [String] ?? [latest.actorLogin]
            let actorSummary: String
            if uniqueActors.count == 1 {
                actorSummary = uniqueActors[0]
            } else if uniqueActors.count == 2 {
                actorSummary = "\(uniqueActors[0]) and \(uniqueActors[1])"
            } else {
                actorSummary = "\(uniqueActors[0]), \(uniqueActors[1]) and \(uniqueActors.count - 2) others"
            }
            title = "\(actorSummary) left \(events.count) updates on #\(latest.prNumber)"
            body = latest.excerpt.isEmpty ? latest.prTitle : "\(latest.actorLogin): \(latest.excerpt)"
        }

        postNotification(
            identifier: "pr-\(latest.prId)-\(UUID().uuidString)",
            title: title,
            subtitle: latest.repositoryName,
            body: body,
            threadIdentifier: latest.prUrl,
            userInfo: [
                "prId": latest.prId,
                "prUrl": latest.prUrl,
                "targetUrl": latest.targetUrl,
                "activityIds": events.map(\.activityId)
            ]
        )
    }

    private func postNotification(
        identifier: String,
        title: String,
        subtitle: String,
        body: String,
        threadIdentifier: String,
        userInfo: [String: Any]
    ) {
        guard isBundleAvailable else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        content.threadIdentifier = threadIdentifier
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = userInfo

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                AppLogger.log("Failed to post notification: \(error.localizedDescription)", category: "Notifications")
            }
        }
    }

    private func shouldNotify(kind: InboxItemKind, settings: AppSettings) -> Bool {
        switch kind {
        case .comment:
            return settings.notifyHumanComment
        case .threadReply:
            return settings.notifyThreadReply
        case .reviewRequested:
            return settings.notifyReviewRequested
        case .approved:
            return settings.notifyApproved
        case .changesRequested:
            return settings.notifyChangesRequested
        case .reviewCommented:
            return settings.notifyHumanComment
        }
    }

    private var isBundleAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let targetUrl = (userInfo["targetUrl"] as? String) ?? (userInfo["prUrl"] as? String)
        let prId = userInfo["prId"] as? Int
        let activityIds = userInfo["activityIds"] as? [String] ?? []

        Task { @MainActor in
            switch response.actionIdentifier {
            case markReadActionIdentifier:
                if !activityIds.isEmpty {
                    AppSettings.shared.markRead(activityIds)
                    PRDataStore.shared.recomputeDerivedState()
                }
            case muteActionIdentifier:
                if let prId {
                    if !AppSettings.shared.mutedPRIds.contains(prId) {
                        AppSettings.shared.toggleMute(prId: prId)
                        PRDataStore.shared.recomputeDerivedState()
                    }
                }
            default:
                // Default tap or "Open" action
                if !activityIds.isEmpty {
                    AppSettings.shared.markRead(activityIds)
                    PRDataStore.shared.recomputeDerivedState()
                }
                if let targetUrl, let url = URL(string: targetUrl) {
                    NSWorkspace.shared.open(url)
                }
            }
            completionHandler()
        }
    }
}
