import SwiftUI

struct MainRootView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Group {
            if store.authState == .unlocked {
                unlockedWorkspace
            } else {
                LockAndWelcomeView()
            }
        }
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

    private var unlockedWorkspace: some View {
        NavigationSplitView {
            List(NavigationSection.allCases, selection: Bindable(store).selectedSection) { section in
                HStack {
                    Label(section.rawValue, systemImage: section.systemImage)
                    Spacer()
                    if (section == .journal && !store.journalDrafts.isEmpty) ||
                       (section == .library && !store.libraryDrafts.isEmpty) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("Unsaved changes")
                    }
                }
                .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 240)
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
                case .review: ReviewView()
                case .settings: SettingsView()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        store.showQuickFind = true
                    } label: {
                        Label("Find", systemImage: "magnifyingglass")
                    }
                    .help("Quick Find (⌘K)")

                    Button {
                        store.requestNewNote()
                    } label: {
                        Label("Add Note", systemImage: "square.and.pencil")
                    }
                    .help("Add Note (⇧⌘N)")

                    Button {
                        store.requestNewTask()
                    } label: {
                        Label("New Task", systemImage: "plus")
                    }
                    .help("New Task (⌘N)")
                }
            }
        }
        // Sensitive sheets are attached strictly inside the unlocked workspace so they disappear immediately on lock.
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
