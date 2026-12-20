import AppKit
import SwiftUI

/// Privacy-safe macOS Menu Bar companion showing nearest goals and top 5 urgent tasks
/// strictly when the vault is unlocked. Shows zero private details while locked.
struct ArahMenuBarView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    private var nearestGoals: [Goal] {
        store.goals
            .filter { !$0.isArchived && $0.state == .active }
            .sorted {
                let d1 = $0.periodEnd ?? LocalDay(year: 9999, month: 12, day: 31)
                let d2 = $1.periodEnd ?? LocalDay(year: 9999, month: 12, day: 31)
                if d1 != d2 { return d1 < d2 }
                return $0.level.rank > $1.level.rank
            }
            .prefix(5)
            .map { $0 }
    }

    private var urgentTasks: [TaskItem] {
        store.urgentTasks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.authState != .unlocked {
                lockedContent
            } else {
                unlockedContent
            }
        }
        .padding(12)
        .frame(width: 300)
    }

    private var lockedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.teal)
                Text("Arah is Locked")
                    .font(.headline)
            }
            Text("Unlock with Touch ID or your Mac password to view your nearest goals and urgent tasks.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            HStack {
                Button("Open & Unlock Arah") {
                    bringMainWindowFront()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .controlSize(.small)
            }
        }
    }

    private var unlockedContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Arah", systemImage: "safari")
                    .font(.headline)
                    .foregroundStyle(.teal)
                Spacer()
                Text(store.calendar.formatDisplay(store.todayDay, style: .shortWeekday))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack(spacing: 6) {
                Button {
                    bringMainWindowFront()
                    store.routeShortcut(.reflection)
                } label: {
                    Label("Voice Reflection", systemImage: "mic")
                }
                .controlSize(.small)

                Button {
                    bringMainWindowFront()
                    store.routeShortcut(.ask)
                } label: {
                    Label("Ask Arah", systemImage: "sparkles")
                }
                .controlSize(.small)
            }

            // Nearest Active Goals
            VStack(alignment: .leading, spacing: 6) {
                Text("Nearest Goals")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if nearestGoals.isEmpty {
                    Text("No active goals yet.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(nearestGoals) { goal in
                        let snap = store.progressSnapshots[goal.id]
                        Button {
                            store.openGoal(goal.id)
                            bringMainWindowFront()
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(goal.title)
                                        .font(.callout)
                                        .lineLimit(1)
                                    Text("\(goal.level.displayName) · \(goal.periodLabel)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(snap?.displayText ?? "0%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.teal)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            // Top 5 Urgent Tasks Near Target
            VStack(alignment: .leading, spacing: 6) {
                Text("Urgent Tasks (Top 5)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if urgentTasks.isEmpty {
                    Text("All caught up.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(urgentTasks) { task in
                        let overdue = SchedulingLogic.isOverdue(task, today: store.todayDay)
                        HStack(spacing: 6) {
                            Button {
                                Task { await store.toggleTaskCompletion(task) }
                            } label: {
                                Image(systemName: "circle")
                                    .font(.caption)
                                    .foregroundStyle(overdue ? .red : .teal)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Complete \(task.title)")

                            Text(task.title)
                                .font(.callout)
                                .lineLimit(1)
                                .onTapGesture {
                                    store.editingTask = task
                                    bringMainWindowFront()
                                }

                            Spacer()

                            if let due = task.dueDay {
                                let diff = store.calendar.daysBetween(store.todayDay, and: due)
                                Text(diff < 0 ? "\(-diff)d late" : (diff == 0 ? "Today" : "+\(diff)d"))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(diff < 0 ? .red : (diff <= 1 ? .orange : .secondary))
                            }
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 6) {
                Button("Dashboard") {
                    store.selectedSection = .dashboard
                    bringMainWindowFront()
                }
                .controlSize(.small)

                Button("Today") {
                    store.selectedDay = store.todayDay
                    store.selectedSection = .today
                    bringMainWindowFront()
                }
                .controlSize(.small)

                Button("New Task") {
                    store.requestNewTask(plannedDay: store.todayDay)
                    bringMainWindowFront()
                }
                .controlSize(.small)

                Button {
                    store.presentVoiceCapture()
                    bringMainWindowFront()
                } label: {
                    Image(systemName: "mic")
                }
                .buttonStyle(.borderless)
                .help("Voice Capture (⌘⇧M)")
                .accessibilityLabel("Voice Capture")

                Spacer()

                Button {
                    Task { await store.lock() }
                } label: {
                    Image(systemName: "lock")
                }
                .buttonStyle(.borderless)
                .help("Lock Arah (⌘L)")
            }
        }
    }

    private func bringMainWindowFront() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
