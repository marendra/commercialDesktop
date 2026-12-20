import AppKit
import SwiftUI

@MainActor
final class ArahAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: AppStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, store.authState == .unlocked, store.hasPendingOrFailedDrafts else {
            return .terminateNow
        }

        Task { @MainActor in
            let savedAll = await store.flushDraftsForTermination()
            if savedAll {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could Not Save Your Latest Edits"
            alert.informativeText = "Some pending morning or review edits failed to write to the encrypted vault. Cancel quitting to keep editing, retry saving, or quit and discard those unsaved edits."
            alert.addButton(withTitle: "Retry Save")
            alert.addButton(withTitle: "Cancel Quit")
            alert.addButton(withTitle: "Quit Anyway")

            let response = alert.runModal()
            switch response {
            case .alertFirstButtonReturn:
                let retried = await store.flushDraftsForTermination()
                sender.reply(toApplicationShouldTerminate: retried)
            case .alertThirdButtonReturn:
                sender.reply(toApplicationShouldTerminate: true)
            default:
                sender.reply(toApplicationShouldTerminate: false)
            }
        }
        return .terminateLater
    }
}

@main
struct ArahApp: App {
    @NSApplicationDelegateAdaptor(ArahAppDelegate.self) private var appDelegate
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup("Arah") {
            MainRootView()
                .environment(store)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear {
                    appDelegate.store = store
                }
        }
        .defaultSize(width: 1150, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Task") {
                    if store.authState == .unlocked { store.requestNewTask() }
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Add Note") {
                    if store.authState == .unlocked { store.requestNewNote() }
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Quick Find…") {
                    if store.authState == .unlocked { store.showQuickFind = true }
                }
                .keyboardShortcut("k", modifiers: .command)
            }

            CommandMenu("Navigate") {
                Button("Dashboard") { navigate(.dashboard) }.keyboardShortcut("0", modifiers: .command)
                Button("Today") { navigate(.today) }.keyboardShortcut("1", modifiers: .command)
                Button("Week") { navigate(.week) }.keyboardShortcut("2", modifiers: .command)
                Button("Goals") { navigate(.goals) }.keyboardShortcut("3", modifiers: .command)
                Button("Library") { navigate(.library) }.keyboardShortcut("6", modifiers: .command)
                Button("Journal") { navigate(.journal) }.keyboardShortcut("4", modifiers: .command)
                Button("Review") { navigate(.review) }.keyboardShortcut("5", modifiers: .command)
                Divider()
                Button("Lock Vault") {
                    Task { await store.lock() }
                }
                .keyboardShortcut("l", modifiers: .command)
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { navigate(.settings) }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }

    private func navigate(_ section: NavigationSection) {
        guard store.authState == .unlocked else { return }
        Task {
            await store.flushAllDrafts()
            guard !store.hasUnsavedFailedDraft else { return }
            store.selectedSection = section
        }
    }
}
