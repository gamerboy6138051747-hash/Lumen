import Foundation
import UIKit
import WebKit
import UserNotifications
import BackgroundTasks

/// DM alerts without Meta's push service.
///
/// A wrapper app can't receive Instagram's real pushes (those go only to the
/// official app), so Lumen asks Instagram's inbox endpoint with your own
/// session cookies and posts a local notification for each new message.
/// It runs when you open the app and whenever iOS grants background refresh
/// (iOS decides how often, usually every 15 minutes to a few hours).
final class NotificationPoller: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPoller()

    /// Opens a path in the web view when a notification is tapped.
    var onOpenPath: ((String) -> Void)? {
        didSet {
            if let path = pendingPath, let open = onOpenPath {
                pendingPath = nil
                open(path)
            }
        }
    }
    private var pendingPath: String?

    private let taskID = "com.lumenapp.igrefresh"
    private let inboxURL = URL(string: "https://www.instagram.com/api/v1/direct_v2/inbox/?persistentBadging=true&limit=10")!
    // Instagram's own public web client id; the API expects it.
    private let appID = "936619743392459"
    private let defaults = UserDefaults.standard

    private var userAgent: String {
        // Saved by the web view after each page load, so it always matches Safari on this iPhone.
        defaults.string(forKey: "lumenUserAgent")
            ?? "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    }

    private var enabled: Bool {
        defaults.object(forKey: "lumen.dmAlerts") as? Bool ?? true
    }

    private struct Session {
        let cookie: String
        let csrf: String?
    }

    private struct Fresh {
        let thread: String
        let title: String
        let body: String
    }

    func bootstrap() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { [weak self] task in
            self?.handleRefresh(task: task)
        }
        scheduleNextRefresh()
    }

    func pollNow() {
        Task { _ = await self.poll() }
    }

    func scheduleNextRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handleRefresh(task: BGTask) {
        scheduleNextRefresh()
        let work = Task { [weak self] in
            _ = await self?.poll()
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    // MARK: Polling

    @discardableResult
    func poll(manual: Bool = false) async -> String {
        guard enabled || manual else { return record("DM alerts are off") }
        guard let session = await instagramSession() else {
            return record("Not logged in to Instagram in Lumen")
        }

        var request = URLRequest(url: inboxURL)
        request.httpShouldHandleCookies = false
        request.setValue(session.cookie, forHTTPHeaderField: "Cookie")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(appID, forHTTPHeaderField: "X-IG-App-ID")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("https://www.instagram.com/direct/inbox/", forHTTPHeaderField: "Referer")
        if let csrf = session.csrf {
            request.setValue(csrf, forHTTPHeaderField: "X-CSRFToken")
        }

        guard let result = try? await URLSession.shared.data(for: request) else {
            return record("Couldn't reach Instagram")
        }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200,
              let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any] else {
            return record("Instagram answered \(status)")
        }

        let inbox = json["inbox"] as? [String: Any] ?? [:]
        let unseen = Self.int(inbox["unseen_count"]) ?? Self.int(json["unseen_count"]) ?? 0
        let threads = inbox["threads"] as? [[String: Any]] ?? []
        let viewer = json["viewer"] as? [String: Any]
        let me = Self.string(viewer?["pk"]) ?? Self.string(viewer?["pk_id"])

        var lastSeen = defaults.dictionary(forKey: "lumen.lastItems") as? [String: String] ?? [:]
        let firstRun = lastSeen.isEmpty
        var fresh: [Fresh] = []

        for thread in threads {
            guard let threadID = Self.string(thread["thread_id"]) else { continue }
            let item = (thread["last_permanent_item"] as? [String: Any])
                ?? (thread["items"] as? [[String: Any]])?.first
                ?? [:]
            guard let itemID = Self.string(item["item_id"]) else { continue }
            if lastSeen[threadID] == itemID { continue }
            lastSeen[threadID] = itemID
            let sender = Self.string(item["user_id"])
            if firstRun || (me != nil && sender == me) { continue }
            fresh.append(Fresh(thread: threadID, title: Self.title(of: thread), body: Self.preview(of: item)))
        }
        defaults.set(lastSeen, forKey: "lumen.lastItems")

        let center = UNUserNotificationCenter.current()
        for message in fresh.prefix(5) {
            let content = UNMutableNotificationContent()
            content.title = message.title
            content.body = message.body
            content.sound = .default
            content.threadIdentifier = message.thread
            content.userInfo = ["path": "/direct/t/\(message.thread)/"]
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }

        // Fallback if Instagram changes the thread format: alert on the unread count.
        let lastUnseen = defaults.integer(forKey: "lumen.lastUnseen")
        defaults.set(unseen, forKey: "lumen.lastUnseen")
        if threads.isEmpty, unseen > lastUnseen {
            let content = UNMutableNotificationContent()
            content.title = "Instagram"
            content.body = unseen == 1 ? "1 unread chat" : "\(unseen) unread chats"
            content.sound = .default
            content.userInfo = ["path": "/direct/inbox/"]
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        try? await center.setBadgeCount(unseen)

        if fresh.isEmpty {
            return record("No new messages, \(unseen) unread")
        }
        return record(fresh.count == 1 ? "1 new message" : "\(fresh.count) new messages")
    }

    private func record(_ text: String) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let line = "\(text) (checked \(formatter.string(from: Date())))"
        defaults.set(line, forKey: "lumen.lastPoll")
        return line
    }

    @MainActor
    private func instagramSession() async -> Session? {
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                let ig = cookies.filter { $0.domain.contains("instagram.com") }
                guard ig.contains(where: { $0.name == "sessionid" }) else {
                    continuation.resume(returning: nil)
                    return
                }
                let header = ig.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                let csrf = ig.first(where: { $0.name == "csrftoken" })?.value
                continuation.resume(returning: Session(cookie: header, csrf: csrf))
            }
        }
    }

    // MARK: Parsing helpers

    private static func string(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private static func int(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }

    private static func title(of thread: [String: Any]) -> String {
        if let title = thread["thread_title"] as? String, !title.isEmpty { return title }
        if let users = thread["users"] as? [[String: Any]],
           let name = users.first?["username"] as? String { return name }
        return "Instagram"
    }

    private static func preview(of item: [String: Any]) -> String {
        switch item["item_type"] as? String ?? "" {
        case "text": return (item["text"] as? String) ?? "New message"
        case "media": return "Sent a photo"
        case "voice_media": return "Sent a voice message"
        case "clip", "xma_clip": return "Sent a reel"
        case "media_share", "xma_media_share": return "Sent a post"
        case "reel_share", "story_share", "xma_story_share": return "Replied to your story"
        case "like": return "\u{2764}\u{FE0F}"
        case "animated_media": return "Sent a GIF"
        case "link": return "Sent a link"
        default: return "New message"
        }
    }

    // MARK: Notification delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Lumen is open, so Instagram is already on screen.
        completionHandler([])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let path = response.notification.request.content.userInfo["path"] as? String ?? "/direct/inbox/"
        DispatchQueue.main.async {
            if let open = self.onOpenPath { open(path) } else { self.pendingPath = path }
        }
        completionHandler()
    }
}
