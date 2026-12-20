import SwiftUI

struct MainRootView: View {
    @Environment(AppStore.self) private var store

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if store.authState == .unlocked {
                unlockedWorkspace
            } else {
                LockAndWelcomeView()
            }
        }
        .onAppear { ShortcutRouter.shared.attach(store, openWindow: openWindow) }
        // Restore stays reachable from both the locked welcome screen and unlocked Settings.
        .sheet(isPresented: Bindable(store).showRestoreBackupSheet) {
            RestoreBackupSheet()
                .environment(store)
        }
        .alert("Notice", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .alert("Done", isPresented: Binding(
            get: { store.infoMessage != nil },
            set: { if !$0 { store.infoMessage = nil } }
        )) {
            Button("OK") { store.infoMessage = nil }
        } message: {
            Text(store.infoMessage ?? "")
        }
    }

    private func navigationRows(_ sections: [NavigationSection]) -> some View {
        ForEach(sections) { section in
            HStack {
                Label(section.rawValue, systemImage: section.systemImage)
                Spacer()
                if (section == .journal && !store.journalDrafts.isEmpty) ||
                    (section == .library && !store.libraryDrafts.isEmpty) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                        .accessibilityLabel("Unsaved changes")
                }
            }
            .tag(section)
        }
    }

    private var unlockedWorkspace: some View {
        NavigationSplitView {
            List(selection: Bindable(store).selectedSection) {
                Section("Workspace") { navigationRows([.dashboard, .today, .week]) }
                Section("Direction") { navigationRows([.goals]) }
                Section("Reflection") { navigationRows([.journal, .review]) }
                Section("Knowledge") { navigationRows([.library]) }
                Section { navigationRows([.settings]) }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 240)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button {
                        Task { await store.lock() }
                    } label: {
                        Label("Lock", systemImage: "lock")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Text("WIB")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        } detail: {
            Group {
                switch store.selectedSection {
                case .dashboard: DashboardView()
                case .today: TodayView()
                case .week: WeekView()
                case .goals: GoalsView()
                case .library: LibraryView()
                case .journal: JournalView()
                case .review: ReviewView().id(store.weeklyRouteID)
                case .settings: SettingsView()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        store.presentVoiceCapture()
                    } label: {
                        Label("Voice Capture", systemImage: "mic")
                    }
                    .help("Voice Capture (⌘⇧M)")

                    Button {
                        store.presentAskArah()
                    } label: {
                        Label("Ask Arah", systemImage: "sparkles")
                    }
                    .help("Ask Arah (⌘⇧K)")

                    Button {
                        store.showQuickFind = true
                    } label: {
                        Label("Find", systemImage: "magnifyingglass")
                    }
                    .help("Quick Find (⌘K)")

                    Menu {
                        Button("New Task", systemImage: "checkmark.circle") { store.requestNewTask() }
                        Button("New Goal", systemImage: "target") {
                            store.newGoalParentID = nil
                            store.newGoalLevel = .year
                            store.showNewGoalSheet = true
                        }
                        Divider()
                        Button("New Journal Entry", systemImage: "book.pages") { store.requestNewNote() }
                        Button("New Reference", systemImage: "books.vertical") { store.requestNewLibraryNote() }
                    } label: {
                        Label("Create", systemImage: "plus")
                    }
                    .help("Create a task, goal, journal entry or reference")
                }
            }
        }
        // Sensitive sheets are attached strictly inside the unlocked workspace so they disappear immediately on lock.
        .sheet(item: Bindable(store).voice, onDismiss: {
            if let task = store.pendingVoiceTask, store.authState == .unlocked {
                store.pendingVoiceTask = nil
                store.requestNewTask(title: task.title, plannedDay: task.day)
            }
        }) { capture in
            VoiceReflectionView(capture: capture)
                .environment(store)
                .interactiveDismissDisabled()
                .onDisappear {
                    if store.voice === capture { store.dismissVoice() }
                    else { capture.clear() }
                }
        }
        .sheet(item: Bindable(store).voiceCapture) { session in
            VoiceCaptureView(session: session)
                .environment(store)
                .interactiveDismissDisabled()
                .onDisappear {
                    if store.voiceCapture === session { store.dismissVoiceCapture() }
                    else { session.clear() }
                }
        }
        .sheet(item: Bindable(store).askArah) { session in
            AskArahView(session: session)
                .environment(store)
                .interactiveDismissDisabled()
                .onDisappear {
                    if store.askArah === session { store.dismissAskArah() }
                    else { session.clear() }
                }
        }
        .sheet(isPresented: Bindable(store).showExportBackupSheet) {
            ExportBackupSheet()
                .environment(store)
        }
        .sheet(isPresented: Bindable(store).showQuickFind) {
            QuickFindSheet()
                .environment(store)
        }
        .sheet(isPresented: Bindable(store).showNewTaskSheet) {
            TaskEditorSheet(existingTask: nil)
                .environment(store)
        }
        .sheet(item: Bindable(store).editingTask) { task in
            TaskEditorSheet(existingTask: task)
                .environment(store)
        }
        .sheet(isPresented: Bindable(store).showNewGoalSheet) {
            GoalEditorSheet(existingGoal: nil)
                .environment(store)
        }
        .sheet(item: Bindable(store).editingGoal) { goal in
            GoalEditorSheet(existingGoal: goal)
                .environment(store)
        }
        .sheet(isPresented: Bindable(store).showNewNoteSheet) {
            NewNoteSheet()
                .environment(store)
        }
        .sheet(isPresented: Bindable(store).showNewLibraryNoteSheet) {
            NewLibraryNoteSheet()
                .environment(store)
        }
    }
}
