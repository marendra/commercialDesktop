import AppKit
import SwiftUI

@MainActor
final class ArahAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: AppStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }

        // Handle locked teardown still writing, locked retained drafts, or unlocked pending/failed edits.
        let needsCheck = store.isLockTeardownInProgress ||
            store.hasAnyRetainedUnsavedDrafts ||
            (store.authState == .unlocked && store.hasPendingOrFailedDrafts)

        guard needsCheck else { return .terminateNow }

        Task { @MainActor in
            // Always wait for any in-flight lock flush before deciding whether quitting is safe.
            if store.isLockTeardownInProgress {
                await store.awaitPendingLockWrites()
            }

            if store.authState != .unlocked {
                if !store.hasAnyRetainedUnsavedDrafts {
                    sender.reply(toApplicationShouldTerminate: true)
                    return
                }
                // Never display private draft contents on the lock screen.
                let count = store.retainedUnsavedDraftTotalCount
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Unsaved Encrypted Edits Pending"
                alert.informativeText = "\(count) draft edit(s) are still held privately in memory and have not been written to the vault yet. Cancel quitting to unlock and save them, or quit and discard them."
                alert.addButton(withTitle: "Cancel Quit")
                alert.addButton(withTitle: "Quit and Discard")

                let response = alert.runModal()
                sender.reply(toApplicationShouldTerminate: response == .alertSecondButtonReturn)
                return
            }

            let savedAll = await store.flushDraftsForTermination()
            if savedAll {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Unsaved Edits Remain"
            alert.informativeText = "Some morning, review, Journal, or Knowledge Base edits have not been saved to the encrypted vault yet. Cancel quitting to save or retry them, or quit and discard them."
            alert.addButton(withTitle: "Cancel Quit")
            alert.addButton(withTitle: "Retry Morning Save")
            alert.addButton(withTitle: "Quit and Discard")

            let response = alert.runModal()
            switch response {
            case .alertSecondButtonReturn:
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
        Window("Arah", id: "main") {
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

                Button("New Journal Entry") {
                    if store.authState == .unlocked { store.requestNewNote() }
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Quick Find…") {
                    if store.authState == .unlocked { store.showQuickFind = true }
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Ask Arah…") {
                    if store.authState == .unlocked { store.presentAskArah() }
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Button("Voice Capture…") {
                    if store.authState == .unlocked { store.presentVoiceCapture() }
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            }

            CommandMenu("Navigate") {
                Button("Dashboard") { navigate(.dashboard) }.keyboardShortcut("0", modifiers: .command)
                Button("Today") { navigate(.today) }.keyboardShortcut("1", modifiers: .command)
                Button("Week") { navigate(.week) }.keyboardShortcut("2", modifiers: .command)
                Button("Goals") { navigate(.goals) }.keyboardShortcut("3", modifiers: .command)
                Button("Knowledge Base") { navigate(.library) }.keyboardShortcut("6", modifiers: .command)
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

        MenuBarExtra("Arah", systemImage: "safari") {
            ArahMenuBarView()
                .environment(store)
        }
        .menuBarExtraStyle(.window)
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
