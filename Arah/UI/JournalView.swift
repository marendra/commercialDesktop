import SwiftUI

struct JournalView: View {
    @Environment(AppStore.self) private var store
    @State private var searchText = ""
    @State private var typeFilter: EntryType? = nil
    @State private var goalFilter: UUID? = nil
    @State private var filterByDate = false
    @State private var pickedDate = Date()
    @State private var pendingSelectionID: UUID?
    @State private var showDiscardAlert = false

    private var filteredEntries: [Entry] {
        let targetDay = store.calendar.localDay(from: pickedDate)
        return store.entries.filter { entry in
            if filterByDate && entry.localDay != targetDay { return false }
            if let typeFilter, entry.type != typeFilter { return false }
            if let goalFilter, !entry.goalIDs.contains(goalFilter) { return false }
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return entry.body.localizedCaseInsensitiveContains(searchText)
            }
            return true
        }
    }

    private var selectedEntry: Entry? {
        store.entries.first { $0.id == store.selectedJournalEntryID }
    }

    /// Intercepts selection changes BEFORE mutating `selectedJournalEntryID`
    /// so "Keep Editing" never moves selection or reloads persisted text.
    private var selectionBinding: Binding<UUID?> {
        Binding(
            get: { store.selectedJournalEntryID },
            set: { newID in
                guard newID != store.selectedJournalEntryID else { return }
                if let currentID = store.selectedJournalEntryID, store.journalDrafts[currentID] != nil {
                    pendingSelectionID = newID
                    showDiscardAlert = true
                } else {
                    store.selectedJournalEntryID = newID
                }
            }
        )
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 280, idealWidth: 330, maxWidth: 440)
            editorPane
                .frame(minWidth: 380)
        }
        .alert("Unsaved Changes", isPresented: $showDiscardAlert) {
            Button("Keep Editing", role: .cancel) {
                pendingSelectionID = nil
            }
            Button("Discard Changes", role: .destructive) {
                if let currentID = store.selectedJournalEntryID {
                    store.discardJournalDraft(entryID: currentID)
                }
                let target = pendingSelectionID
                pendingSelectionID = nil
                store.selectedJournalEntryID = target
            }
        } message: {
            Text("You have unsaved edits in this journal entry. Discard them to switch entries?")
        }
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Journal").font(.headline)
                Text("What happened? Record decisions and reflections by date.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("Search journal…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        store.requestNewNote()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New journal entry")
                }

                HStack(spacing: 6) {
                    Picker("Type", selection: $typeFilter) {
                        Text("All Types").tag(EntryType?.none)
                        ForEach(EntryType.allCases, id: \.self) { t in
                            Text(t.displayName).tag(EntryType?.some(t))
                        }
                    }
                    .labelsHidden()

                    Picker("Goal", selection: $goalFilter) {
                        Text("All Goals").tag(UUID?.none)
                        ForEach(store.goals.filter { !$0.isArchived }) { g in
                            Text(g.title).tag(UUID?.some(g.id))
                        }
                    }
                    .labelsHidden()
                }

                HStack {
                    Toggle("Date", isOn: $filterByDate)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    if filterByDate {
                        DatePicker("", selection: $pickedDate, displayedComponents: .date)
                            .labelsHidden()
                    }
                    Spacer()
                    Text("\(filteredEntries.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            Divider()

            if filteredEntries.isEmpty {
                ContentUnavailableView(
                    "No Matching Entries",
                    systemImage: "book.pages",
                    description: Text("Write in Today or click New Journal Entry (⇧⌘N).")
                )
            } else {
                List(filteredEntries, selection: selectionBinding) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Label(entry.type.displayName, systemImage: entry.type.systemImage)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.teal)
                            if store.journalDrafts[entry.id] != nil {
                                StatusPill(text: "Unsaved", color: .orange)
                            }
                            Spacer()
                            Text(entry.localDay.stringValue)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(store.journalDraft(for: entry).body.isEmpty ? "(Empty)" : store.journalDraft(for: entry).body)
                            .font(.callout)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 3)
                    .tag(entry.id)
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private var editorPane: some View {
        if let entry = selectedEntry {
            let currentDraft = store.journalDraft(for: entry)
            let status = store.journalSaveStatus(for: entry.id)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Label(entry.type.displayName, systemImage: entry.type.systemImage)
                            .font(.headline)
                            .foregroundStyle(.teal)
                        Spacer()
                        Text("Planning day: \(entry.localDay.stringValue)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text("Created \(store.calendar.formatInstantShort(entry.createdAt)) · Edited \(store.calendar.formatInstantShort(entry.updatedAt))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    TextEditor(text: Binding(
                        get: { store.journalDraft(for: entry).body },
                        set: { newBody in
                            let goals = store.journalDraft(for: entry).goalIDs
                            store.updateJournalDraft(entry: entry, body: newBody, goalIDs: goals)
                        }
                    ))
                    .font(.body)
                    .frame(minHeight: 220)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Linked Goals").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        GoalChipBar(selectedIDs: currentDraft.goalIDs, allGoals: store.goals) { toggled in
                            var next = currentDraft.goalIDs
                            if let idx = next.firstIndex(of: toggled) {
                                next.remove(at: idx)
                            } else {
                                next.append(toggled)
                            }
                            store.updateJournalDraft(entry: entry, body: currentDraft.body, goalIDs: next)
                        }
                        if !entry.goalIDs.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(entry.goalIDs, id: \.self) { gid in
                                    if let g = store.goals.first(where: { $0.id == gid }) {
                                        Button("Open \(g.title) →") {
                                            store.openGoal(gid)
                                        }
                                        .controlSize(.mini)
                                        .buttonStyle(.link)
                                    }
                                }
                            }
                        }
                    }

                    if case .failed(let message) = status {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text("Save failed: \(message). Your text and linked goals are still intact.")
                                .font(.caption)
                                .foregroundStyle(.red)
                            Spacer()
                            Button("Retry") {
                                Task { await store.saveJournalDraft(for: entry) }
                            }
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    HStack {
                        SaveStatusBadge(status: status) {
                            Task { await store.saveJournalDraft(for: entry) }
                        }
                        Spacer()
                        if store.journalDrafts[entry.id] != nil {
                            Button("Revert") {
                                store.discardJournalDraft(entryID: entry.id)
                            }
                            .disabled(store.savingJournalIDs.contains(entry.id))
                            .controlSize(.regular)
                        }
                        if !entry.type.isFreeformNote {
                            Text("Autosaves with Today or Review").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button("Save Changes") {
                                Task { await store.saveJournalDraft(for: entry) }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.journalDrafts[entry.id] == nil || store.savingJournalIDs.contains(entry.id))
                        }
                    }

                    Divider()
                    references(for: entry)
                    Divider()
                    LinkedFilesSection(targetType: .entry, targetID: entry.id)
                }
                .padding(24)
            }
        } else {
            ContentUnavailableView(
                "Select an Entry",
                systemImage: "text.page",
                description: Text("Choose a morning reflection, note, or review entry from the list.")
            )
        }
    }

    private func references(for entry: Entry) -> some View {
        let links = store.entryReferences[entry.id] ?? []
        let available = store.libraryNotes.filter { !links.contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            Label("Knowledge Base", systemImage: "books.vertical").font(.headline)
            HStack {
                Button("Save as Reference…") { store.requestNewLibraryNote(source: entry) }
                Menu("Link Existing Reference") {
                    ForEach(available) { note in
                        Button(note.title) {
                            Task { await store.setReference(entryID: entry.id, noteID: note.id, linked: true) }
                        }
                    }
                }
                .fixedSize()
                .disabled(available.isEmpty)
            }
            ForEach(store.libraryNotes.filter { links.contains($0.id) }) { note in
                HStack {
                    Button(note.title) { store.openLibraryNote(note.id) }.buttonStyle(.link)
                    Spacer()
                    Button("Unlink") {
                        Task { await store.setReference(entryID: entry.id, noteID: note.id, linked: false) }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}
