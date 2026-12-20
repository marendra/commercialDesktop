import SwiftUI

struct JournalView: View {
    @Environment(AppStore.self) private var store
    @State private var searchText = ""
    @State private var typeFilter: EntryType? = nil
    @State private var goalFilter: UUID? = nil
    @State private var filterByDate = false
    @State private var pickedDate = Date()
    @State private var editingBody = ""
    @State private var editingGoalIDs: [UUID] = []
    @State private var loadedEntryID: UUID?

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

    var body: some View {
        HSplitView {
            listPane
                .frame(minWidth: 280, idealWidth: 330, maxWidth: 440)
            editorPane
                .frame(minWidth: 380)
        }
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    TextField("Search entries…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        store.requestNewNote()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("Add note")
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
                    description: Text("Write in Today or click Add Note (⇧⌘N).")
                )
            } else {
                List(filteredEntries, selection: Bindable(store).selectedJournalEntryID) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Label(entry.type.displayName, systemImage: entry.type.systemImage)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.teal)
                            Spacer()
                            Text(entry.localDay.stringValue)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.body.isEmpty ? "(Empty)" : entry.body)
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

                    TextEditor(text: $editingBody)
                        .font(.body)
                        .frame(minHeight: 220)
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Linked Goals").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        GoalChipBar(selectedIDs: editingGoalIDs, allGoals: store.goals) { toggled in
                            if let idx = editingGoalIDs.firstIndex(of: toggled) {
                                editingGoalIDs.remove(at: idx)
                            } else {
                                editingGoalIDs.append(toggled)
                            }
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

                    HStack {
                        Spacer()
                        Button("Save Changes") {
                            var updated = entry
                            updated.body = editingBody
                            updated.goalIDs = editingGoalIDs
                            Task { try? await store.saveFreeformEntry(updated) }
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Divider()
                    LinkedFilesSection(targetType: .entry, targetID: entry.id)
                }
                .padding(24)
            }
            .onAppear { syncEditor(entry) }
            .onChange(of: entry.id) { _, _ in syncEditor(entry) }
        } else {
            ContentUnavailableView(
                "Select an Entry",
                systemImage: "text.page",
                description: Text("Choose a morning reflection, note, or review entry from the list.")
            )
        }
    }

    private func syncEditor(_ entry: Entry) {
        loadedEntryID = entry.id
        editingBody = entry.body
        editingGoalIDs = entry.goalIDs
    }
}
