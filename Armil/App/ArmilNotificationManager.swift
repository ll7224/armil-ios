#if canImport(UserNotifications) && canImport(SwiftUI)
import Foundation
import Observation
import UserNotifications

public enum NotificationAuthState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case provisional

    public var isAllowed: Bool {
        self == .authorized || self == .provisional
    }
}

/// Manages iOS local notifications, Home Screen badge count, and notification tap deep-link routing.
/// Honors redacted privacy mode (`PushRelaySettings.redacted`) by default so lock-screen banners
/// never leak prompts, shell commands, or source code unless explicitly opted in.
@Observable
@MainActor
public final class ArmilNotificationManager: NSObject, UNUserNotificationCenterDelegate {
    public var authorizationState: NotificationAuthState = .notDetermined
    public var localAlertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(localAlertsEnabled, forKey: Self.alertsEnabledKey)
            if !localAlertsEnabled {
                Task { await clearBadge() }
            }
        }
    }

    public var onOpenDeepLink: ((URL) -> Void)?

    private static let alertsEnabledKey = "armil.notifications.localAlertsEnabled"
    private var notifiedEventKeys: Set<String> = []
    private var hasSeededInitialSnapshot: Bool = false

    public override init() {
        self.localAlertsEnabled = UserDefaults.standard.object(forKey: Self.alertsEnabledKey) as? Bool ?? true
        super.init()
    }

    public func configureDelegate() {
        UNUserNotificationCenter.current().delegate = self
        Task { await refreshAuthorizationStatus() }
    }

    public func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .ephemeral:
            authorizationState = .authorized
        case .provisional:
            authorizationState = .provisional
        case .denied:
            authorizationState = .denied
        case .notDetermined:
            authorizationState = .notDetermined
        @unknown default:
            authorizationState = .notDetermined
        }
    }

    @discardableResult
    public func requestAuthorization() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .badge, .sound]
            )
            await refreshAuthorizationStatus()
            if granted {
                localAlertsEnabled = true
            }
            return granted
        } catch {
            await refreshAuthorizationStatus()
            return false
        }
    }

    public func updateBadge(count: Int) async {
        guard localAlertsEnabled, authorizationState.isAllowed else {
            return
        }
        try? await UNUserNotificationCenter.current().setBadgeCount(max(0, count))
    }

    public func clearBadge() async {
        try? await UNUserNotificationCenter.current().setBadgeCount(0)
    }

    /// Evaluates newly actionable items in the latest snapshot, updates the Home Screen badge,
    /// and posts redacted/full local alerts for newly arrived approvals, questions, or review completions.
    public func handleSnapshotUpdate(
        actionableQueue: [CockpitSession],
        activeChatWorkItemId: String?,
        redacted: Bool,
        language: ArmilLanguage,
        hostId: String? = nil,
        hostDisplayName: String? = nil,
        includeHostName: Bool = false
    ) {
        let currentKeys: [(key: String, session: CockpitSession, eventKind: String, subtitle: String?)] = actionableQueue.compactMap { session in
            guard let cardKind = SessionPolicy.focusCardKind(for: session) else { return nil }
            let eventKind: String
            let uniqueToken: String
            var subtitle: String? = nil
            switch cardKind {
            case .approval(let approval):
                eventKind = "approval"
                uniqueToken = "approval:\(session.workItemId):\(approval.requestId)"
            case .syncingApproval:
                // Wait until authoritative approval payload with a real requestId arrives.
                return nil
            case .delegationApproval(let child):
                eventKind = child.isStartApproval ? "delegation_start" : "delegation_approval"
                uniqueToken = "delegation:\(session.workItemId):\(child.id):\(child.kind ?? "approval")"
                subtitle = child.delegationTitle
            case .delegationAttention(let attention):
                eventKind = attention.deepLinkEvent.rawValue
                uniqueToken = "v3:\(session.workItemId):\(attention.id)"
                subtitle = attention.headline(language: language)
            case .question(let question):
                eventKind = "question"
                uniqueToken = "question:\(session.workItemId):\(question.requestId)"
            case .waitingReply:
                eventKind = "question"
                uniqueToken = "waiting:\(session.workItemId):\(session.attempts):\(session.turns.last?.round ?? 0)"
            case .review:
                eventKind = "review"
                uniqueToken = "review:\(session.workItemId):\(session.attempts):\(session.turns.last?.round ?? 0)"
            }
            return (uniqueToken, session, eventKind, subtitle)
        }

        let currentKeySet = Set(currentKeys.map(\.key))
        Task { await updateBadge(count: actionableQueue.count) }

        // First snapshot after launch only seeds seen keys so cold launch doesn't spam stale alerts.
        guard hasSeededInitialSnapshot else {
            hasSeededInitialSnapshot = true
            notifiedEventKeys = currentKeySet
            return
        }

        let newlyArrived = currentKeys.filter { !notifiedEventKeys.contains($0.key) }
        notifiedEventKeys = currentKeySet

        guard localAlertsEnabled, authorizationState.isAllowed else { return }

        for entry in newlyArrived {
            // Skip banner if user is already staring at this exact chat session
            if entry.session.workItemId == activeChatWorkItemId {
                continue
            }
            postLocalNotification(
                identifier: entry.key,
                session: entry.session,
                eventKind: entry.eventKind,
                customDetail: entry.subtitle,
                redacted: redacted,
                language: language,
                hostId: hostId,
                hostDisplayName: hostDisplayName,
                includeHostName: includeHostName
            )
        }
    }

    public func postLocalTestNotification(
        sampleWorkItemId: String?,
        redacted: Bool,
        language: ArmilLanguage,
        hostId: String? = nil,
        hostDisplayName: String? = nil,
        includeHostName: Bool = false
    ) async -> Bool {
        if !authorizationState.isAllowed {
            let granted = await requestAuthorization()
            guard granted else { return false }
        }
        let targetId = sampleWorkItemId ?? "test-session"
        let callsign = String(targetId.prefix(4)).uppercased()
        let hostPrefix: String = {
            guard includeHostName, let name = hostDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return ""
            }
            return "[\(name)] "
        }()
        let content = UNMutableNotificationContent()
        content.title = redacted
            ? "\(hostPrefix)Armil · \(callsign)"
            : "\(hostPrefix)\(language.t("Armil · 本地测试提醒", "Armil · Local Test Alert"))"
        content.body = redacted
            ? language.t("待审批 · 点击打开对应会话", "Approval needed · Tap to open session")
            : language.t("本地通知与深链跳转已就绪，点击返回驾驶舱。", "Local alerts & deep-link routing are active. Tap to jump back.")
        content.sound = .default
        let hostQuery = hostId.flatMap { id -> String? in
            let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }
            let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleaned
            return "&host=\(encoded)"
        } ?? ""
        content.userInfo = [
            "deepLink": "armil://session/\(targetId)?event=approval\(hostQuery)"
        ]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.0, repeats: false)
        let request = UNNotificationRequest(
            identifier: "armil-local-test-\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    public func resetTracking() {
        hasSeededInitialSnapshot = false
        notifiedEventKeys.removeAll()
        Task { await clearBadge() }
    }

    private func postLocalNotification(
        identifier: String,
        session: CockpitSession,
        eventKind: String,
        customDetail: String? = nil,
        redacted: Bool,
        language: ArmilLanguage,
        hostId: String? = nil,
        hostDisplayName: String? = nil,
        includeHostName: Bool = false
    ) {
        let content = UNMutableNotificationContent()
        let eventTitle: String
        switch eventKind {
        case "approval":
            eventTitle = language.t("需要工具审批", "Tool approval needed")
        case "delegation_start":
            eventTitle = language.t("协作子任务待启动确认", "Delegation start confirmation needed")
        case "delegation_approval":
            eventTitle = language.t("协作子任务待审批", "Subtask approval needed")
        case "delegation_takeover":
            eventTitle = language.t("子任务由你接管", "Subtask taken over by you")
        case "delegation_attention":
            eventTitle = language.t("协作子任务需要处理", "Collaboration subtask needs attention")
        case "question":
            eventTitle = language.t("等待你回答问题", "Waiting for your reply")
        case "review":
            eventTitle = language.t("任务完成 · 等待验收", "Ready for review")
        default:
            eventTitle = language.t("有新动态待处理", "Attention needed")
        }

        let hostPrefix: String = {
            guard includeHostName, let name = hostDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return ""
            }
            return "[\(name)] "
        }()

        if redacted {
            content.title = "\(hostPrefix)Armil · \(session.callsign)"
            content.body = eventTitle
        } else {
            content.title = "\(hostPrefix)\(session.callsign) · \(eventTitle)"
            let fallbackDetail = session.title.isEmpty ? session.projectName : session.title
            content.body = (customDetail?.isEmpty == false) ? (customDetail ?? fallbackDetail) : fallbackDetail
        }

        content.sound = .default
        let hostQuery = hostId.flatMap { id -> String? in
            let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }
            let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleaned
            return "&host=\(encoded)"
        } ?? ""
        content.userInfo = [
            "deepLink": "armil://session/\(session.workItemId)?event=\(eventKind)\(hostQuery)"
        ]

        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - UNUserNotificationCenterDelegate

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge]
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let rawLink = response.notification.request.content.userInfo["deepLink"] as? String
        guard let rawLink, let url = URL(string: rawLink) else { return }
        await MainActor.run {
            self.onOpenDeepLink?(url)
        }
    }
}
#endif
