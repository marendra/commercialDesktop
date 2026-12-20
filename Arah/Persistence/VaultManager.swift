import Foundation

/// Injectable Keychain interface so automated tests never trigger macOS Touch ID prompts.
protocol VaultKeyStoreProtocol: Sendable {
    func saveKey(_ key: SensitiveBytes, account: String, label: String) throws
    func readKey(account: String, reason: String) throws -> SensitiveBytes
    func deleteKey(account: String) throws
}

extension KeychainVaultKeyStore: VaultKeyStoreProtocol {}

enum VaultLaunchState: Sendable {
    case firstLaunch
    case locked(pointer: ActiveVaultPointer)
    case corruptPointer(String)
    case missingVaultFile(pointer: ActiveVaultPointer)
}

enum VaultManagerError: LocalizedError, Sendable {
    case vaultAlreadyExists
    case noActiveVault
    case noRollbackVault
    case pointerCorrupt(String)

    var errorDescription: String? {
        switch self {
        case .vaultAlreadyExists:
            return "A vault already exists. Use Restore to replace it."
        case .noActiveVault:
            return "No active vault is configured."
        case .noRollbackVault:
            return "There is no previous vault available to roll back to."
        case .pointerCorrupt(let detail):
            return "The active vault pointer could not be read: \(detail)"
        }
    }
}

/// Manages versioned vault directories under Application Support (or an isolated test root),
/// atomic `active-vault.json` pointer replacement, rollback retention, and interrupted-restore cleanup.
final class VaultManager: Sendable {
    let rootDirectory: URL
    let keyStore: VaultKeyStoreProtocol
    let calendar: PlanningCalendar
    let clock: PlanningClock

    private var vaultsDirectory: URL {
        rootDirectory.appendingPathComponent("vaults", isDirectory: true)
    }

    private var pointerURL: URL {
        rootDirectory.appendingPathComponent("active-vault.json")
    }

    init(
        rootDirectory: URL = VaultManager.defaultRootDirectory(),
        keyStore: VaultKeyStoreProtocol = KeychainVaultKeyStore(),
        calendar: PlanningCalendar = .shared,
        clock: PlanningClock = SystemClock()
    ) {
        self.rootDirectory = rootDirectory
        self.keyStore = keyStore
        self.calendar = calendar
        self.clock = clock
    }

    static func defaultRootDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Arah", isDirectory: true)
    }

    func vaultFileURL(for vaultID: String) -> URL {
        vaultsDirectory.appendingPathComponent(vaultID, isDirectory: true).appendingPathComponent("vault.sqlite")
    }

    func detectState() -> VaultLaunchState {
        cleanupInterruptedStagingDirectories()

        let fm = FileManager.default
        guard fm.fileExists(atPath: pointerURL.path) else {
            return .firstLaunch
        }

        do {
            let pointer = try readPointer()
            let dbURL = vaultFileURL(for: pointer.activeVaultID)
            guard fm.fileExists(atPath: dbURL.path) else {
                return .missingVaultFile(pointer: pointer)
            }
            return .locked(pointer: pointer)
        } catch {
            return .corruptPointer(error.localizedDescription)
        }
    }

    func readPointer() throws -> ActiveVaultPointer {
        let data = try Data(contentsOf: pointerURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ActiveVaultPointer.self, from: data)
    }

    private func writePointerAtomically(_ pointer: ActiveVaultPointer) throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(pointer)
        try data.write(to: pointerURL, options: [.atomic])
    }

    /// Creates a brand-new vault with a fresh 32-byte key stored in Keychain under a per-vault UUID account.
    func createNewVault() throws -> (pointer: ActiveVaultPointer, database: VaultDatabase, rawKey: SensitiveBytes) {
        if FileManager.default.fileExists(atPath: pointerURL.path) {
            throw VaultManagerError.vaultAlreadyExists
        }
        let vaultID = UUID().uuidString
        let account = "vault-\(vaultID)"
        let rawKey = try SensitiveBytes.random(byteCount: 32)
        let dbURL = vaultFileURL(for: vaultID)

        // Save key first; if DB creation fails, remove orphaned Keychain item.
        try keyStore.saveKey(rawKey, account: account, label: "Arah Vault Key")
        do {
            let db = try VaultDatabase.openOrCreate(url: dbURL, rawKey: rawKey, calendar: calendar, clock: clock)
            let pointer = ActiveVaultPointer(
                activeVaultID: vaultID,
                activeKeychainAccount: account,
                previousVaultID: nil,
                previousKeychainAccount: nil,
                updatedAt: clock.now
            )
            try writePointerAtomically(pointer)
            return (pointer, db, rawKey)
        } catch {
            try? keyStore.deleteKey(account: account)
            try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent())
            rawKey.clear()
            throw error
        }
    }

    /// Unlocks the existing active vault by fetching its key via macOS user presence.
    func unlockExistingVault(reason: String = "Unlock your private Arah vault.") throws -> (pointer: ActiveVaultPointer, database: VaultDatabase, rawKey: SensitiveBytes) {
        let pointer = try readPointer()
        let rawKey = try keyStore.readKey(account: pointer.activeKeychainAccount, reason: reason)
        let dbURL = vaultFileURL(for: pointer.activeVaultID)
        do {
            let db = try VaultDatabase.openExisting(url: dbURL, rawKey: rawKey, calendar: calendar, clock: clock)
            return (pointer, db, rawKey)
        } catch {
            rawKey.clear()
            throw error
        }
    }

    /// Restores a verified backup into a separate staging vault directory with a brand-new random
    /// local key and Keychain account, verifies reopening, and atomically switches `active-vault.json`
    /// while keeping the previous vault/key pair as a rollback option.
    func restoreIntoNewVault(
        backupURL: URL,
        passphrase: SensitiveBytes,
        existingPointer: ActiveVaultPointer?
    ) throws -> ActiveVaultPointer {
        let stagingID = "staging-\(UUID().uuidString)"
        let finalID = UUID().uuidString
        let stagingDir = vaultsDirectory.appendingPathComponent(stagingID, isDirectory: true)
        let finalDir = vaultsDirectory.appendingPathComponent(finalID, isDirectory: true)
        let stagingDBURL = stagingDir.appendingPathComponent("vault.sqlite")
        let finalDBURL = finalDir.appendingPathComponent("vault.sqlite")
        let newAccount = "vault-\(finalID)"

        let newKey = try SensitiveBytes.random(byteCount: 32)
        defer { newKey.clear() }

        var savedKeychain = false
        do {
            // 1. Restore into staging directory (leaves existing vault untouched on any failure).
            _ = try BackupService.restoreBackup(
                from: backupURL,
                passphrase: passphrase,
                intoStagingURL: stagingDBURL,
                newLocalKey: newKey
            )

            // 2. Verify independent reopen of staging vault before saving key or switching pointer.
            let verifyConn = try SQLCipherConnection.open(url: stagingDBURL, key: .rawKey(newKey), readOnly: true)
            try verifyConn.verifyIntegrity()
            verifyConn.close()

            // 3. Save new local key under a brand-new Keychain account.
            try keyStore.saveKey(newKey, account: newAccount, label: "Arah Vault Key")
            savedKeychain = true

            // 4. Move staging dir to final versioned vault ID.
            try FileManager.default.moveItem(at: stagingDir, to: finalDir)

            // 5. Atomically swap active pointer, keeping previous vault/key pair for rollback.
            let newPointer = ActiveVaultPointer(
                activeVaultID: finalID,
                activeKeychainAccount: newAccount,
                previousVaultID: existingPointer?.activeVaultID,
                previousKeychainAccount: existingPointer?.activeKeychainAccount,
                updatedAt: clock.now
            )
            try writePointerAtomically(newPointer)

            // Verify final path exists.
            guard FileManager.default.fileExists(atPath: finalDBURL.path) else {
                throw VaultManagerError.noActiveVault
            }
            return newPointer
        } catch {
            if savedKeychain {
                try? keyStore.deleteKey(account: newAccount)
            }
            try? FileManager.default.removeItem(at: stagingDir)
            try? FileManager.default.removeItem(at: finalDir)
            throw error
        }
    }

    /// Rolls back `active-vault.json` to the retained previous vault/key pair.
    func rollbackToPreviousVault() throws -> ActiveVaultPointer {
        let current = try readPointer()
        guard let prevID = current.previousVaultID, let prevAccount = current.previousKeychainAccount else {
            throw VaultManagerError.noRollbackVault
        }
        let rolled = ActiveVaultPointer(
            activeVaultID: prevID,
            activeKeychainAccount: prevAccount,
            previousVaultID: current.activeVaultID,
            previousKeychainAccount: current.activeKeychainAccount,
            updatedAt: clock.now
        )
        try writePointerAtomically(rolled)
        return rolled
    }

    /// Explicitly removes the rollback vault directory & its Keychain item after owner confirms.
    func discardRollbackVault() throws -> ActiveVaultPointer {
        let current = try readPointer()
        if let prevID = current.previousVaultID {
            let prevDir = vaultsDirectory.appendingPathComponent(prevID, isDirectory: true)
            try? FileManager.default.removeItem(at: prevDir)
        }
        if let prevAccount = current.previousKeychainAccount {
            try? keyStore.deleteKey(account: prevAccount)
        }
        let cleaned = ActiveVaultPointer(
            activeVaultID: current.activeVaultID,
            activeKeychainAccount: current.activeKeychainAccount,
            previousVaultID: nil,
            previousKeychainAccount: nil,
            updatedAt: clock.now
        )
        try writePointerAtomically(cleaned)
        return cleaned
    }

    /// Removes orphaned `staging-*` directories left behind by an interrupted restore.
    func cleanupInterruptedStagingDirectories() {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: vaultsDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for url in contents where url.lastPathComponent.hasPrefix("staging-") {
            try? fm.removeItem(at: url)
        }
    }
}
