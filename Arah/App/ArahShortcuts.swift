import AppIntents
import AppKit
import SwiftUI

enum ArahRoute: Sendable {
    case reflection, journal, task, weekly
}

// Siri can run before the first window appears. Only keep a destination, never user content.
@MainActor
final class ShortcutRouter {
    static let shared = ShortcutRouter()
    private weak var store: AppStore?
    private var pending: ArahRoute?
    private var openWindow: OpenWindowAction?

    func attach(_ store: AppStore, openWindow: OpenWindowAction) {
        self.store = store
        self.openWindow = openWindow
        if let pending {
            self.pending = nil
            store.routeShortcut(pending)
        }
    }

    func open(_ route: ArahRoute) {
        guard let store else { pending = route; return }
        openWindow?(id: "main")
        NSApp.activate()
        store.routeShortcut(route)
    }
}

extension AppStore {
    func routeShortcut(_ route: ArahRoute) {
        guard authState == .unlocked, !loadingSession else {
            pendingShortcut = route
            return
        }
        guard voice == nil, !showNewTaskSheet, !showNewNoteSheet, !showNewLibraryNoteSheet,
              !showNewGoalSheet, !showQuickFind, editingGoal == nil, editingTask == nil,
              !showRestoreBackupSheet, !showExportBackupSheet else { return }
        refreshTodayIfCrossedMidnight()
        switch route {
        case .reflection: presentVoice()
        case .journal:
            selectedSection = .journal
            requestNewNote()
        case .task: requestNewTask(plannedDay: todayDay)
        case .weekly:
            selectedWeekStart = calendar.weekRange(containing: todayDay).start
            weeklyRouteID = UUID()
            selectedSection = .review
        }
    }

    func finishShortcutRouting() {
        loadingSession = false
        if let route = pendingShortcut {
            pendingShortcut = nil
            routeShortcut(route)
        }
    }
}

protocol ArahShortcut: AppIntent {
    static var route: ArahRoute { get }
}

extension ArahShortcut {
    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutRouter.shared.open(Self.route)
        return .result()
    }
}

struct StartReflectionIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "Start Morning Reflection"
    static let route = ArahRoute.reflection
}
struct NewJournalIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "New Journal Entry"
    static let route = ArahRoute.journal
}
struct NewTaskIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "New Task"
    static let route = ArahRoute.task
}
struct WeeklyReviewIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "Open Weekly Review"
    static let route = ArahRoute.weekly
}

struct ArahShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartReflectionIntent(),
                    phrases: ["Start my morning reflection in \(.applicationName)", "Morning reflection in \(.applicationName)"],
                    shortTitle: "Morning Reflection", systemImageName: "sun.horizon")
        AppShortcut(intent: NewJournalIntent(), phrases: ["New journal entry in \(.applicationName)"],
                    shortTitle: "New Journal Entry", systemImageName: "book.pages")
        AppShortcut(intent: NewTaskIntent(), phrases: ["New task in \(.applicationName)", "Add a task in \(.applicationName)"],
                    shortTitle: "New Task", systemImageName: "checkmark.circle")
        AppShortcut(intent: WeeklyReviewIntent(), phrases: ["Open weekly review in \(.applicationName)"],
                    shortTitle: "Weekly Review", systemImageName: "calendar")
    }
}
