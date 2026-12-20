import AppKit
import Foundation
import Observation

enum NavigationSection: String, CaseIterable, Identifiable, Sendable {
    case dashboard = "Dashboard"
    case today = "Today"
    case week = "Week"
    case goals = "Goals"
    case library = "Knowledge Base"
    case journal = "Journal"
    case review = "Review"
    case settings = "Settings"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .today: return "sun.horizon"
        case .week: return "calendar.day.timeline.left"
        case .goals: return "target"
        case .library: return "books.vertical"
        case .journal: return "book.pages"
        case .review: return "checkmark.rectangle.stack"
        case .settings: return "gearshape"
        }
    }
}

enum AuthState: Equatable, Sendable {
    case firstLaunch
    case locked
    case unlocking
    case unlocked
    case missingEntitlement(String)
    case missingKey(String)
    case corruptVault(String)
    case missingVaultFile(String)
}

enum SaveStatus: Equatable, Sendable {
    case saved
    case unsaved
    case saving
    case failed(String)

    var label: String {
        switch self {
        case .saved: return "Saved"
        case .unsaved: return "Unsaved changes"
        case .saving: return "Saving…"
        case .failed: return "Save failed"
        }
    }
}

struct DraftKey: Hashable, Sendable {
    let day: LocalDay
    let type: EntryType
}

struct EntryDraft: Equatable, Sendable {
    var body: String
    var goalIDs: [UUID]
    var revision: Int
}

struct JournalEditDraft: Equatable, Sendable {
    var body: String
    var goalIDs: [UUID]
    var revision: Int
    var lastError: String?
}

struct LibraryEditDraft: Equatable, Sendable {
    var title: String
    var category: String
    var body: String
    var isPinned: Bool
    var goalIDs: [UUID]
    var revision: Int
    var lastError: String?
}

@MainActor
@Observable
final class AppStore {
    let vaultManager: VaultManager
    let autoBackupService: AutoBackupService
    let bookmarkService = SecurityScopedBookmarkService()
    let notificationService = ReminderNotificationService()
    let lockMonitor = LockLifecycleMonitor()
    let calendar: PlanningCalendar
    let clock: PlanningClock

    // Auth & Session
    var authState: AuthState = .locked
    var activePointer: ActiveVaultPointer?
    var lockMessage: String?
    var voice: VoiceReflection?
    var voiceCapture: VoiceCaptureSession?
    var askArah: AskArahSession?
    var pendingVoiceTask: (title: String, day: LocalDay)?
    var pendingShortcut: ArahRoute?
    var loadingSession = false
    var weeklyRouteID = UUID()
    var pendingNotificationRoute: ReminderRoute?
    var database: VaultDatabase?
    private var sessionKey: SensitiveBytes?
    var sessionGeneration: Int = 0

    // Navigation
    var selectedSection: NavigationSection = .dashboard
    var selectedDay: LocalDay
    var todayDay: LocalDay
    var selectedWeekStart: LocalDay
    var selectedGoalID: UUID?
    var selectedLibraryNoteID: UUID?
    var selectedJournalEntryID: UUID?
    var showInspector = true

    // Vault Data (cleared immediately on lock!)
    var metadata: VaultMetadata?
    var goals: [Goal] = []
    var tasks: [TaskItem] = []
    var series: [TaskSeries] = []
    var entries: [Entry] = []
    var libraryNotes: [LibraryNote] = []
    var linkedFiles: [LinkedFile] = []
    var events: [EventRecord] = []
    var preferences = AppPreferences()
    var notificationPermission: NotificationPermissionState = .notDetermined

    // Computed snapshots cached per load
    var progressSnapshots: [UUID: GoalProgressSnapshot] = [:]

    // Draft management (in-memory ONLY; failed/unsaved drafts are strictly scoped per vault ID)
    var drafts: [DraftKey: EntryDraft] = [:]
    var entryReferences: [UUID: Set<UUID>] = [:]
    var referenceSource: Entry?
    var journalDrafts: [UUID: JournalEditDraft] = [:]
    var libraryDrafts: [UUID: LibraryEditDraft] = [:]
    var savingJournalIDs: Set<UUID> = []
    var savingLibraryIDs: Set<UUID> = []
    var saveStatus: SaveStatus = .saved
    private var debounceTasks: [DraftKey: Task<Void, Never>] = [:]
    private var failedDraftsByVault: [String: [DraftKey: EntryDraft]] = [:]
    private var retainedJournalDraftsByVault: [String: [UUID: JournalEditDraft]] = [:]
    private var retainedLibraryDraftsByVault: [String: [UUID: LibraryEditDraft]] = [:]
    private var nextRevision: Int = 1
    private var isLockInProgress = false
    private var lockTeardownTask: Task<Void, Never>?

    // Automatic Backup (per-Mac config; passphrase held in memory ONLY while unlocked)
    var autoBackupConfig: AutoBackupConfig = AutoBackupConfig()
    var autoBackupStatus: AutoBackupStatus = .disabled
    var isAutoBackingUp: Bool = false
    var autoBackupErrorMessage: String?
    var autoBackupPassphrase: SensitiveBytes?
    var autoBackupTimerTask: Task<Void, Never>?

    // Global feedback & sheets
    var errorMessage: String?
    var infoMessage: String?
    var showQuickFind = false
    var showNewTaskSheet = false
    var showNewNoteSheet = false
    var showExportBackupSheet = false
    var showRestoreBackupSheet = false
    var preselectedTaskDate: LocalDay?
    var preselectedTaskStartMinutes: Int?
    var preselectedTaskTitle: String?
    var preselectedTaskGoalID: UUID?
    var preselectedNoteGoalID: UUID?
    var preselectedLibraryGoalID: UUID?
    var showNewLibraryNoteSheet = false
    var editingTask: TaskItem?
    var editingGoal: Goal?
    var newGoalParentID: UUID?
    var newGoalLevel: GoalLevel?
    var showNewGoalSheet = false

    init(
        vaultManager: VaultManager = VaultManager(),
        calendar: PlanningCalendar = .shared,
        clock: PlanningClock = SystemClock()
    ) {
        self.vaultManager = vaultManager
        self.autoBackupService = AutoBackupService(rootDirectory: vaultManager.rootDirectory)
        self.calendar = calendar
        self.clock = clock
        let today = calendar.localDay(from: clock.now)
        self.todayDay = today
        self.selectedDay = today
        self.selectedWeekStart = calendar.weekRange(containing: today).start

        notificationService.installDelegate()
        notificationService.onSelectRoute = { [weak self] route in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.authState == .unlocked {
                    self.applyNotificationRoute(route)
                } else {
                    self.pendingNotificationRoute = route
                }
            }
        }

        lockMonitor.onShouldLock = { [weak self] in
            Task { @MainActor [weak self] in
                if self?.authState == .unlocked {
                    await self?.lock()
                }
            }
        }
        lockMonitor.onShouldRefreshToday = { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshTodayIfCrossedMidnight()
            }
        }

        evaluateLaunchState()
    }

    // MARK: - Launch & Authentication

    func evaluateLaunchState() {
        switch vaultManager.detectState() {
        case .firstLaunch:
            authState = .firstLaunch
            activePointer = nil
        case .locked(let pointer):
            authState = .locked
            activePointer = pointer
        case .corruptPointer(let detail):
            authState = .corruptVault(detail)
        case .missingVaultFile(let pointer):
            activePointer = pointer
            authState = .missingVaultFile("Vault database file is missing at \(vaultManager.vaultFileURL(for: pointer.activeVaultID).path).")
        }
    }

    func createVault() {
        guard authState == .firstLaunch else { return }
        authState = .unlocking
        lockMessage = nil
        Task {
            do {
                let result = try await Task.detached { [vaultManager] in
                    try vaultManager.createNewVault()
                }.value
                sessionGeneration += 1
                activePointer = result.pointer
                database = result.database
                sessionKey = result.rawKey
                loadingSession = true
                authState = .unlocked
                lockMonitor.start(idleMinutes: preferences.idleLockMinutes)
                await reloadAllData()
                guard authState == .unlocked else { return }
                selectedSection = .dashboard
                finishShortcutRouting()
            } catch let error as KeychainError {
                handleAuthError(error, isFirstLaunch: true)
            } catch {
                lockMessage = error.localizedDescription
                authState = .firstLaunch
            }
        }
    }

    /// Testable core unlock completion hook after VaultManager returns an opened vault.
    func completeUnlock(
        pointer: ActiveVaultPointer,
        database: VaultDatabase,
        rawKey: SensitiveBytes,
        targetGeneration: Int
    ) async {
        sessionGeneration = targetGeneration
        activePointer = pointer
        self.database = database
        sessionKey = rawKey
        loadingSession = true
        authState = .unlocked
        // Refresh planning date immediately before displaying Dashboard or routing notifications.
        refreshTodayIfCrossedMidnight()
        lockMonitor.start(idleMinutes: preferences.idleLockMinutes)
        await reloadAllData()
        await loadAutoBackupOnUnlock(vaultID: pointer.activeVaultID)

        guard sessionGeneration == targetGeneration, authState == .unlocked else { return }
        // Only restore retained drafts that originated from THIS exact vault ID.
        if let retained = failedDraftsByVault.removeValue(forKey: pointer.activeVaultID), !retained.isEmpty {
            for (k, d) in retained {
                drafts[k] = d
            }
            saveStatus = .failed("Unsaved edits for this vault were restored in memory. Click Retry Save.")
        } else {
            saveStatus = .saved
        }
        if let jRetained = retainedJournalDraftsByVault.removeValue(forKey: pointer.activeVaultID) {
            for (id, d) in jRetained { journalDrafts[id] = d }
        }
        if let lRetained = retainedLibraryDraftsByVault.removeValue(forKey: pointer.activeVaultID) {
            for (id, d) in lRetained { libraryDrafts[id] = d }
        }

        if let route = pendingNotificationRoute {
            pendingNotificationRoute = nil
            applyNotificationRoute(route)
        } else {
            selectedSection = .dashboard
        }
        finishShortcutRouting()
    }

    func unlockVault() {
        guard authState != .unlocking, authState != .unlocked, !isLockInProgress else { return }
        let priorState = authState
        authState = .unlocking
        lockMessage = nil
        let targetGeneration = sessionGeneration + 1
        Task {
            do {
                let result = try await Task.detached { [vaultManager] in
                    try vaultManager.unlockExistingVault(reason: "Unlock your private Arah vault.")
                }.value
                await completeUnlock(
                    pointer: result.pointer,
                    database: result.database,
                    rawKey: result.rawKey,
                    targetGeneration: targetGeneration
                )
            } catch let error as KeychainError {
                handleAuthError(error, isFirstLaunch: priorState == .firstLaunch)
            } catch {
                lockMessage = error.localizedDescription
                authState = .corruptVault(error.localizedDescription)
            }
        }
    }

    private func handleAuthError(_ error: KeychainError, isFirstLaunch: Bool) {
        lockMessage = error.localizedDescription
        switch error {
        case .missingEntitlement:
            authState = .missingEntitlement(error.localizedDescription)
        case .itemNotFound:
            authState = .missingKey(error.localizedDescription)
        case .userCanceled:
            authState = isFirstLaunch ? .firstLaunch : .locked
        default:
            authState = isFirstLaunch ? .firstLaunch : .locked
        }
    }

    /// Immediately obscures UI and dismisses all sensitive sheets BEFORE the first suspension point.
    /// Pending edits are then flushed off-UI to the snapshotted database connection; any failed
    /// morning/review drafts and any unsaved Journal/Library drafts are retained strictly under
    /// their originating vault ID in process memory.
    func lock(message: String? = nil) async {
        guard authState == .unlocked else {
            await awaitPendingLockWrites()
            return
        }
        isLockInProgress = true
        dismissVoice()
        dismissVoiceCapture()
        dismissAskArah()
        clearAutoBackupSession()
        pendingVoiceTask = nil
        pendingShortcut = nil
        loadingSession = false
        sessionGeneration += 1

        // 1. Capture private teardown snapshot synchronously before hiding UI.
        let originVaultID = activePointer?.activeVaultID
        let pendingDrafts = drafts
        let pendingJournal = journalDrafts
        let pendingLibrary = libraryDrafts
        let dbToClose = database
        let keyToClear = sessionKey

        for (_, task) in debounceTasks { task.cancel() }
        debounceTasks.removeAll()

        // 2. IMMEDIATELY hide workspace, stop monitors, dismiss ALL sensitive sheets, and clear state.
        authState = .locked
        lockMessage = message
        lockMonitor.stop()

        database = nil
        sessionKey = nil
        goals = []
        tasks = []
        series = []
        entries = []
        libraryNotes = []
        referenceSource = nil
        entryReferences = [:]
        linkedFiles = []
        events = []
        metadata = nil
        progressSnapshots = [:]
        drafts = [:]
        journalDrafts = [:]
        libraryDrafts = [:]
        savingJournalIDs = []
        savingLibraryIDs = []
        saveStatus = .saved
        selectedGoalID = nil
        selectedLibraryNoteID = nil
        selectedJournalEntryID = nil
        showQuickFind = false
        showNewTaskSheet = false
        showNewNoteSheet = false
        showNewLibraryNoteSheet = false
        showNewGoalSheet = false
        showExportBackupSheet = false
        editingTask = nil
        editingGoal = nil
        preselectedTaskDate = nil
        preselectedTaskStartMinutes = nil
        preselectedTaskTitle = nil
        preselectedTaskGoalID = nil
        preselectedNoteGoalID = nil
        preselectedLibraryGoalID = nil
        newGoalParentID = nil
        newGoalLevel = nil

        // Retain unsaved Journal/Library drafts privately under their originating vault ID.
        if let originVaultID {
            if !pendingJournal.isEmpty {
                var existing = retainedJournalDraftsByVault[originVaultID] ?? [:]
                for (id, d) in pendingJournal { existing[id] = d }
                retainedJournalDraftsByVault[originVaultID] = existing
            }
            if !pendingLibrary.isEmpty {
                var existing = retainedLibraryDraftsByVault[originVaultID] ?? [:]
                for (id, d) in pendingLibrary { existing[id] = d }
                retainedLibraryDraftsByVault[originVaultID] = existing
            }
        }

        // 3. Flush snapshotted morning/review drafts off-UI while UI is already obscured.
        // Track the teardown task so termination (⌘Q) always waits for it to finish cleanly.
        let teardown = Task { @MainActor [weak self] in
            var failedForOrigin: [DraftKey: EntryDraft] = [:]
            if let dbToClose, !pendingDrafts.isEmpty {
                for (key, draft) in pendingDrafts {
                    do {
                        _ = try await dbToClose.upsertUniqueEntry(
                            localDay: key.day,
                            type: key.type,
                            body: draft.body,
                            goalIDs: draft.goalIDs
                        )
                    } catch {
                        failedForOrigin[key] = draft
                    }
                }
            }

            if let self, let originVaultID, !failedForOrigin.isEmpty {
                var existing = self.failedDraftsByVault[originVaultID] ?? [:]
                for (k, d) in failedForOrigin {
                    existing[k] = d
                }
                self.failedDraftsByVault[originVaultID] = existing
            }

            await dbToClose?.close()
            keyToClear?.clear()
            self?.isLockInProgress = false
            self?.lockTeardownTask = nil
        }
        lockTeardownTask = teardown
        await teardown.value
    }

    var isLockTeardownInProgress: Bool {
        isLockInProgress || lockTeardownTask != nil
    }

    func awaitPendingLockWrites() async {
        while let task = lockTeardownTask {
            await task.value
        }
    }

    var hasAnyRetainedUnsavedDrafts: Bool {
        failedDraftsByVault.values.contains { !$0.isEmpty } ||
        retainedJournalDraftsByVault.values.contains { !$0.isEmpty } ||
        retainedLibraryDraftsByVault.values.contains { !$0.isEmpty }
    }

    var retainedUnsavedDraftTotalCount: Int {
        failedDraftsByVault.values.reduce(0) { $0 + $1.count } +
        retainedJournalDraftsByVault.values.reduce(0) { $0 + $1.count } +
        retainedLibraryDraftsByVault.values.reduce(0) { $0 + $1.count }
    }

    /// Used by tests & AppStore diagnostics to inspect vault-scoped retained draft count.
    func retainedFailedDraftCount(for vaultID: String) -> Int {
        (failedDraftsByVault[vaultID]?.count ?? 0) +
        (retainedJournalDraftsByVault[vaultID]?.count ?? 0) +
        (retainedLibraryDraftsByVault[vaultID]?.count ?? 0)
    }

    // MARK: - Reload & Calendar Refresh

    private func horizonEnd() -> LocalDay {
        let weekEnd = calendar.addingDays(6, to: selectedWeekStart)
        let base = max(weekEnd, todayDay)
        return calendar.addingDays(30, to: base)
    }

    func reloadAllData() async {
        guard let db = database else { return }
        let gen = sessionGeneration
        let horizon = horizonEnd()
        do {
            let snap = try await db.loadSnapshot(generatingRecurrencesThrough: horizon)
            guard gen == sessionGeneration, authState == .unlocked else { return }
            metadata = snap.metadata
            goals = snap.goals
            tasks = snap.tasks
            series = snap.series
            entries = snap.entries
            libraryNotes = snap.libraryNotes
            entryReferences = snap.entryReferences
            linkedFiles = snap.linkedFiles
            events = snap.events
            preferences = snap.preferences
            lockMonitor.updateIdleTimeout(minutes: preferences.idleLockMinutes)
            recomputeProgress()
            updateAutoBackupStatusAfterDataLoad()
            notificationPermission = await notificationService.reconcile(preferences: preferences)
        } catch {
            guard gen == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func recomputeProgress() {
        progressSnapshots = ProgressCalculator.computeSnapshots(
            goals: goals,
            tasks: tasks,
            entries: entries,
            events: events,
            today: todayDay,
            calendar: calendar
        )
    }

    func refreshTodayIfCrossedMidnight() {
        let current = calendar.localDay(from: clock.now)
        if current != todayDay {
            let wasViewingToday = (selectedDay == todayDay)
            todayDay = current
            // Only advance selectedDay if the user was already on today (never redirect historical editing).
            if wasViewingToday {
                selectedDay = current
            }
            recomputeProgress()
        }
    }

    private func applyNotificationRoute(_ route: ReminderRoute) {
        switch route {
        case .today:
            selectedDay = todayDay
            selectedSection = .today
        case .weeklyReview:
            selectedWeekStart = calendar.weekRange(containing: todayDay).start
            selectedSection = .review
        }
    }

    // MARK: - Debounced Draft Persistence (400 ms)

    func draft(for day: LocalDay, type: EntryType) -> EntryDraft {
        let key = DraftKey(day: day, type: type)
        if let existing = drafts[key] { return existing }
        if let entry = entries.first(where: { $0.localDay == day && $0.type == type }) {
            return EntryDraft(body: entry.body, goalIDs: entry.goalIDs, revision: 0)
        }
        return EntryDraft(body: "", goalIDs: [], revision: 0)
    }

    func updateDraft(day: LocalDay, type: EntryType, body: String, goalIDs: [UUID]) {
        guard authState == .unlocked, !isLockInProgress else { return }
        let key = DraftKey(day: day, type: type)
        let rev = nextRevision
        nextRevision += 1
        drafts[key] = EntryDraft(body: body, goalIDs: goalIDs, revision: rev)
        saveStatus = .saving

        debounceTasks[key]?.cancel()
        debounceTasks[key] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.persistDraft(key: key)
        }
    }

    func persistDraft(key: DraftKey) async {
        guard let db = database, let current = drafts[key] else { return }
        let gen = sessionGeneration
        let targetRev = current.revision
        do {
            let saved = try await db.upsertUniqueEntry(
                localDay: key.day,
                type: key.type,
                body: current.body,
                goalIDs: current.goalIDs
            )
            guard gen == sessionGeneration else { return }
            // Never overwrite newer edits if user kept typing during the async write.
            if let latest = drafts[key], latest.revision == targetRev {
                drafts.removeValue(forKey: key)
                if let saved {
                    mergeEntry(saved)
                }
                if drafts.isEmpty {
                    saveStatus = .saved
                }
            }
        } catch {
            guard gen == sessionGeneration else { return }
            saveStatus = .failed(error.localizedDescription)
        }
    }

    func flushAllDrafts() async {
        for (_, task) in debounceTasks { task.cancel() }
        debounceTasks.removeAll()
        let keys = Array(drafts.keys)
        for key in keys {
            await persistDraft(key: key)
        }
    }

    var hasUnsavedFailedDraft: Bool {
        if case .failed = saveStatus { return true }
        return false
    }

    var hasPendingOrFailedDrafts: Bool {
        !drafts.isEmpty || hasUnsavedFailedDraft || !journalDrafts.isEmpty || !libraryDrafts.isEmpty
    }

    var hasUnsavedEditorDrafts: Bool {
        !journalDrafts.isEmpty || !libraryDrafts.isEmpty
    }

    /// Flushes all pending drafts before app termination and returns whether every write succeeded.
    func flushDraftsForTermination() async -> Bool {
        if isLockTeardownInProgress {
            await awaitPendingLockWrites()
        }
        guard authState == .unlocked else {
            return !hasAnyRetainedUnsavedDrafts
        }
        await flushAllDrafts()
        if isLockTeardownInProgress { await awaitPendingLockWrites() }
        return !hasPendingOrFailedDrafts && !hasAnyRetainedUnsavedDrafts
    }

    // MARK: - Revision-Checked Journal & Library Draft Management

    func journalDraft(for entry: Entry) -> JournalEditDraft {
        if !entry.type.isFreeformNote {
            let shared = draft(for: entry.localDay, type: entry.type)
            return JournalEditDraft(body: shared.body, goalIDs: shared.goalIDs, revision: shared.revision, lastError: nil)
        }
        if let d = journalDrafts[entry.id] { return d }
        return JournalEditDraft(body: entry.body, goalIDs: entry.goalIDs, revision: 0, lastError: nil)
    }

    func updateJournalDraft(entry: Entry, body: String, goalIDs: [UUID]) {
        guard authState == .unlocked, !isLockInProgress else { return }
        if !entry.type.isFreeformNote {
            updateDraft(day: entry.localDay, type: entry.type, body: body, goalIDs: goalIDs)
            return
        }
        if !savingJournalIDs.contains(entry.id) && body == entry.body && Set(goalIDs) == Set(entry.goalIDs) {
            journalDrafts.removeValue(forKey: entry.id)
            return
        }
        let rev = nextRevision
        nextRevision += 1
        journalDrafts[entry.id] = JournalEditDraft(body: body, goalIDs: goalIDs, revision: rev, lastError: nil)
    }

    func discardJournalDraft(entryID: UUID) {
        journalDrafts.removeValue(forKey: entryID)
    }

    func journalSaveStatus(for entryID: UUID) -> SaveStatus {
        if let entry = entries.first(where: { $0.id == entryID }), !entry.type.isFreeformNote {
            return drafts[DraftKey(day: entry.localDay, type: entry.type)] == nil ? .saved : saveStatus
        }
        if savingJournalIDs.contains(entryID) { return .saving }
        if let d = journalDrafts[entryID] {
            if let err = d.lastError { return .failed(err) }
            return .unsaved
        }
        return .saved
    }

    func saveJournalDraft(for entry: Entry) async {
        if !entry.type.isFreeformNote {
            await persistDraft(key: DraftKey(day: entry.localDay, type: entry.type))
            return
        }
        guard !savingJournalIDs.contains(entry.id), let db = database, let snapshot = journalDrafts[entry.id] else { return }
        let targetRev = snapshot.revision
        let gen = sessionGeneration
        savingJournalIDs.insert(entry.id)
        defer { savingJournalIDs.remove(entry.id) }

        var updated = entry
        updated.body = snapshot.body
        updated.goalIDs = snapshot.goalIDs
        do {
            let saved = try await db.saveFreeformEntry(updated)
            guard gen == sessionGeneration else { return }
            mergeEntry(saved)
            // Only clear the draft if no newer revision was typed while this save was in flight.
            if journalDrafts[entry.id]?.revision == targetRev {
                journalDrafts.removeValue(forKey: entry.id)
            }
        } catch {
            guard gen == sessionGeneration else { return }
            if var latest = journalDrafts[entry.id] {
                latest.lastError = error.localizedDescription
                journalDrafts[entry.id] = latest
            }
        }
    }

    func libraryDraft(for note: LibraryNote) -> LibraryEditDraft {
        if let d = libraryDrafts[note.id] { return d }
        return LibraryEditDraft(
            title: note.title, category: note.category, body: note.body,
            isPinned: note.isPinned, goalIDs: note.goalIDs, revision: 0, lastError: nil
        )
    }

    func updateLibraryDraft(note: LibraryNote, title: String, category: String, body: String, isPinned: Bool, goalIDs: [UUID]) {
        guard authState == .unlocked, !isLockInProgress else { return }
        if !savingLibraryIDs.contains(note.id) && title == note.title && category == note.category && body == note.body &&
           isPinned == note.isPinned && Set(goalIDs) == Set(note.goalIDs) {
            libraryDrafts.removeValue(forKey: note.id)
            return
        }
        let rev = nextRevision
        nextRevision += 1
        libraryDrafts[note.id] = LibraryEditDraft(
            title: title, category: category, body: body,
            isPinned: isPinned, goalIDs: goalIDs, revision: rev, lastError: nil
        )
    }

    func discardLibraryDraft(noteID: UUID) {
        libraryDrafts.removeValue(forKey: noteID)
    }

    func librarySaveStatus(for noteID: UUID) -> SaveStatus {
        if savingLibraryIDs.contains(noteID) { return .saving }
        if let d = libraryDrafts[noteID] {
            if let err = d.lastError { return .failed(err) }
            return .unsaved
        }
        return .saved
    }

    func saveLibraryDraft(for note: LibraryNote) async {
        guard !savingLibraryIDs.contains(note.id), let db = database, let snapshot = libraryDrafts[note.id] else { return }
        let targetRev = snapshot.revision
        let gen = sessionGeneration
        savingLibraryIDs.insert(note.id)
        defer { savingLibraryIDs.remove(note.id) }

        var updated = note
        updated.title = snapshot.title
        updated.category = snapshot.category
        updated.body = snapshot.body
        updated.isPinned = snapshot.isPinned
        updated.goalIDs = snapshot.goalIDs
        do {
            let saved = try await db.saveLibraryNote(updated)
            guard gen == sessionGeneration else { return }
            if let idx = libraryNotes.firstIndex(where: { $0.id == saved.id }) {
                libraryNotes[idx] = saved
            } else {
                libraryNotes.insert(saved, at: 0)
            }
            libraryNotes.sort {
                if $0.isPinned != $1.isPinned { return $0.isPinned }
                return $0.updatedAt > $1.updatedAt
            }
            if libraryDrafts[note.id]?.revision == targetRev {
                libraryDrafts.removeValue(forKey: note.id)
            }
        } catch {
            guard gen == sessionGeneration else { return }
            if var latest = libraryDrafts[note.id] {
                latest.lastError = error.localizedDescription
                libraryDrafts[note.id] = latest
            }
        }
    }

    private func mergeEntry(_ entry: Entry) {
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx] = entry
        } else {
            entries.insert(entry, at: 0)
        }
        recomputeProgress()
    }

    // MARK: - CRUD Actions

    func saveGoal(_ goal: Goal) async throws {
        guard let db = database else { return }
        _ = try await db.saveGoal(goal)
        await reloadAllData()
    }

    func saveTask(_ task: TaskItem, actionOverride: String? = nil) async throws {
        guard let db = database else { return }
        _ = try await db.saveTask(task, actionOverride: actionOverride)
        await reloadAllData()
    }

    func toggleTaskCompletion(_ task: TaskItem) async {
        var updated = task
        updated.state = (task.state == .done) ? .open : .done
        do {
            try await saveTask(updated)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveSeries(_ s: TaskSeries) async throws {
        guard let db = database else { return }
        _ = try await db.saveSeries(s, generatingThrough: horizonEnd())
        await reloadAllData()
    }

    func skipOccurrence(_ task: TaskItem, scope: RecurrenceEditScope) async {
        guard let db = database else { return }
        do {
            try await db.skipOccurrence(task: task, scope: scope)
            await reloadAllData()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateFutureOccurrences(fromTask task: TaskItem, newTitle: String, newStartMinutes: Int?, newEndMinutes: Int?, newGoalID: UUID?) async {
        guard let db = database else { return }
        do {
            try await db.updateFutureOccurrences(
                fromTask: task,
                newTitle: newTitle,
                newStartMinutes: newStartMinutes,
                newEndMinutes: newEndMinutes,
                newGoalID: newGoalID,
                horizonEnd: horizonEnd()
            )
            await reloadAllData()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveFreeformEntry(_ entry: Entry) async throws {
        guard let db = database else { return }
        let saved = try await db.saveFreeformEntry(entry)
        mergeEntry(saved)
        await reloadAllData()
    }

    func setReference(entryID: UUID, noteID: UUID, linked: Bool) async {
        guard let db = database else { return }
        let gen = sessionGeneration
        do {
            try await db.setReference(entryID: entryID, noteID: noteID, linked: linked)
            guard sessionGeneration == gen else { return }
            if linked { entryReferences[entryID, default: []].insert(noteID) }
            else { entryReferences[entryID]?.remove(noteID) }
        } catch {
            if sessionGeneration == gen { errorMessage = error.localizedDescription }
        }
    }

    func setReferenceGoal(noteID: UUID, goalID: UUID, linked: Bool) async {
        guard let db = database else { return }
        guard !savingLibraryIDs.contains(noteID) else {
            errorMessage = "This reference is still saving. Try changing its goal link again in a moment."
            return
        }
        let gen = sessionGeneration
        savingLibraryIDs.insert(noteID)
        defer { savingLibraryIDs.remove(noteID) }
        do {
            try await db.setReferenceGoal(noteID: noteID, goalID: goalID, linked: linked)
            guard gen == sessionGeneration else { return }
            if var draft = libraryDrafts[noteID] {
                draft.goalIDs.removeAll { $0 == goalID }
                if linked { draft.goalIDs.append(goalID) }
                libraryDrafts[noteID] = draft
            }
            if let index = libraryNotes.firstIndex(where: { $0.id == noteID }) {
                libraryNotes[index].goalIDs.removeAll { $0 == goalID }
                if linked { libraryNotes[index].goalIDs.append(goalID) }
            }
        } catch {
            if gen == sessionGeneration { errorMessage = error.localizedDescription }
        }
    }

    func saveLibraryNote(_ note: LibraryNote, sourceEntryID: UUID? = nil) async throws {
        guard let db = database else { throw SQLCipherError.databaseClosed }
        let gen = sessionGeneration
        let saved = try await db.saveLibraryNote(note, sourceEntryID: sourceEntryID)
        guard gen == sessionGeneration else { return }
        selectedLibraryNoteID = saved.id
        await reloadAllData()
    }

    func deleteLibraryNote(id: UUID) async {
        guard let db = database else { return }
        do {
            try await db.deleteLibraryNote(id: id)
            libraryDrafts.removeValue(forKey: id)
            if selectedLibraryNoteID == id { selectedLibraryNoteID = nil }
            await reloadAllData()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var urgentTasks: [TaskItem] {
        SchedulingLogic.urgentTasks(today: todayDay, tasks: tasks, limit: 5, calendar: calendar)
    }

    func savePreferences(_ newPrefs: AppPreferences) async {
        guard let db = database else { return }
        do {
            try await db.savePreferences(newPrefs)
            preferences = newPrefs
            lockMonitor.updateIdleTimeout(minutes: newPrefs.idleLockMinutes)
            notificationPermission = await notificationService.reconcile(preferences: newPrefs)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func search(query: String) async -> [QuickFindResult] {
        guard let db = database else { return [] }
        return (try? await db.search(query: query)) ?? []
    }

    // MARK: - Linked Files (Local & OneDrive Security-Scoped Bookmarks)

    func attachFile(url: URL, to targetType: LinkedFileTargetType, targetID: UUID, note: String = "") async {
        guard let db = database else { return }
        do {
            let created = try bookmarkService.createBookmark(for: url)
            let now = clock.now
            let file = LinkedFile(
                id: UUID(),
                targetType: targetType,
                targetID: targetID,
                displayName: created.displayName,
                lastKnownPath: created.lastKnownPath,
                bookmarkData: created.bookmarkData,
                note: note,
                createdAt: now,
                updatedAt: now
            )
            _ = try await db.saveLinkedFile(file)
            await reloadAllData()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func pickAndAttachFile(to targetType: LinkedFileTargetType, targetID: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Link Local or OneDrive File"
        panel.message = "Arah links files in place and never copies or deletes them."
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Link"
        guard panel.runModal() == .OK else { return }
        Task {
            for url in panel.urls {
                await attachFile(url: url, to: targetType, targetID: targetID)
            }
        }
    }

    func relinkFile(_ file: LinkedFile) {
        let panel = NSOpenPanel()
        panel.title = "Relink '\(file.displayName)'"
        panel.message = "Previous path: \(file.lastKnownPath)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Relink"
        guard panel.runModal() == .OK, let url = panel.url, let db = database else { return }
        Task {
            do {
                let created = try bookmarkService.createBookmark(for: url)
                var updated = file
                updated.displayName = created.displayName
                updated.lastKnownPath = created.lastKnownPath
                updated.bookmarkData = created.bookmarkData
                _ = try await db.saveLinkedFile(updated)
                await reloadAllData()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func openLinkedFile(_ file: LinkedFile) {
        do {
            let refreshed = try bookmarkService.withResolvedURL(bookmarkData: file.bookmarkData) { url, staleRefresh in
                NSWorkspace.shared.open(url)
                return staleRefresh
            }
            if let refreshed, let db = database {
                var updated = file
                updated.bookmarkData = refreshed
                Task {
                    _ = try? await db.saveLinkedFile(updated)
                    await reloadAllData()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func revealLinkedFile(_ file: LinkedFile) {
        do {
            let refreshed = try bookmarkService.withResolvedURL(bookmarkData: file.bookmarkData) { url, staleRefresh in
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return staleRefresh
            }
            if let refreshed, let db = database {
                var updated = file
                updated.bookmarkData = refreshed
                Task {
                    _ = try? await db.saveLinkedFile(updated)
                    await reloadAllData()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func unlinkFile(_ file: LinkedFile) async {
        guard let db = database else { return }
        do {
            try await db.unlinkFile(id: file.id)
            await reloadAllData()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func linkedFileStatus(_ file: LinkedFile) -> LinkedFileStatus {
        do {
            let result = try bookmarkService.resolveAndInspect(bookmarkData: file.bookmarkData)
            return .available(url: result.url, isDirectory: result.isDirectory)
        } catch {
            return .missing(reason: error.localizedDescription)
        }
    }

    func files(for targetType: LinkedFileTargetType, targetID: UUID) -> [LinkedFile] {
        linkedFiles.filter { $0.targetType == targetType && $0.targetID == targetID }
    }

    // MARK: - Backup & Restore

    func exportBackup(to destinationURL: URL, passphrase: SensitiveBytes) async throws {
        guard let db = database else { throw SQLCipherError.databaseClosed }
        await flushAllDrafts()
        if !drafts.isEmpty || hasUnsavedFailedDraft {
            throw BackupError.pendingUnsavedChanges("One or more morning or review drafts failed to save.")
        }
        if !journalDrafts.isEmpty || !libraryDrafts.isEmpty {
            throw BackupError.pendingUnsavedChanges("Save or discard your open Journal or Knowledge Base edits first.")
        }
        try await BackupService.exportBackup(from: db, to: destinationURL, passphrase: passphrase)
        var updatedPrefs = preferences
        updatedPrefs.lastSuccessfulExportAt = clock.now
        await savePreferences(updatedPrefs)
        infoMessage = "Encrypted backup saved to \(destinationURL.lastPathComponent)."
    }

    func performRestore(from backupURL: URL, passphrase: SensitiveBytes) async throws {
        guard !isLockTeardownInProgress, !hasAnyRetainedUnsavedDrafts else {
            throw BackupError.pendingUnsavedChanges("Unlock and resolve retained edits before restoring.")
        }
        let existing = activePointer
        // Require flushing current vault before switching; refuse to switch if writes failed or edits remain.
        if authState == .unlocked {
            await flushAllDrafts()
            if !drafts.isEmpty || hasUnsavedFailedDraft || !journalDrafts.isEmpty || !libraryDrafts.isEmpty {
                throw BackupError.pendingUnsavedChanges("Resolve, save, or discard pending edits before restoring another vault.")
            }
        }
        let newPointer = try await Task.detached { [vaultManager] in
            try vaultManager.restoreIntoNewVault(
                backupURL: backupURL,
                passphrase: passphrase,
                existingPointer: existing
            )
        }.value

        notificationService.removeAllPending()
        if authState == .unlocked {
            await lock(message: "Backup restored. Unlock your restored vault to continue.")
        } else {
            activePointer = newPointer
            authState = .locked
            lockMessage = "Backup restored. Unlock your restored vault to continue."
        }
        activePointer = newPointer
        infoMessage = "Backup restored into a new encrypted vault. Your previous vault is kept for rollback until you remove it in Settings."
    }

    func rollbackToPreviousVault() async {
        guard !isLockTeardownInProgress, !hasAnyRetainedUnsavedDrafts else {
            errorMessage = "Unlock and resolve retained edits before rolling back."
            return
        }
        do {
            if authState == .unlocked {
                await flushAllDrafts()
                if !drafts.isEmpty || hasUnsavedFailedDraft || !journalDrafts.isEmpty || !libraryDrafts.isEmpty {
                    errorMessage = "Resolve, save, or discard unsaved edits before rolling back to the previous vault."
                    return
                }
                await lock()
            }
            let rolled = try vaultManager.rollbackToPreviousVault()
            activePointer = rolled
            authState = .locked
            lockMessage = "Rolled back to the previous vault. Unlock to open it."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func discardRollbackVault() async {
        do {
            let cleaned = try vaultManager.discardRollbackVault()
            activePointer = cleaned
            infoMessage = "Previous rollback vault removed."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Navigation Helpers

    func openQuickFindResult(_ result: QuickFindResult) {
        showQuickFind = false
        switch result.kind {
        case .goal:
            selectedGoalID = result.entityID
            selectedSection = .goals
        case .task:
            if let task = tasks.first(where: { $0.id == result.entityID }) {
                editingTask = task
            }
        case .entry:
            selectedJournalEntryID = result.entityID
            selectedSection = .journal
        case .libraryNote:
            selectedLibraryNoteID = result.entityID
            selectedSection = .library
        case .linkedFile:
            if let file = linkedFiles.first(where: { $0.id == result.entityID }) {
                openLinkedFile(file)
            }
        }
    }

    func openLibraryNote(_ id: UUID) {
        selectedLibraryNoteID = id
        selectedSection = .library
    }

    func requestNewLibraryNote(goalID: UUID? = nil, source: Entry? = nil) {
        referenceSource = source
        preselectedLibraryGoalID = goalID
        showNewLibraryNoteSheet = true
    }

    func openGoal(_ goalID: UUID) {
        selectedGoalID = goalID
        selectedSection = .goals
    }

    func openJournalEntry(_ entryID: UUID) {
        selectedJournalEntryID = entryID
        selectedSection = .journal
    }

    func requestNewTask(title: String? = nil, goalID: UUID? = nil, plannedDay: LocalDay? = nil, startMinutes: Int? = nil) {
        preselectedTaskTitle = title
        preselectedTaskGoalID = goalID
        preselectedTaskDate = plannedDay ?? selectedDay
        preselectedTaskStartMinutes = startMinutes
        showNewTaskSheet = true
    }

    func requestNewNote(goalID: UUID? = nil) {
        preselectedNoteGoalID = goalID
        showNewNoteSheet = true
    }

    var activeBackupReminderNeeded: Bool {
        guard preferences.showBackupReminderBanner else { return false }
        guard let last = preferences.lastSuccessfulExportAt else {
            return !goals.isEmpty || !entries.isEmpty || !tasks.isEmpty
        }
        return calendar.daysBetween(calendar.localDay(from: last), and: todayDay) >= 7
    }
}
