import Foundation
import WebKit
import UserNotifications
import BackgroundTasks

/// Best-effort background DM alerts.
///
/// A wrapper app can't get real APNs push from Instagram (that's reserved for
/// the native app), so this polls Instagram's private inbox endpoint using the
/// session cookies already stored in the web view, and fires a local
/// notification when the unread count goes up. iOS decides when background
/// refresh actually runs (~15 min to a few hours), so treat it as best effort —
/// alerts are guaranteed whenever the app is opened or foregrounded.
final class NotificationPoller {
    static let shared = NotificationPoller()

    private let taskID = "com.lumenapp.igrefresh"
    private let inboxURL = "https://i.instagram.com/api/v1/direct_v2/inbox/?limit=5"
    private var userAgent: String {
        // Saved by the web view after each page load, so it always matches Safari on this iPhone.
        UserDefaults.standard.string(forKey: "lumenUserAgent")
            ?? "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    }
    // Instagram's own public web client id — required for the private API to answer.
    private let appID = "936619743392459"

    func bootstrap() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }

        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { [weak self] task in
            self?.handleRefresh(task: task)
        }
        scheduleNextRefresh()
    }

    func pollNow() {
        Task { await pollInbox() }
    }

    private func handleRefresh(task: BGTask) {
        let work = Task { [weak self] in
            await self?.pollInbox()
            task.setTaskCompleted(success: true)
            self?.scheduleNextRefresh()
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    private func scheduleNextRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func pollInbox() async {
        guard let cookieHeader = await fetchInstagramCookies() else { return }

        var request = URLRequest(url: URL(string: inboxURL)!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(appID, forHTTPHeaderField: "x-ig-app-id")
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let unread = json["unread_count"] as? Int else { return }

        let last = UserDefaults.standard.integer(forKey: "lastUnreadCount")
        UserDefaults.standard.set(unread, forKey: "lastUnreadCount")

        guard unread > 0, unread > last else { return }

        let content = UNMutableNotificationContent()
        content.title = "Instagram"
        content.body = unread == 1 ? "1 new message" : "\(unread) new messages"
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let req = UNNotificationRequest(identifier: UUID().uuidString,
                                        content: content,
                                        trigger: trigger)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    @MainActor
    private func fetchInstagramCookies() async -> String? {
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                let ig = cookies.filter { $0.domain.contains("instagram.com") }
                let header = ig.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                continuation.resume(returning: header.isEmpty ? nil : header)
            }
        }
    }
}
