import SwiftUI
import UniformTypeIdentifiers

struct SaveStatusBadge: View {
    let status: SaveStatus
    var onRetry: (() -> Void)?

    var body: some View {
        HStack(spacing: 5) {
            switch status {
            case .saved:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.teal)
                Text("Saved")
                    .foregroundStyle(.secondary)
            case .unsaved:
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(.orange)
                Text("Unsaved changes")
                    .foregroundStyle(.orange)
            case .saving:
                ProgressView()
                    .controlSize(.mini)
                Text("Saving…")
                    .foregroundStyle(.secondary)
            case .failed(let msg):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(msg)
                    .foregroundStyle(.red)
                    .lineLimit(1)
                if let onRetry {
                    Button("Retry", action: onRetry)
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.semibold))
                }
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Save status: \(status.label)")
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct GoalChipBar: View {
    let selectedIDs: [UUID]
    let allGoals: [Goal]
    var onToggle: (UUID) -> Void

    private var availableGoals: [Goal] {
        allGoals.filter { !$0.isArchived && $0.state != .completed }
            .sorted { ($0.level.rank, $0.title) < ($1.level.rank, $1.title) }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(selectedIDs, id: \.self) { id in
                if let goal = allGoals.first(where: { $0.id == id }) {
                    HStack(spacing: 4) {
                        Text(goal.title)
                            .lineLimit(1)
                        Button {
                            onToggle(id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Unlink \(goal.title)")
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
            }

            Menu {
                if availableGoals.isEmpty {
                    Text("No active goals yet")
                } else {
                    ForEach(availableGoals) { goal in
                        let isLinked = selectedIDs.contains(goal.id)
                        Button {
                            onToggle(goal.id)
                        } label: {
                            Label("\(goal.level.displayName): \(goal.title)", systemImage: isLinked ? "checkmark" : "plus")
                        }
                    }
                }
            } label: {
                Label("Link goal", systemImage: "plus.circle")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}

/// Reusable linked local / OneDrive files section with drag-and-drop,
/// NSOpenPanel attach, Open, Reveal in Finder, Relink, and Unlink.
struct LinkedFilesSection: View {
    @Environment(AppStore.self) private var store
    let targetType: LinkedFileTargetType
    let targetID: UUID
    @State private var isDropTargeted = false

    private var files: [LinkedFile] {
        store.files(for: targetType, targetID: targetID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Linked Files", systemImage: "paperclip")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    store.pickAndAttachFile(to: targetType, targetID: targetID)
                } label: {
                    Label("Link File", systemImage: "plus")
                }
                .controlSize(.small)
            }

            if files.isEmpty {
                Text("Drop local or OneDrive files here, or click Link File. Files stay in place and are never copied into the vault.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                            .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
                    )
            } else {
                VStack(spacing: 6) {
                    ForEach(files) { file in
                        LinkedFileRow(file: file)
                    }
                }
                .padding(isDropTargeted ? 6 : 0)
                .background(
                    isDropTargeted
                        ? RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 1.5)
                        : nil
                )
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil)
                else { return }
                Task { @MainActor in
                    await store.attachFile(url: url, to: targetType, targetID: targetID)
                }
            }
        }
        return accepted
    }
}

private struct LinkedFileRow: View {
    @Environment(AppStore.self) private var store
    let file: LinkedFile
    @State private var status: LinkedFileStatus?

    private var isMissing: Bool {
        if case .missing = status { return true }
        return false
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: isMissing ? "exclamationmark.triangle.fill" : "doc")
                .foregroundStyle(isMissing ? Color.orange : Color.accentColor)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(file.displayName)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    if isMissing {
                        StatusPill(text: "Missing on this Mac — Relink", color: .orange)
                    }
                }
                Text(file.lastKnownPath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if isMissing {
                Button("Relink") {
                    store.relinkFile(file)
                }
                .controlSize(.small)
            } else {
                Button("Open") {
                    store.openLinkedFile(file)
                }
                .controlSize(.small)
                Button("Reveal") {
                    store.revealLinkedFile(file)
                }
                .controlSize(.small)
                .help("Reveal in Finder")
            }

            Menu {
                Button("Relink…") { store.relinkFile(file) }
                Divider()
                Button("Unlink (keep file on disk)", role: .destructive) {
                    Task { await store.unlinkFile(file) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .task(id: file.id) {
            status = store.linkedFileStatus(file)
        }
    }
}
