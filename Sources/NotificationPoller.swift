import Foundation
import UIKit
import WebKit
import UserNotifications
import BackgroundTasks

/// DM alerts without Meta's push service.
///
/// Instagram's website no longer has an inbox address to ask: it learns about
/// new messages over a live connection while its messages page is open. So
/// Lumen opens that page invisibly (with your existing login, on this phone)
/// and reads the unread count the page itself shows. This runs when you open
/// Lumen and whenever iOS grants background refresh (iOS decides how often).
final class NotificationPoller: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPoller()

    /// Opens a path in Lumen when a notification is tapped.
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
    private let defaults = UserDefaults.standard

    private var enabled: Bool {
        defaults.object(forKey: "lumen.dmAlerts") as? Bool ?? true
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
            _ = await self?.poll(background: true)
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    /// Unread count reported by the open app (the native tab bar badge).
    /// A new message while you're elsewhere in Lumen still shows a banner.
    func noteUnread(_ count: Int, viewingMessages: Bool = false) {
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
        let notified = defaults.integer(forKey: "lumen.lastNotified")
        if count > notified && !viewingMessages && enabled {
            Task { await self.alert(count) }
        }
        defaults.set(count, forKey: "lumen.lastNotified")
    }

    /// The banner in Notification Center.
    private func alert(_ count: Int) async {
        let content = UNMutableNotificationContent()
        content.title = "Instagram"
        content.body = count == 1 ? "You have 1 unread chat" : "You have \(count) unread chats"
        content.sound = .default
        content.threadIdentifier = "lumen.dms"
        content.userInfo = ["path": "/direct/inbox/"]
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: "lumen.dms", content: content, trigger: nil))
    }

    /// Background checks are also logged on their own line in Settings, so
    /// you can see whether iOS is actually running them.
    @discardableResult
    func poll(manual: Bool = false, background: Bool = false) async -> String {
        let result = await check(manual: manual)
        if background {
            defaults.set("Background: " + result, forKey: "lumen.lastBackgroundPoll")
        }
        return result
    }

    private func check(manual: Bool) async -> String {
        guard enabled || manual else { return record("DM alerts are off") }
        guard let count = await Self.probeUnread() else {
            return record("Couldn't read your inbox. Are you logged in?")
        }
        // Compare with the last count a banner was shown for (the open app no
        // longer overwrites this, which used to swallow every banner).
        let notified = defaults.integer(forKey: "lumen.lastNotified")
        defaults.set(count, forKey: "lumen.lastNotified")
        if count > notified { await alert(count) }
        try? await UNUserNotificationCenter.current().setBadgeCount(count)
        return record(count == 0 ? "No unread messages" : (count == 1 ? "1 unread chat" : "\(count) unread chats"))
    }

    private func record(_ text: String) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let line = "\(text) (checked \(formatter.string(from: Date())))"
        defaults.set(line, forKey: "lumen.lastPoll")
        return line
    }

    /// Opens Instagram's messages page invisibly and reads its unread count.
    @MainActor
    private static func probeUnread() async -> Int? {
        let config = WKWebViewConfiguration()
        let safariVersion = UIDevice.current.systemVersion
            .split(separator: ".").prefix(2).joined(separator: ".")
        config.applicationNameForUserAgent = "Version/\(safariVersion) Mobile/15E148 Safari/604.1"
        // The same protection as Lumen's tabs: the fingerprint shield and,
        // when it's on, the tracking blocker.
        if let url = Bundle.main.url(forResource: "shield", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if UserDefaults.standard.object(forKey: "lumen.block") as? Bool ?? true {
            let list: WKContentRuleList? = await withCheckedContinuation { continuation in
                WKContentRuleListStore.default().lookUpContentRuleList(forIdentifier: "lumen-tracking") { list, _ in
                    continuation.resume(returning: list)
                }
            }
            if let list = list { config.userContentController.add(list) }
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        webView.load(URLRequest(url: URL(string: "https://www.instagram.com/direct/inbox/")!))

        // -2: still loading, -1: loaded with no unread marker yet, n: unread count.
        let script = """
        (function () {
          var m = document.title.match(/^\\((\\d+)\\)/);
          if (m) return parseInt(m[1], 10);
          var a = document.querySelector('a[href="/direct/inbox/"]');
          if (a) {
            var t = (a.textContent || '').match(/\\d+/) || (a.getAttribute('aria-label') || '').match(/\\d+/);
            if (t) return parseInt(t[0], 10);
          }
          // No count in the title or badge: count chats shown in bold (unread).
          var rows = document.querySelectorAll('[role="button"]'), unread = 0, seen = 0;
          for (var i = 0; i < rows.length; i++) {
            var img = rows[i].querySelector('img');
            if (!img || img.getBoundingClientRect().width < 36) continue;
            var lines = (rows[i].innerText || '').split('\\n').filter(function (x) { return x.trim(); });
            if (lines.length < 2) continue;
            seen++;
            var spans = rows[i].querySelectorAll('span');
            for (var s = 0; s < spans.length; s++) {
              if ((spans[s].textContent || '').trim() === lines[0].trim()) {
                if (parseInt(getComputedStyle(spans[s]).fontWeight, 10) >= 600) unread++;
                break;
              }
            }
          }
          if (seen > 0) return unread;
          return document.readyState === 'complete' ? -1 : -2;
        })()
        """
        defer { webView.stopLoading() }
        for attempt in 0..<24 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return nil }
            if let path = webView.url?.path, path.hasPrefix("/accounts/login") { return nil }
            let value = (try? await webView.evaluateJavaScript(script)) as? Int ?? -2
            if value >= 0 { return value }
            if value == -1 && attempt >= 16 { return 0 }
        }
        return nil
    }

    // MARK: Notification delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show the banner even while Lumen is open (it's only sent when you're
        // not already looking at your messages).
        completionHandler([.banner, .list, .sound])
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
