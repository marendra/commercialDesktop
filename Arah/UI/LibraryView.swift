import SwiftUI

enum LibraryCategoryPresets {
    static let defaults = ["Client GSA", "Playbook", "Contract", "Pricing", "Reference", "General"]
}

struct LibraryView: View {
    @Environment(AppStore.self) private var store
    @State private var searchText = ""
    @State private var selectedCategory = "All"
    @State private var confirmDelete = false
    @State private var pendingSelectionID: UUID?
    @State private var showDiscardAlert = false

    private var allCategories: [String] {
        let existing = Set(store.libraryNotes.map(\.category))
        return ["All"] + existing.sorted()
    }

    private var filteredNotes: [LibraryNote] {
        store.libraryNotes.filter { note in
            let d = store.libraryDraft(for: note)
            if selectedCategory != "All" && d.category != selectedCategory && note.category != selectedCategory { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return d.title.localizedCaseInsensitiveContains(q) ||
                    d.category.localizedCaseInsensitiveContains(q) ||
                    d.body.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    private var selectedNote: LibraryNote? {
        store.libraryNotes.first { $0.id == store.selectedLibraryNoteID }
    }

    /// Intercepts selection changes BEFORE mutating `selectedLibraryNoteID`
    /// so "Keep Editing" never moves selection or reloads persisted text.
    private var selectionBinding: Binding<UUID?> {
        Binding(
            get: { store.selectedLibraryNoteID },
            set: { newID in
                guard newID != store.selectedLibraryNoteID else { return }
                if let currentID = store.selectedLibraryNoteID, store.libraryDrafts[currentID] != nil {
                    pendingSelectionID = newID
                    showDiscardAlert = true
                } else {
                    store.selectedLibraryNoteID = newID
                }
            }
        )
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 270, idealWidth: 320, maxWidth: 420)
            editorPane
                .frame(minWidth: 400)
        }
        .alert("Unsaved Changes", isPresented: $showDiscardAlert) {
            Button("Keep Editing", role: .cancel) {
                pendingSelectionID = nil
            }
            Button("Discard Changes", role: .destructive) {
                if let currentID = store.selectedLibraryNoteID {
                    store.discardLibraryDraft(noteID: currentID)
                }
                let target = pendingSelectionID
                pendingSelectionID = nil
                store.selectedLibraryNoteID = target
            }
        } message: {
            Text("You have unsaved edits in this reference. Discard them to switch references?")
        }
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Knowledge Base").font(.headline)
                Text("Keep agreements, pricing and playbooks for reuse across years.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("Search references (GSA, client, playbook)…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        store.requestNewLibraryNote()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New reference")
                }
                HStack {
                    Picker("Category", selection: $selectedCategory) {
                        ForEach(allCategories, id: \.self) { cat in
                            Text(cat).tag(cat)
                        }
                    }
                    .labelsHidden()
                    Spacer()
                    Text("\(filteredNotes.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            Divider()

            if filteredNotes.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "books.vertical")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text("No references yet")
                        .font(.subheadline.weight(.medium))
                    Text("Keep persistent notes like client GSAs, contracts, pricing, and SOPs accessible from every year's goals.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("New Reference") {
                        store.requestNewLibraryNote()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredNotes, selection: selectionBinding) { note in
                    let d = store.libraryDraft(for: note)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            if d.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.teal)
                            }
                            Text(d.title)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            if store.libraryDrafts[note.id] != nil {
                                StatusPill(text: "Unsaved", color: .orange)
                            }
                        }
                        HStack {
                            StatusPill(text: d.category, color: .teal)
                            Spacer()
                            if !d.goalIDs.isEmpty {
                                Text("\(d.goalIDs.count) goal\(d.goalIDs.count == 1 ? "" : "s")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(note.id)
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private var editorPane: some View {
        if let note = selectedNote {
            let currentDraft = store.libraryDraft(for: note)
            let status = store.librarySaveStatus(for: note.id)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        TextField("Title", text: Binding(
                            get: { store.libraryDraft(for: note).title },
                            set: { val in
                                let d = store.libraryDraft(for: note)
                                store.updateLibraryDraft(note: note, title: val, category: d.category, body: d.body, isPinned: d.isPinned, goalIDs: d.goalIDs)
                            }
                        ))
                        .font(.title2.weight(.semibold))
                        .textFieldStyle(.plain)

                        Toggle(isOn: Binding(
                            get: { store.libraryDraft(for: note).isPinned },
                            set: { val in
                                let d = store.libraryDraft(for: note)
                                store.updateLibraryDraft(note: note, title: d.title, category: d.category, body: d.body, isPinned: val, goalIDs: d.goalIDs)
                            }
                        )) {
                            Label("Pin", systemImage: currentDraft.isPinned ? "pin.fill" : "pin")
                        }
                        .toggleStyle(.button)
                        .controlSize(.small)
                    }

                    HStack(spacing: 12) {
                        Text("Category:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Category (e.g. Client GSA)", text: Binding(
                            get: { store.libraryDraft(for: note).category },
                            set: { val in
                                let d = store.libraryDraft(for: note)
                                store.updateLibraryDraft(note: note, title: d.title, category: val, body: d.body, isPinned: d.isPinned, goalIDs: d.goalIDs)
                            }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)

                        Menu("Presets") {
                            ForEach(LibraryCategoryPresets.defaults, id: \.self) { preset in
                                Button(preset) {
                                    let d = store.libraryDraft(for: note)
                                    store.updateLibraryDraft(note: note, title: d.title, category: preset, body: d.body, isPinned: d.isPinned, goalIDs: d.goalIDs)
                                }
                            }
                        }
                        .controlSize(.small)
                        Spacer()
                        Text("Updated \(store.calendar.formatInstantShort(note.updatedAt))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    TextEditor(text: Binding(
                        get: { store.libraryDraft(for: note).body },
                        set: { val in
                            let d = store.libraryDraft(for: note)
                            store.updateLibraryDraft(note: note, title: d.title, category: d.category, body: val, isPinned: d.isPinned, goalIDs: d.goalIDs)
                        }
                    ))
                    .font(.body)
                    .frame(minHeight: 240)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Linked Goals (accessible across every year)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        AllYearsGoalChipBar(selectedIDs: currentDraft.goalIDs, allGoals: store.goals) { toggled in
                            var next = currentDraft.goalIDs
                            if let idx = next.firstIndex(of: toggled) {
                                next.remove(at: idx)
                            } else {
                                next.append(toggled)
                            }
                            store.updateLibraryDraft(note: note, title: currentDraft.title, category: currentDraft.category, body: currentDraft.body, isPinned: currentDraft.isPinned, goalIDs: next)
                        }
                        if !note.goalIDs.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(note.goalIDs, id: \.self) { gid in
                                    if let g = store.goals.first(where: { $0.id == gid }) {
                                        Button("Open \(g.periodLabel) · \(g.title) →") {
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
                                Task { await store.saveLibraryDraft(for: note) }
                            }
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    HStack {
                        Button("Delete Reference", role: .destructive) {
                            confirmDelete = true
                        }
                        .disabled(store.savingLibraryIDs.contains(note.id))
                        SaveStatusBadge(status: status) {
                            Task { await store.saveLibraryDraft(for: note) }
                        }
                        Spacer()
                        if store.libraryDrafts[note.id] != nil {
                            Button("Revert") {
                                store.discardLibraryDraft(noteID: note.id)
                            }
                            .disabled(store.savingLibraryIDs.contains(note.id))
                        }
                        Button("Save Reference") {
                            Task { await store.saveLibraryDraft(for: note) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.libraryDrafts[note.id] == nil || store.savingLibraryIDs.contains(note.id))
                    }

                    Divider()
                    let related = store.entries.filter { store.entryReferences[$0.id]?.contains(note.id) == true }
                    if !related.isEmpty {
                        Label("Related Journal Entries", systemImage: "book.pages").font(.headline)
                        ForEach(related) { entry in
                            Button {
                                store.openJournalEntry(entry.id)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text("\(entry.localDay.stringValue) · \(entry.type.displayName)")
                                    Text(store.journalDraft(for: entry).body).lineLimit(2).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.link)
                        }
                        Divider()
                    }
                    LinkedFilesSection(targetType: .libraryNote, targetID: note.id)
                }
                .padding(24)
            }
            .alert("Delete Reference?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    Task { await store.deleteLibraryNote(id: note.id) }
                }
            } message: {
                Text("This removes the reference and its links from Arah. External files on disk or OneDrive are never deleted.")
            }
        } else {
            ContentUnavailableView(
                "Select a Reference",
                systemImage: "books.vertical",
                description: Text("Reference notes stay accessible across every year's goals — great for client GSAs, contracts, pricing, and playbooks.")
            )
        }
    }
}

/// Goal chip picker that includes goals from ALL years (active, completed, or paused)
/// so reference docs like client GSAs can be linked across multiple annual cycles.
struct AllYearsGoalChipBar: View {
    let selectedIDs: [UUID]
    let allGoals: [Goal]
    var onToggle: (UUID) -> Void

    private var availableGoals: [Goal] {
        allGoals.sorted { ($0.periodStart ?? LocalDay(year: 9999, month: 1, day: 1), $0.title) < ($1.periodStart ?? LocalDay(year: 9999, month: 1, day: 1), $1.title) }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(selectedIDs, id: \.self) { id in
                if let goal = allGoals.first(where: { $0.id == id }) {
                    HStack(spacing: 4) {
                        Text("\(goal.periodLabel) · \(goal.title)")
                            .lineLimit(1)
                        Button {
                            onToggle(id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .buttonStyle(.plain)
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
            }

            Menu {
                if availableGoals.isEmpty {
                    Text("No goals yet")
                } else {
                    ForEach(availableGoals) { goal in
                        let isLinked = selectedIDs.contains(goal.id)
                        Button {
                            onToggle(goal.id)
                        } label: {
                            Label("\(goal.periodLabel) · \(goal.title)", systemImage: isLinked ? "checkmark" : "plus")
                        }
                    }
                }
            } label: {
                Label("Link goal (any year)", systemImage: "plus.circle")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}

struct NewLibraryNoteSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var category = "Client GSA"
    @State private var bodyText = ""
    @State private var isPinned = false
    @State private var goalIDs: [UUID] = []
    @State private var errorText: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Reference")
                .font(.title3.weight(.semibold))
            Text(store.referenceSource == nil
                 ? "Save information you’ll reuse across goals and years."
                 : "This creates a separate reference linked to the original journal entry. Future edits stay independent.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.red)
            }

            TextField("Title (e.g. Acme Corp — GSA Notes)", text: $title)
                .textFieldStyle(.roundedBorder)

            HStack {
                TextField("Category", text: $category)
                    .textFieldStyle(.roundedBorder)
                Menu("Presets") {
                    ForEach(LibraryCategoryPresets.defaults, id: \.self) { preset in
                        Button(preset) { category = preset }
                    }
                }
                Toggle("Pin", isOn: $isPinned)
                    .toggleStyle(.checkbox)
            }

            TextEditor(text: $bodyText)
                .font(.body)
                .frame(minHeight: 150)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))

            AllYearsGoalChipBar(selectedIDs: goalIDs, allGoals: store.goals) { id in
                if let idx = goalIDs.firstIndex(of: id) { goalIDs.remove(at: idx) } else { goalIDs.append(id) }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Reference") {
                    saving = true
                    let now = store.clock.now
                    let note = LibraryNote(
                        id: UUID(), title: title, category: category,
                        body: bodyText, isPinned: isPinned, goalIDs: goalIDs,
                        createdAt: now, updatedAt: now
                    )
                    Task {
                        do {
                            try await store.saveLibraryNote(note, sourceEntryID: store.referenceSource?.id)
                            store.preselectedLibraryGoalID = nil
                            dismiss()
                        } catch {
                            saving = false
                            errorText = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .disabled(saving)
        .padding(20)
        .frame(width: 520)
        .onAppear {
            if let source = store.referenceSource {
                let draft = store.journalDraft(for: source)
                title = String(draft.body.split(whereSeparator: \.isNewline).first?.prefix(80) ?? "")
                category = "Reference"
                bodyText = draft.body
                goalIDs = draft.goalIDs
            } else if let pre = store.preselectedLibraryGoalID {
                goalIDs = [pre]
            }
        }
    }
}
