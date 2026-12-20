import SwiftUI

enum LibraryCategoryPresets {
    static let defaults = ["Client GSA", "Playbook", "Contract", "Pricing", "Reference", "General"]
}

struct LibraryView: View {
    @Environment(AppStore.self) private var store
    @State private var searchText = ""
    @State private var selectedCategory = "All"

    @State private var editTitle = ""
    @State private var editCategory = "Client GSA"
    @State private var editBody = ""
    @State private var editPinned = false
    @State private var editGoalIDs: [UUID] = []
    @State private var confirmDelete = false
    @State private var loadedNoteID: UUID?
    @State private var localSaveStatus: SaveStatus = .saved
    @State private var isDirty = false
    @State private var pendingSelectionID: UUID?
    @State private var showDiscardAlert = false

    private var allCategories: [String] {
        let existing = Set(store.libraryNotes.map(\.category))
        return ["All"] + existing.sorted()
    }

    private var filteredNotes: [LibraryNote] {
        store.libraryNotes.filter { note in
            if selectedCategory != "All" && note.category != selectedCategory { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return note.title.localizedCaseInsensitiveContains(q) ||
                    note.category.localizedCaseInsensitiveContains(q) ||
                    note.body.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    private var selectedNote: LibraryNote? {
        store.libraryNotes.first { $0.id == store.selectedLibraryNoteID }
    }

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 270, idealWidth: 320, maxWidth: 420)
            editorPane
                .frame(minWidth: 400)
        }
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    TextField("Search library (GSA, client, playbook)…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        store.requestNewLibraryNote()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New library note")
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
                    Text("No library notes yet")
                        .font(.subheadline.weight(.medium))
                    Text("Keep persistent notes like client GSAs, contracts, pricing, and SOPs accessible from every year's goals.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Add Library Note") {
                        store.requestNewLibraryNote()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredNotes, selection: Bindable(store).selectedLibraryNoteID) { note in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            if note.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.teal)
                            }
                            Text(note.title)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                        }
                        HStack {
                            StatusPill(text: note.category, color: .teal)
                            Spacer()
                            if !note.goalIDs.isEmpty {
                                Text("\(note.goalIDs.count) goal\(note.goalIDs.count == 1 ? "" : "s")")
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
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        TextField("Title", text: $editTitle)
                            .font(.title2.weight(.semibold))
                            .textFieldStyle(.plain)
                            .onChange(of: editTitle) { _, _ in
                                if loadedNoteID == note.id && editTitle != note.title { isDirty = true }
                            }
                        Toggle(isOn: $editPinned) {
                            Label("Pin", systemImage: editPinned ? "pin.fill" : "pin")
                        }
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .onChange(of: editPinned) { _, _ in
                            if loadedNoteID == note.id && editPinned != note.isPinned { isDirty = true }
                        }
                    }

                    HStack(spacing: 12) {
                        Text("Category:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Category (e.g. Client GSA)", text: $editCategory)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .onChange(of: editCategory) { _, _ in
                                if loadedNoteID == note.id && editCategory != note.category { isDirty = true }
                            }
                        Menu("Presets") {
                            ForEach(LibraryCategoryPresets.defaults, id: \.self) { preset in
                                Button(preset) {
                                    editCategory = preset
                                    isDirty = true
                                }
                            }
                        }
                        .controlSize(.small)
                        Spacer()
                        Text("Updated \(store.calendar.formatInstantShort(note.updatedAt))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    TextEditor(text: $editBody)
                        .font(.body)
                        .frame(minHeight: 240)
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))
                        .onChange(of: editBody) { _, _ in
                            if loadedNoteID == note.id && editBody != note.body { isDirty = true }
                        }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Linked Goals (accessible across every year)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        AllYearsGoalChipBar(selectedIDs: editGoalIDs, allGoals: store.goals) { toggled in
                            if let idx = editGoalIDs.firstIndex(of: toggled) {
                                editGoalIDs.remove(at: idx)
                            } else {
                                editGoalIDs.append(toggled)
                            }
                            isDirty = true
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

                    if case .failed(let message) = localSaveStatus {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text("Save failed: \(message). Your text and linked goals are still intact.")
                                .font(.caption)
                                .foregroundStyle(.red)
                            Spacer()
                            Button("Retry") { saveCurrent(note) }
                                .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    HStack {
                        Button("Delete Note", role: .destructive) {
                            confirmDelete = true
                        }
                        SaveStatusBadge(status: localSaveStatus) {
                            saveCurrent(note)
                        }
                        Spacer()
                        Button("Save Note") {
                            saveCurrent(note)
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Divider()
                    LinkedFilesSection(targetType: .libraryNote, targetID: note.id)
                }
                .padding(24)
            }
            .onAppear { sync(note) }
            .onChange(of: note.id) { oldID, newID in
                guard oldID != newID else { return }
                if isDirty && loadedNoteID == oldID {
                    pendingSelectionID = newID
                    store.selectedLibraryNoteID = oldID
                    showDiscardAlert = true
                } else {
                    sync(note)
                }
            }
            .alert("Unsaved Changes", isPresented: $showDiscardAlert) {
                Button("Keep Editing", role: .cancel) {
                    pendingSelectionID = nil
                }
                Button("Discard Changes", role: .destructive) {
                    if let target = pendingSelectionID,
                       let next = store.libraryNotes.first(where: { $0.id == target }) {
                        pendingSelectionID = nil
                        isDirty = false
                        store.selectedLibraryNoteID = target
                        sync(next)
                    }
                }
            } message: {
                Text("You have unsaved edits in this Library note. Discard them to switch notes?")
            }
            .alert("Delete Library Note?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    Task { await store.deleteLibraryNote(id: note.id) }
                }
            } message: {
                Text("This removes the note and its links from Arah. External files on disk or OneDrive are never deleted.")
            }
        } else {
            ContentUnavailableView(
                "Select a Library Note",
                systemImage: "books.vertical",
                description: Text("Reference notes stay accessible across every year's goals — great for client GSAs, contracts, pricing, and playbooks.")
            )
        }
    }

    private func saveCurrent(_ note: LibraryNote) {
        var updated = note
        updated.title = editTitle
        updated.category = editCategory
        updated.body = editBody
        updated.isPinned = editPinned
        updated.goalIDs = editGoalIDs
        localSaveStatus = .saving
        Task {
            do {
                try await store.saveLibraryNote(updated)
                isDirty = false
                localSaveStatus = .saved
            } catch {
                localSaveStatus = .failed(error.localizedDescription)
            }
        }
    }

    private func sync(_ note: LibraryNote) {
        loadedNoteID = note.id
        editTitle = note.title
        editCategory = note.category
        editBody = note.body
        editPinned = note.isPinned
        editGoalIDs = note.goalIDs
        isDirty = false
        localSaveStatus = .saved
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Library Note")
                .font(.title3.weight(.semibold))
            Text("Stored in your encrypted Library and reusable across goals of every year (e.g., client GSA, contract summary, pricing).")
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
                Button("Save to Library") {
                    let now = store.clock.now
                    let note = LibraryNote(
                        id: UUID(), title: title, category: category,
                        body: bodyText, isPinned: isPinned, goalIDs: goalIDs,
                        createdAt: now, updatedAt: now
                    )
                    Task {
                        do {
                            try await store.saveLibraryNote(note)
                            store.preselectedLibraryGoalID = nil
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            if let pre = store.preselectedLibraryGoalID {
                goalIDs = [pre]
            }
        }
    }
}
