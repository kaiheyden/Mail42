import BackgroundTasks
import UIKit
import UserNotifications

/// Neue Mails, wenn Mail42 nicht vorn ist. iOS erlaubt im Hintergrund keine dauerhafte Verbindung;
/// so oft das System es zulässt, holt Mail42 kurz den Posteingang und meldet wichtige neue Mails.
/// Echtes Sofort bei geschlossener App ginge nur über Push von einem eigenen Server (später).
enum BackgroundMail {
    static let taskId = "de.klug.mail42.refresh"

    /// Muss beim Start der App passieren, bevor sie fertig geladen ist.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            handle(task)
        }
    }

    /// Nächsten Abruf vormerken; iOS entscheidet selbst, wann genau.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 10 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func askPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private final class Once {
        private let lock = NSLock()
        private var done = false
        func run(_ body: () -> Void) {
            lock.lock(); defer { lock.unlock() }
            if done { return }
            done = true
            body()
        }
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()
        if AppCore.engine == nil { try? AppCore.initialize() }
        guard let engine = AppCore.engine else { task.setTaskCompleted(success: false); return }
        let once = Once()
        task.expirationHandler = {
            engine.stopWaiting()
            once.run { task.setTaskCompleted(success: false) }
        }
        DispatchQueue.global(qos: .utility).async {
            _ = engine.syncInbox()
            notify(engine.mailsToNotify())
            once.run { task.setTaskCompleted(success: true) }
        }
    }

    /// Mitteilungen für neue wichtige Mails (höchstens fünf auf einmal).
    static func notify(_ rows: [MessageRow]) {
        guard !rows.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for row in rows.prefix(5) {
            let content = UNMutableNotificationContent()
            content.title = row.sender
            content.body = row.subject
            content.sound = .default
            content.threadIdentifier = "mail42-\(row.accountId)"
            content.userInfo = ["messageId": NSNumber(value: row.id)]
            center.add(UNNotificationRequest(identifier: "mail-\(row.id)", content: content, trigger: nil))
        }
    }
}

/// Tippen auf eine Mitteilung öffnet die Mail.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let id = (response.notification.request.content.userInfo["messageId"] as? NSNumber)?.int64Value {
            Task { @MainActor in AppModel.shared.openFromNotification(id) }
        }
        completionHandler()
    }

    /// Ist Mail42 vorn, zeigt die App selbst „1 neue Mail“; das System soll nicht zusätzlich einblenden.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }
}
