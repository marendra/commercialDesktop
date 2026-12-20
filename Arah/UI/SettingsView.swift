import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var confirmDiscardRollback = false
    @State private var launchStatus: LaunchAtLoginStatus = LaunchAtLoginService.currentStatus
    @State private var launchError: String?
    @State private var showAutoBackupSetupSheet = false
    @State private var pendingFolderBookmark: Data?
    @State private var pendingFolderPath: String?
    @State private var isChangingAutoBackupPassphrase = false
    @State private var autoBackupPass1 = ""
    @State private var autoBackupPass2 = ""
    @State private var autoBackupSheetError: String?
    @State private var confirmDisableAutoBackup = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Settings")
                    .font(.title.weight(.semibold))

                remindersSection
                securitySection
                autoBackupSection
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

    private var autoBackupSection: some View {
        GroupBox("Automatic Encrypted Backup (Cloud Folder Ready)") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.autoBackupConfig.isEnabled ? "Enabled" : "Off")
                            .font(.callout.weight(.semibold))
                        Text("Writes a verified .muhasabahbackup to your chosen folder (e.g., iCloud Drive or OneDrive) only when data changed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    autoBackupStatusPill
                }

                if store.autoBackupConfig.isEnabled {
                    Divider()

                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .foregroundStyle(.teal)
                        Text(store.autoBackupConfig.folderDisplayPath ?? "No folder selected")
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Change Folder…") { pickAutoBackupFolder(replacingExisting: true) }
                            .controlSize(.small)
                        if let path = store.autoBackupConfig.folderDisplayPath {
                            Button("Reveal") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            }
                            .controlSize(.small)
                        }
                    }

                    HStack(spacing: 16) {
                        Picker("Interval", selection: Binding(
                            get: { store.autoBackupConfig.intervalMinutes },
                            set: { minutes in
                                try? store.updateAutoBackupSchedule(intervalMinutes: minutes, retentionCount: store.autoBackupConfig.retentionCount)
                            }
                        )) {
                            Text("15 min").tag(15)
                            Text("30 min").tag(30)
                            Text("60 min").tag(60)
                        }
                        .frame(maxWidth: 180)

                        Picker("Keep last", selection: Binding(
                            get: { store.autoBackupConfig.retentionCount },
                            set: { keep in
                                try? store.updateAutoBackupSchedule(intervalMinutes: store.autoBackupConfig.intervalMinutes, retentionCount: keep)
                            }
                        )) {
                            Text("5 copies").tag(5)
                            Text("10 copies").tag(10)
                            Text("20 copies").tag(20)
                        }
                        .frame(maxWidth: 180)

                        Spacer()
                    }

                    HStack {
                        Text("Last auto-backup:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let last = store.autoBackupConfig.lastAutoBackupAt {
                            Text(store.calendar.formatInstantShort(last))
                                .font(.caption.monospacedDigit())
                        } else {
                            Text("Not yet run")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                    }

                    if let err = store.autoBackupErrorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    HStack(spacing: 10) {
                        Button {
                            Task { _ = await store.performAutoBackupNow(onlyIfChanged: false) }
                        } label: {
                            if store.isAutoBackingUp {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Back Up Now", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!store.canRunAutoBackupNow)

                        Button(store.autoBackupPassphrase == nil ? "Enter Passphrase…" : "Change Passphrase…") {
                            isChangingAutoBackupPassphrase = true
                            autoBackupPass1 = ""
                            autoBackupPass2 = ""
                            autoBackupSheetError = nil
                            showAutoBackupSetupSheet = true
                        }

                        Spacer()

                        Button("Turn Off", role: .destructive) {
                            confirmDisableAutoBackup = true
                        }
                    }

                    Text("The backup passphrase is stored separately in your local Keychain (not synced to iCloud). Keep a copy in Apple Passwords or 1Password for restoring on a new Mac.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        pickAutoBackupFolder(replacingExisting: false)
                    } label: {
                        Label("Set Up Automatic Backup…", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(8)
        }
        .sheet(isPresented: $showAutoBackupSetupSheet) {
            autoBackupPassphraseSheet
        }
        .confirmationDialog(
            "Turn off automatic backup?",
            isPresented: $confirmDisableAutoBackup,
            titleVisibility: .visible
        ) {
            Button("Turn Off", role: .destructive) {
                try? store.disableAutoBackup()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes the saved backup passphrase from this Mac's Keychain. Existing .muhasabahbackup files stay untouched.")
        }
    }

    @ViewBuilder
    private var autoBackupStatusPill: some View {
        switch store.autoBackupStatus {
        case .disabled:
            StatusPill(text: "Off", color: .secondary)
        case .needsPassphrase:
            StatusPill(text: "Needs passphrase", color: .orange)
        case .folderMissing:
            StatusPill(text: "Folder missing", color: .red)
        case .backingUp:
            StatusPill(text: "Backing up…", color: .teal)
        case .upToDate:
            StatusPill(text: "Up to date", color: .teal)
        case .pendingChanges:
            StatusPill(text: "Pending changes", color: .orange)
        case .failed:
            StatusPill(text: "Failed", color: .red)
        }
    }

    private func pickAutoBackupFolder(replacingExisting: Bool) {
        do {
            guard let chosen = try store.chooseAutoBackupFolder() else { return }
            if replacingExisting && store.autoBackupConfig.isEnabled {
                try store.updateAutoBackupFolder(bookmark: chosen.bookmark, displayPath: chosen.displayPath)
            } else {
                pendingFolderBookmark = chosen.bookmark
                pendingFolderPath = chosen.displayPath
                isChangingAutoBackupPassphrase = false
                autoBackupPass1 = ""
                autoBackupPass2 = ""
                autoBackupSheetError = nil
                showAutoBackupSetupSheet = true
            }
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }

    private var autoBackupPassphraseSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isChangingAutoBackupPassphrase ? "Backup Passphrase" : "Set Up Automatic Backup")
                .font(.headline)

            if !isChangingAutoBackupPassphrase, let path = pendingFolderPath {
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(.teal)
                    Text(path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                }
            }

            Text("Choose a strong passphrase (12+ characters, spaces and Unicode supported). Arah stores it in this Mac's local Keychain so scheduled backups run quietly. Save a copy in Apple Passwords or 1Password — losing it makes backups unreadable on a new Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)

            SecureField("Backup passphrase (min 12 characters)", text: $autoBackupPass1)
                .textFieldStyle(.roundedBorder)
            SecureField("Confirm backup passphrase", text: $autoBackupPass2)
                .textFieldStyle(.roundedBorder)

            if let err = autoBackupSheetError {
                Text(err).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    showAutoBackupSetupSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button(isChangingAutoBackupPassphrase ? "Save Passphrase" : "Enable Auto-Backup") {
                    do {
                        if isChangingAutoBackupPassphrase {
                            try store.updateAutoBackupPassphrase(autoBackupPass1, confirm: autoBackupPass2)
                        } else if let bm = pendingFolderBookmark, let path = pendingFolderPath {
                            try store.configureAutoBackup(
                                folderBookmark: bm,
                                folderDisplayPath: path,
                                passphrase: autoBackupPass1,
                                confirmPassphrase: autoBackupPass2
                            )
                        }
                        autoBackupPass1 = ""
                        autoBackupPass2 = ""
                        showAutoBackupSetupSheet = false
                    } catch {
                        autoBackupSheetError = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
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
