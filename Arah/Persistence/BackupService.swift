import Foundation

enum BackupError: LocalizedError, Sendable {
    case passphraseTooShort
    case passphraseMismatch
    case pendingUnsavedChanges(String)
    case destinationWriteFailed(String)

    var errorDescription: String? {
        switch self {
        case .passphraseTooShort:
            return "Backup passphrase must be at least 12 characters. Consider several random words."
        case .passphraseMismatch:
            return "The two passphrase entries do not match."
        case .pendingUnsavedChanges(let detail):
            return "Backup canceled because unsaved edits remain: \(detail) Your previous backup and last export time were not changed."
        case .destinationWriteFailed(let detail):
            return "Could not save backup file: \(detail)"
        }
    }
}

/// Handles portable passphrase-encrypted `.arahbackup` export and untrusted read-only restore.
/// Uses two independently keyed SQLCipher 4 connections and bound transactional typed copies —
/// never concatenating passphrases into SQL and never creating plaintext intermediate files.
enum BackupService {
    static let minimumPassphraseLength = 12

    /// Ordered so foreign keys are satisfied during insert.
    static let tableCopyOrder: [String] = [
        "vault_metadata",
        "goals",
        "series",
        "tasks",
        "entries",
        "entry_goals",
        "library_notes",
        "library_note_goals",
        "entry_references",
        "linked_files",
        "events",
        "preferences"
    ]

    static func defaultBackupFilename(now: Date = Date(), calendar: PlanningCalendar = .shared) -> String {
        "Arah-\(calendar.formatBackupTimestamp(now)).arahbackup"
    }

    static func validateNewPassphrase(_ first: String, confirmation: String) throws -> SensitiveBytes {
        // Never trim or silently alter passphrases.
        guard first == confirmation else {
            throw BackupError.passphraseMismatch
        }
        guard first.count >= minimumPassphraseLength else {
            throw BackupError.passphraseTooShort
        }
        return SensitiveBytes(Array(first.utf8))
    }

    /// Exports an encrypted backup to a verified temporary file, then atomically publishes it to `destinationURL`.
    /// Leaves any pre-existing file at `destinationURL` untouched if verification fails.
    static func exportBackup(
        from sourceDatabase: VaultDatabase,
        to destinationURL: URL,
        passphrase: SensitiveBytes
    ) async throws {
        // Flush any pending transaction/reads and copy inside a temp file in destination directory
        // (falling back to system temp directory if needed for cross-volume move).
        let parentDir = destinationURL.deletingLastPathComponent()
        let tempName = ".arah-export-\(UUID().uuidString).tmp"
        let tempURL = parentDir.appendingPathComponent(tempName)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let snapshotCounts = try await sourceDatabase.exportAllTables(to: tempURL, passphrase: passphrase)

        // Independently reopen backup with passphrase and run full SQLCipher + schema + count checks.
        let verifyConn = try SQLCipherConnection.open(url: tempURL, key: .passphrase(passphrase), readOnly: true)
        defer { verifyConn.close() }
        let _ = try VaultSchema.validateUntrustedDatabase(verifyConn)
        try verifyConn.verifyIntegrity()
        for (table, expectedCount) in snapshotCounts {
            let actual = try verifyConn.querySingleInt64("SELECT count(*) FROM \(table);") ?? 0
            if actual != expectedCount {
                throw VaultSchemaError.backupCountMismatch(table: table, expected: expectedCount, actual: actual)
            }
        }
        verifyConn.close()

        // Atomically replace destination only after full verification succeeded.
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destinationURL)
            }
        } catch {
            throw BackupError.destinationWriteFailed(error.localizedDescription)
        }
    }

    /// Opens an untrusted backup read-only with the supplied passphrase, validates schema & integrity,
    /// and returns a summary preview for owner confirmation before replacing any vault.
    static func inspectBackup(url: URL, passphrase: SensitiveBytes) throws -> BackupPreview {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let conn = try SQLCipherConnection.open(url: url, key: .passphrase(passphrase), readOnly: true)
        defer { conn.close() }

        let meta = try VaultSchema.validateUntrustedDatabase(conn)
        try conn.verifyIntegrity()

        let goals = Int(try conn.querySingleInt64("SELECT count(*) FROM goals;") ?? 0)
        let tasks = Int(try conn.querySingleInt64("SELECT count(*) FROM tasks;") ?? 0)
        let series = Int(try conn.querySingleInt64("SELECT count(*) FROM series;") ?? 0)
        let entries = Int(try conn.querySingleInt64("SELECT count(*) FROM entries;") ?? 0)
        let libraryNotes = Int(try conn.querySingleInt64("SELECT count(*) FROM library_notes;") ?? 0)
        let files = Int(try conn.querySingleInt64("SELECT count(*) FROM linked_files;") ?? 0)
        let events = Int(try conn.querySingleInt64("SELECT count(*) FROM events;") ?? 0)

        let minDayRaw = try conn.querySingleString("SELECT min(local_day) FROM entries;")
        let maxDayRaw = try conn.querySingleString("SELECT max(local_day) FROM entries;")

        return BackupPreview(
            fileURL: url,
            formatIdentifier: meta.formatIdentifier,
            schemaVersion: meta.schemaVersion,
            earliestDay: minDayRaw.flatMap(LocalDay.init(parsing:)),
            latestDay: maxDayRaw.flatMap(LocalDay.init(parsing:)),
            goalCount: goals,
            taskCount: tasks,
            seriesCount: series,
            entryCount: entries,
            libraryNoteCount: libraryNotes,
            linkedFileCount: files,
            eventCount: events
        )
    }

    /// Safely copies typed rows from an untrusted backup into a freshly created staging vault
    /// encrypted with a new random 32-byte local key. Never executes SQL text from the backup.
    static func restoreBackup(
        from backupURL: URL,
        passphrase: SensitiveBytes,
        intoStagingURL stagingURL: URL,
        newLocalKey: SensitiveBytes
    ) throws -> [String: Int64] {
        let accessed = backupURL.startAccessingSecurityScopedResource()
        defer { if accessed { backupURL.stopAccessingSecurityScopedResource() } }

        let source = try SQLCipherConnection.open(url: backupURL, key: .passphrase(passphrase), readOnly: true)
        defer { source.close() }

        let meta = try VaultSchema.validateUntrustedDatabase(source)
        try source.verifyIntegrity()

        let parent = stagingURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: stagingURL)

        let dest = try SQLCipherConnection.open(url: stagingURL, key: .rawKey(newLocalKey), readOnly: false, createIfMissing: true)
        defer { dest.close() }

        // Create app-owned latest schema cleanly (never reuse backup DDL).
        try VaultSchema.applyLatest(dest, createdAt: Date())

        // Clear seeded metadata so backup metadata is preserved faithfully.
        var copiedCounts: [String: Int64] = [:]
        try dest.transaction {
            try dest.execute("DELETE FROM vault_metadata;")
            for table in tableCopyOrder {
                if table == "entry_references" && meta.schemaVersion < 3 { continue }
                guard let columns = VaultSchema.expectedTables[table] else { continue }
                let colList = columns.joined(separator: ", ")
                let placeholders = Array(repeating: "?", count: columns.count).joined(separator: ", ")
                let rows = try source.query("SELECT \(colList) FROM \(table);")
                for row in rows {
                    try dest.execute(
                        "INSERT INTO \(table) (\(colList)) VALUES (\(placeholders));",
                        bindings: row
                    )
                }
                copiedCounts[table] = Int64(rows.count)
            }
            try dest.execute("UPDATE vault_metadata SET value = ? WHERE key = 'schema_version';",
                             bindings: [.text(String(VaultSchema.currentVersion))])
        }

        // Verify staging DB independently before returning.
        try dest.verifyIntegrity()
        for (table, expected) in copiedCounts {
            let actual = try dest.querySingleInt64("SELECT count(*) FROM \(table);") ?? 0
            if actual != expected {
                throw VaultSchemaError.backupCountMismatch(table: table, expected: expected, actual: actual)
            }
        }
        return copiedCounts
    }
}
