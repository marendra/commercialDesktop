import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var confirmDiscardRollback = false
    @State private var launchStatus: LaunchAtLoginStatus = LaunchAtLoginService.currentStatus
    @State private var launchError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Settings")
                    .font(.title.weight(.semibold))

                remindersSection
                securitySection
                backupSection
                storageInfoSection
            }
            .padding(28)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var remindersSection: some View {
        GroupBox("Local Reminders (Asia/Jakarta)") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Morning planning reminder (suggested 05:00)", isOn: Binding(
                    get: { store.preferences.morningReminderEnabled },
                    set: { val in
                        var p = store.preferences; p.morningReminderEnabled = val
                        Task { await store.savePreferences(p) }
                    }
                ))
                if store.preferences.morningReminderEnabled {
                    timePicker(label: "Morning time", minutes: Binding(
                        get: { store.preferences.morningReminderMinutes },
                        set: { val in
                            var p = store.preferences; p.morningReminderMinutes = val
                            Task { await store.savePreferences(p) }
                        }
                    ))
                }

                Divider()

                Toggle("Weekly review reminder (Sunday, suggested 19:00)", isOn: Binding(
                    get: { store.preferences.weeklyReviewReminderEnabled },
                    set: { val in
                        var p = store.preferences; p.weeklyReviewReminderEnabled = val
                        Task { await store.savePreferences(p) }
                    }
                ))
                if store.preferences.weeklyReviewReminderEnabled {
                    timePicker(label: "Sunday time", minutes: Binding(
                        get: { store.preferences.weeklyReviewReminderMinutes },
                        set: { val in
                            var p = store.preferences; p.weeklyReviewReminderMinutes = val
                            Task { await store.savePreferences(p) }
                        }
                    ))
                }

                Text("Notifications use generic text only ('Morning planning is ready.') and never expose private details on the lock screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if store.notificationPermission == .denied && (store.preferences.morningReminderEnabled || store.preferences.weeklyReviewReminderEnabled) {
                    StatusPill(text: "Notification permission denied in System Settings", color: .orange)
                }
            }
            .padding(8)
        }
    }

    private var securitySection: some View {
        GroupBox("Lock & Security") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Auto-lock after inactivity", selection: Binding(
                    get: { store.preferences.idleLockMinutes },
                    set: { val in
                        var p = store.preferences; p.idleLockMinutes = val
                        Task { await store.savePreferences(p) }
                    }
                )) {
                    Text("1 minute").tag(1)
                    Text("5 minutes").tag(5)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                }
                .pickerStyle(.segmented)

                Text("Arah also locks immediately on manual lock (⌘L), sleep, screen lock, and user session switch.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    Task { await store.lock() }
                } label: {
                    Label("Lock Now (⌘L)", systemImage: "lock")
                }

                Divider()

                Toggle("Launch Arah at login (menu bar companion)", isOn: Binding(
                    get: { launchStatus == .enabled },
                    set: { enabled in
                        launchError = nil
                        do {
                            launchStatus = try LaunchAtLoginService.setEnabled(enabled)
                        } catch {
                            launchError = error.localizedDescription
                            launchStatus = LaunchAtLoginService.currentStatus
                        }
                    }
                ))
                Text("Status: \(launchStatus.label). For reliable Login Items registration, copy signed Arah.app to /Applications before enabling.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let launchError {
                    Text(launchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(8)
        }
    }

    private var backupSection: some View {
        GroupBox("Portable Encrypted Backup") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Last successful export:")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let last = store.preferences.lastSuccessfulExportAt {
                        Text(store.calendar.formatInstantShort(last))
                            .font(.callout.monospacedDigit())
                    } else {
                        Text("Never exported")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        store.showExportBackupSheet = true
                    } label: {
                        Label("Export Encrypted Backup…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        store.showRestoreBackupSheet = true
                    } label: {
                        Label("Restore from Backup…", systemImage: "arrow.counterclockwise")
                    }
                }

                if store.activePointer?.previousVaultID != nil {
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rollback Vault Available")
                                .font(.caption.weight(.semibold))
                            Text("Your previous vault is retained until you discard it.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Roll Back") {
                            Task { await store.rollbackToPreviousVault() }
                        }
                        .controlSize(.small)
                        Button("Discard Previous", role: .destructive) {
                            confirmDiscardRollback = true
                        }
                        .controlSize(.small)
                    }
                }

                Text("Backups use a separate passphrase independent of your Mac login. Losing both your local Keychain key and a usable backup makes data unrecoverable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
        }
        .alert("Discard Previous Rollback Vault?", isPresented: $confirmDiscardRollback) {
            Button("Cancel", role: .cancel) {}
            Button("Discard Permanently", role: .destructive) {
                Task { await store.discardRollbackVault() }
            }
        } message: {
            Text("This deletes the previous vault directory and its Keychain key permanently.")
        }
    }

    private var storageInfoSection: some View {
        GroupBox("Vault Details") {
            VStack(alignment: .leading, spacing: 6) {
                if let ptr = store.activePointer {
                    LabeledContent("Vault ID", value: String(ptr.activeVaultID.prefix(12)) + "…")
                    LabeledContent("Database", value: store.vaultManager.vaultFileURL(for: ptr.activeVaultID).path)
                }
                LabeledContent("Planning Time Zone", value: PlanningCalendar.timeZoneIdentifier)
                LabeledContent("Encryption", value: "SQLCipher 4 (AES-256-CBC + HMAC-SHA512)")
            }
            .font(.caption)
            .textSelection(.enabled)
            .padding(8)
        }
    }

    private func timePicker(label: String, minutes: Binding<Int>) -> some View {
        HStack {
            Text(label).font(.callout)
            Spacer()
            Picker("Hour", selection: Binding(
                get: { minutes.wrappedValue / 60 },
                set: { h in minutes.wrappedValue = h * 60 + (minutes.wrappedValue % 60) }
            )) {
                ForEach(0..<24, id: \.self) { h in
                    Text(String(format: "%02d", h)).tag(h)
                }
            }
            .labelsHidden().frame(width: 60)
            Text(":")
            Picker("Minute", selection: Binding(
                get: { (minutes.wrappedValue % 60) / 5 * 5 },
                set: { m in minutes.wrappedValue = (minutes.wrappedValue / 60) * 60 + m }
            )) {
                ForEach(stride(from: 0, to: 60, by: 5).map { $0 }, id: \.self) { m in
                    Text(String(format: "%02d", m)).tag(m)
                }
            }
            .labelsHidden().frame(width: 60)
        }
    }
}
