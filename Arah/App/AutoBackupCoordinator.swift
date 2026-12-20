import AppKit
import Foundation

extension AppStore {
    var currentVaultContentDigest: String {
        AutoBackupService.computeContentDigest(
            goals: goals,
            tasks: tasks,
            series: series,
            entries: entries,
            libraryNotes: libraryNotes,
            entryReferences: entryReferences,
            linkedFiles: linkedFiles,
            events: events
        )
    }

    var hasUnbackedUpChanges: Bool {
        guard autoBackupConfig.isEnabled else { return false }
        guard let lastDigest = autoBackupConfig.lastBackedUpContentDigest else { return true }
        return lastDigest != currentVaultContentDigest
    }

    var canRunAutoBackupNow: Bool {
        authState == .unlocked &&
        !isAutoBackingUp &&
        autoBackupConfig.isEnabled &&
        autoBackupConfig.folderBookmarkData != nil &&
        autoBackupPassphrase != nil
    }

    // MARK: - Session Lifecycle

    func loadAutoBackupOnUnlock(vaultID: String) async {
        autoBackupConfig = autoBackupService.loadConfig(for: vaultID)
        autoBackupErrorMessage = nil
        guard autoBackupConfig.isEnabled else {
            autoBackupPassphrase = nil
            autoBackupStatus = .disabled
            stopAutoBackupTimer()
            return
        }

        // Load auxiliary passphrase from local Keychain without triggering a second Touch ID prompt.
        let account = AutoBackupConfig.keychainAccount(for: vaultID)
        do {
            if let kc = vaultManager.keyStore as? KeychainVaultKeyStore {
                autoBackupPassphrase = try kc.readAuxiliarySecret(account: account)
            } else {
                autoBackupPassphrase = try vaultManager.keyStore.readKey(account: account, reason: "Resume automatic encrypted backups")
            }
        } catch {
            autoBackupPassphrase = nil
            autoBackupStatus = .needsPassphrase
            stopAutoBackupTimer()
            return
        }

        updateAutoBackupStatusAfterDataLoad()
        startAutoBackupTimer()
    }

    func clearAutoBackupSession() {
        stopAutoBackupTimer()
        autoBackupPassphrase?.clear()
        autoBackupPassphrase = nil
        isAutoBackingUp = false
        autoBackupErrorMessage = nil
        autoBackupConfig = AutoBackupConfig()
        autoBackupStatus = .disabled
    }

    func updateAutoBackupStatusAfterDataLoad() {
        guard autoBackupConfig.isEnabled else {
            autoBackupStatus = .disabled
            return
        }
        if isAutoBackingUp {
            autoBackupStatus = .backingUp
            return
        }
        if autoBackupConfig.folderBookmarkData == nil {
            autoBackupStatus = .folderMissing("No folder selected")
            return
        }
        if autoBackupPassphrase == nil {
            autoBackupStatus = .needsPassphrase
            return
        }
        autoBackupStatus = hasUnbackedUpChanges ? .pendingChanges : .upToDate
    }

    // MARK: - Scheduler (runs strictly while unlocked)

    func startAutoBackupTimer() {
        stopAutoBackupTimer()
        guard authState == .unlocked, autoBackupConfig.isEnabled, autoBackupPassphrase != nil else { return }
        let minutes = max(1, autoBackupConfig.intervalMinutes)
        let gen = sessionGeneration
        autoBackupTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled, let self else { return }
                guard self.authState == .unlocked, self.sessionGeneration == gen else { return }
                if self.hasUnbackedUpChanges && !self.isAutoBackingUp {
                    _ = await self.performAutoBackupNow(onlyIfChanged: true)
                }
            }
        }
    }

    func stopAutoBackupTimer() {
        autoBackupTimerTask?.cancel()
        autoBackupTimerTask = nil
    }

    // MARK: - Configuration Actions

    func chooseAutoBackupFolder() throws -> (bookmark: Data, displayPath: String)? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Backup Folder"
        panel.message = "Select an iCloud Drive, OneDrive, or local folder for encrypted backups."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return try autoBackupService.makeFolderBookmark(for: url)
    }

    func configureAutoBackup(
        folderBookmark: Data,
        folderDisplayPath: String,
        passphrase: String,
        confirmPassphrase: String,
        intervalMinutes: Int = 30,
        retentionCount: Int = 10
    ) throws {
        guard let vaultID = activePointer?.activeVaultID, authState == .unlocked else {
            throw AutoBackupError.notConfigured
        }
        let secret = try validateAndSavePassphrase(passphrase, confirm: confirmPassphrase, vaultID: vaultID)

        var cfg = autoBackupConfig
        cfg.isEnabled = true
        cfg.folderBookmarkData = folderBookmark
        cfg.folderDisplayPath = folderDisplayPath
        cfg.intervalMinutes = AutoBackupConfig.allowedIntervals.contains(intervalMinutes) ? intervalMinutes : 30
        cfg.retentionCount = AutoBackupConfig.allowedRetentions.contains(retentionCount) ? retentionCount : 10
        try autoBackupService.saveConfig(cfg, for: vaultID)

        autoBackupConfig = cfg
        autoBackupPassphrase?.clear()
        autoBackupPassphrase = secret
        autoBackupErrorMessage = nil
        updateAutoBackupStatusAfterDataLoad()
        startAutoBackupTimer()
    }

    func updateAutoBackupFolder(bookmark: Data, displayPath: String) throws {
        guard let vaultID = activePointer?.activeVaultID, authState == .unlocked else { return }
        var cfg = autoBackupConfig
        cfg.folderBookmarkData = bookmark
        cfg.folderDisplayPath = displayPath
        try autoBackupService.saveConfig(cfg, for: vaultID)
        autoBackupConfig = cfg
        autoBackupErrorMessage = nil
        updateAutoBackupStatusAfterDataLoad()
    }

    func updateAutoBackupSchedule(intervalMinutes: Int, retentionCount: Int) throws {
        guard let vaultID = activePointer?.activeVaultID, authState == .unlocked else { return }
        var cfg = autoBackupConfig
        cfg.intervalMinutes = AutoBackupConfig.allowedIntervals.contains(intervalMinutes) ? intervalMinutes : 30
        cfg.retentionCount = AutoBackupConfig.allowedRetentions.contains(retentionCount) ? retentionCount : 10
        try autoBackupService.saveConfig(cfg, for: vaultID)
        autoBackupConfig = cfg
        startAutoBackupTimer()
    }

    func updateAutoBackupPassphrase(_ passphrase: String, confirm: String) throws {
        guard let vaultID = activePointer?.activeVaultID, authState == .unlocked else { return }
        let secret = try validateAndSavePassphrase(passphrase, confirm: confirm, vaultID: vaultID)
        autoBackupPassphrase?.clear()
        autoBackupPassphrase = secret
        autoBackupErrorMessage = nil
        updateAutoBackupStatusAfterDataLoad()
        startAutoBackupTimer()
    }

    func disableAutoBackup() throws {
        guard let vaultID = activePointer?.activeVaultID else { return }
        let account = AutoBackupConfig.keychainAccount(for: vaultID)
        try? vaultManager.keyStore.deleteKey(account: account)

        var cfg = autoBackupConfig
        cfg.isEnabled = false
        try autoBackupService.saveConfig(cfg, for: vaultID)
        autoBackupConfig = cfg
        autoBackupPassphrase?.clear()
        autoBackupPassphrase = nil
        autoBackupErrorMessage = nil
        autoBackupStatus = .disabled
        stopAutoBackupTimer()
    }

    private func validateAndSavePassphrase(_ passphrase: String, confirm: String, vaultID: String) throws -> SensitiveBytes {
        guard passphrase.count >= 12 else { throw AutoBackupError.passphraseTooShort }
        guard passphrase == confirm else { throw AutoBackupError.passphraseMismatch }
        let bytes = Array(passphrase.utf8)
        let secret = SensitiveBytes(bytes)
        let account = AutoBackupConfig.keychainAccount(for: vaultID)
        try? vaultManager.keyStore.deleteKey(account: account)
        if let kc = vaultManager.keyStore as? KeychainVaultKeyStore {
            try kc.saveKey(secret, account: account, label: "Arah Auto-Backup Passphrase", requireUserPresence: false)
        } else {
            try vaultManager.keyStore.saveKey(secret, account: account, label: "Arah Auto-Backup Passphrase")
        }
        return secret
    }

    // MARK: - Backup Execution

    @discardableResult
    func performAutoBackupNow(
        onlyIfChanged: Bool = false,
        directDirectoryOverride: URL? = nil
    ) async -> Bool {
        guard authState == .unlocked,
              !isAutoBackingUp,
              let vaultID = activePointer?.activeVaultID,
              let db = database,
              autoBackupConfig.isEnabled
        else { return false }

        guard let passphrase = autoBackupPassphrase else {
            autoBackupStatus = .needsPassphrase
            autoBackupErrorMessage = AutoBackupError.passphraseRequired.localizedDescription
            return false
        }

        // Flush any pending morning/journal/library drafts first so the snapshot captures latest edits.
        await flushAllDrafts()
        guard !hasUnsavedFailedDraft else {
            autoBackupErrorMessage = "Save failed edits before running automatic backup."
            autoBackupStatus = .failed(autoBackupErrorMessage ?? "Unsaved edits")
            return false
        }

        let digestBefore = currentVaultContentDigest
        if onlyIfChanged, autoBackupConfig.lastBackedUpContentDigest == digestBefore {
            autoBackupStatus = .upToDate
            return true
        }

        let gen = sessionGeneration
        isAutoBackingUp = true
        autoBackupStatus = .backingUp
        autoBackupErrorMessage = nil
        defer {
            if sessionGeneration == gen {
                isAutoBackingUp = false
            }
        }

        do {
            let result = try await autoBackupService.runExport(
                from: db,
                config: autoBackupConfig,
                passphrase: passphrase,
                now: clock.now,
                calendar: calendar,
                directDirectoryOverride: directDirectoryOverride
            )
            guard sessionGeneration == gen, authState == .unlocked else { return false }

            var cfg = autoBackupConfig
            cfg.lastAutoBackupAt = result.completedAt
            cfg.lastAutoBackupFileName = result.fileName
            cfg.lastBackedUpContentDigest = digestBefore
            if let refreshed = result.refreshedBookmark {
                cfg.folderBookmarkData = refreshed
            }
            try autoBackupService.saveConfig(cfg, for: vaultID)
            autoBackupConfig = cfg
            autoBackupStatus = hasUnbackedUpChanges ? .pendingChanges : .upToDate

            // Keep manual 7-day backup reminder banner up to date without flipping content digest dirty.
            var updatedPrefs = preferences
            updatedPrefs.lastSuccessfulExportAt = result.completedAt
            try await db.savePreferences(updatedPrefs)
            preferences = updatedPrefs
            return true
        } catch let err as AutoBackupError {
            guard sessionGeneration == gen else { return false }
            autoBackupErrorMessage = err.localizedDescription
            if case .folderUnavailable(let detail) = err {
                autoBackupStatus = .folderMissing(detail)
            } else {
                autoBackupStatus = .failed(err.localizedDescription)
            }
            return false
        } catch {
            guard sessionGeneration == gen else { return false }
            autoBackupErrorMessage = error.localizedDescription
            autoBackupStatus = .failed(error.localizedDescription)
            return false
        }
    }
}
