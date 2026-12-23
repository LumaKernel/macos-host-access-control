import Foundation
import HACCore
import UserNotifications

enum NotificationPrefs {
    static let stateChange = "notifyStateChange"
    static let exposedListener = "notifyExposedListener"
}

/// 状態の変化を見て通知を出す。遅延開放の通知には「キャンセル」ボタンを付ける。
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onCancelPending: (() -> Void)?

    private var lastPostureKey: String?
    private var notifiedPendingGeneration: Int?
    private var knownExposed: Set<String> = []
    /// 食い違いを通知したデーモンのバージョン。同じ食い違いで何度も通知しない。
    private var notifiedHelperVersion: String?
    private var primed = false

    nonisolated private static let pendingCategory = "PENDING_OPEN"
    nonisolated private static let cancelAction = "CANCEL_OPEN"

    /// .app バンドルとして起動していないと UNUserNotificationCenter はクラッシュする。
    private var available: Bool { Bundle.main.bundleIdentifier != nil }

    func requestAuthorization() {
        guard available else { return }
        UserDefaults.standard.register(defaults: [NotificationPrefs.stateChange: true, NotificationPrefs.exposedListener: true])
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let cancel = UNNotificationAction(identifier: Self.cancelAction, title: "開放をキャンセル", options: [.destructive])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.pendingCategory, actions: [cancel], intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func observe(_ s: Status) {
        defer { primed = true }
        if let message = HelperVersionCheck.compare(helperVersion: s.version).message(), notifiedHelperVersion != s.version {
            notifiedHelperVersion = s.version
            post(title: "ヘルパーのバージョンが違います", body: message, category: nil)
        }
        let key = postureKey(s.posture)
        let changed = key != lastPostureKey
        lastPostureKey = key

        if case .pendingOpen(let name, let opensAt) = s.posture, notifiedPendingGeneration != s.generation {
            notifiedPendingGeneration = s.generation
            post(
                title: "\(name) を開放します",
                body: "\(Describe.remaining(opensAt, now: Date())) 後に着信を許可します。心当たりがなければキャンセルしてください。",
                category: Self.pendingCategory
            )
        } else if changed, primed, UserDefaults.standard.bool(forKey: NotificationPrefs.stateChange) {
            post(title: "ホストアクセス制御", body: Describe.posture(s.posture), category: nil)
        }

        let exposed = s.listeners.filter { $0.isExposed && $0.looksLikeDevServer }
        let keys = Set(exposed.map { "\($0.pid):\($0.port)" })
        let fresh = exposed.filter { !knownExposed.contains("\($0.pid):\($0.port)") }
        knownExposed = keys
        if primed, s.posture.isOpen, !fresh.isEmpty, UserDefaults.standard.bool(forKey: NotificationPrefs.exposedListener) {
            let list = fresh.map { "\($0.command) :\($0.port)" }.joined(separator: ", ")
            post(title: "開放中のネットワークに公開されています", body: "\(list) が外部から接続できる状態です。", category: nil)
        }
    }

    private func postureKey(_ p: Posture) -> String {
        switch p {
        case .disabled: return "disabled"
        case .open(.trusted(let name)): return "trusted:\(name)"
        case .open(.temporary): return "temporary"
        case .pendingOpen(let name, _): return "pending:\(name)"
        case .blocked(let reason): return "blocked:\(Describe.blockReason(reason))"
        }
    }

    private func post(title: String, body: String, category: String?) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let category { content.categoryIdentifier = category }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let isCancel = response.actionIdentifier == Self.cancelAction
        Task { @MainActor in
            if isCancel { self.onCancelPending?() }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
