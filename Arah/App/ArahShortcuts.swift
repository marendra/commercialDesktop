import AppIntents
import AppKit
import SwiftUI

enum ArahRoute: Sendable {
    case reflection, journal, task, libraryNote, voiceCapture, weekly, ask, askPriorities, askDecisions, askGoals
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
        guard voice == nil, voiceCapture == nil, !showNewTaskSheet, !showNewNoteSheet, !showNewLibraryNoteSheet,
              !showNewGoalSheet, !showQuickFind, editingGoal == nil, editingTask == nil,
              !showRestoreBackupSheet, !showExportBackupSheet else { return }
        refreshTodayIfCrossedMidnight()
        switch route {
        case .reflection:
            guard askArah == nil else { return }
            presentVoice()
        case .journal:
            guard askArah == nil else { return }
            selectedSection = .journal
            requestNewNote()
        case .task:
            guard askArah == nil else { return }
            requestNewTask(plannedDay: todayDay)
        case .libraryNote:
            guard askArah == nil else { return }
            selectedSection = .library
            requestNewLibraryNote()
        case .voiceCapture:
            guard askArah == nil else { return }
            presentVoiceCapture()
        case .weekly:
            guard askArah == nil else { return }
            selectedWeekStart = calendar.weekRange(containing: todayDay).start
            weeklyRouteID = UUID()
            selectedSection = .review
        case .ask:
            presentAskArah(preset: nil)
        case .askPriorities:
            presentAskArah(preset: .prioritiesToday)
        case .askDecisions:
            presentAskArah(preset: .decisionsLastWeek)
        case .askGoals:
            presentAskArah(preset: .annualGoals)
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
struct AskArahIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "Ask Arah"
    static let route = ArahRoute.ask
}
struct TodayPrioritiesIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "Today's Priorities in Arah"
    static let route = ArahRoute.askPriorities
}
struct LastWeekDecisionsIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "Last Week's Decisions in Arah"
    static let route = ArahRoute.askDecisions
}
struct GoalProgressIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "Goal Progress in Arah"
    static let route = ArahRoute.askGoals
}

struct NewLibraryNoteIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "New Reference in Arah"
    static let route = ArahRoute.libraryNote
}
struct VoiceCaptureIntent: ArahShortcut {
    static var openAppWhenRun: Bool { true }
    @available(macOS 26, *)
    static var supportedModes: IntentModes { .foreground }

    static let title: LocalizedStringResource = "Voice Capture in Arah"
    static let route = ArahRoute.voiceCapture
}

struct ArahShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskArahIntent(),
                    phrases: ["Ask \(.applicationName)", "Open questions in \(.applicationName)"],
                    shortTitle: "Ask Arah", systemImageName: "sparkles")
        AppShortcut(intent: TodayPrioritiesIntent(),
                    phrases: ["Show today's priorities in \(.applicationName)"],
                    shortTitle: "Today's Priorities", systemImageName: "star")
        AppShortcut(intent: LastWeekDecisionsIntent(),
                    phrases: ["Show last week's decisions in \(.applicationName)"],
                    shortTitle: "Last Week's Decisions", systemImageName: "signpost.right")
        AppShortcut(intent: GoalProgressIntent(),
                    phrases: ["Show my goals this year in \(.applicationName)"],
                    shortTitle: "Goal Progress", systemImageName: "target")
        AppShortcut(intent: StartReflectionIntent(),
                    phrases: ["Start my morning reflection in \(.applicationName)", "Morning reflection in \(.applicationName)"],
                    shortTitle: "Morning Reflection", systemImageName: "sun.horizon")
        AppShortcut(intent: NewJournalIntent(), phrases: ["New journal entry in \(.applicationName)"],
                    shortTitle: "New Journal Entry", systemImageName: "book.pages")
        AppShortcut(intent: NewTaskIntent(), phrases: ["New task in \(.applicationName)", "Add a task in \(.applicationName)"],
                    shortTitle: "New Task", systemImageName: "checkmark.circle")
        AppShortcut(intent: NewLibraryNoteIntent(),
                    phrases: ["New reference in \(.applicationName)", "Add a library note in \(.applicationName)"],
                    shortTitle: "New Reference", systemImageName: "books.vertical")
        AppShortcut(intent: VoiceCaptureIntent(),
                    phrases: ["Voice capture in \(.applicationName)", "Capture note in \(.applicationName)"],
                    shortTitle: "Voice Capture", systemImageName: "mic")
        AppShortcut(intent: WeeklyReviewIntent(), phrases: ["Open weekly review in \(.applicationName)"],
                    shortTitle: "Weekly Review", systemImageName: "calendar")
    }
}
