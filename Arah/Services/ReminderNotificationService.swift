import Foundation
import UserNotifications

enum ReminderRoute: String, Sendable {
    case today
    case weeklyReview
}

protocol NotificationScheduling: Sendable {
    func reconcile(preferences: AppPreferences) async -> NotificationPermissionState
}

enum NotificationPermissionState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

/// Manages privacy-preserving local macOS notifications only.
/// Uses generic lock-screen text with zero private vault details.
final class ReminderNotificationService: NSObject, NotificationScheduling, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let morningRequestID = "arah.reminder.morning"
    static let weeklyRequestID = "arah.reminder.weekly"

    var onSelectRoute: (@Sendable (ReminderRoute) -> Void)?

    override init() {
        super.init()
    }

    func installDelegate() {
        UNUserNotificationCenter.current().delegate = self
    }

    func reconcile(preferences: AppPreferences) async -> NotificationPermissionState {
        let center = UNUserNotificationCenter.current()
        let wantsAny = preferences.morningReminderEnabled || preferences.weeklyReviewReminderEnabled

        if !wantsAny {
            center.removePendingNotificationRequests(withIdentifiers: [Self.morningRequestID, Self.weeklyRequestID])
            let settings = await center.notificationSettings()
            return mapStatus(settings.authorizationStatus)
        }

        let currentSettings = await center.notificationSettings()
        var status = currentSettings.authorizationStatus
        if status == .notDetermined {
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                status = granted ? .authorized : .denied
            } catch {
                status = .denied
            }
        }

        guard status == .authorized || status == .provisional else {
            return .denied
        }

        center.removePendingNotificationRequests(withIdentifiers: [Self.morningRequestID, Self.weeklyRequestID])

        if preferences.morningReminderEnabled {
            let content = UNMutableNotificationContent()
            content.title = "Arah"
            content.body = "Morning planning is ready."
            content.sound = .default
            content.userInfo = ["route": ReminderRoute.today.rawValue]

            var comps = DateComponents()
            comps.timeZone = PlanningCalendar.shared.timeZone
            comps.hour = max(0, min(23, preferences.morningReminderMinutes / 60))
            comps.minute = max(0, min(59, preferences.morningReminderMinutes % 60))
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            let req = UNNotificationRequest(identifier: Self.morningRequestID, content: content, trigger: trigger)
            try? await center.add(req)
        }

        if preferences.weeklyReviewReminderEnabled {
            let content = UNMutableNotificationContent()
            content.title = "Arah"
            content.body = "Weekly review is ready."
            content.sound = .default
            content.userInfo = ["route": ReminderRoute.weeklyReview.rawValue]

            var comps = DateComponents()
            comps.timeZone = PlanningCalendar.shared.timeZone
            comps.weekday = 1 // Sunday in Gregorian Calendar
            comps.hour = max(0, min(23, preferences.weeklyReviewReminderMinutes / 60))
            comps.minute = max(0, min(59, preferences.weeklyReviewReminderMinutes % 60))
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            let req = UNNotificationRequest(identifier: Self.weeklyRequestID, content: content, trigger: trigger)
            try? await center.add(req)
        }

        return .authorized
    }

    func removeAllPending() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.morningRequestID, Self.weeklyRequestID])
    }

    private func mapStatus(_ status: UNAuthorizationStatus) -> NotificationPermissionState {
        switch status {
        case .authorized, .provisional: return .authorized
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let raw = response.notification.request.content.userInfo["route"] as? String,
           let route = ReminderRoute(rawValue: raw) {
            onSelectRoute?(route)
        }
        completionHandler()
    }
}
