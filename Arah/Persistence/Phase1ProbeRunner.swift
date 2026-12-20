import Foundation

struct ProbeCheckResult: Identifiable, Sendable {
    enum Status: String, Sendable {
        case passed = "PASS"
        case failed = "FAIL"
        case skipped = "SKIP"
    }

    let id: String
    let title: String
    let status: Status
    let detail: String
}

/// Runs disposable-vault verification probes for Phase 1.
/// Never touches any real user vault or production Keychain service.
enum Phase1ProbeRunner {
    static let testPassphrase = "kopi pagi di Jakarta '2026' — tenang & fokus!"
    static let unicodeSample = "Arah pagi: fokus empat pelanggan GanoAi — insyaAllah berjalan lancar."

    static func runDisposableVaultSuite() throws -> (runtime: SQLCipherRuntimeInfo, results: [ProbeCheckResult]) {
        var results: [ProbeCheckResult] = []
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-phase1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let liveURL = tempDir.appendingPathComponent("disposable-live.sqlite")
        let backupURL = tempDir.appendingPathComponent("disposable-backup.arahbackup")
        let restoredURL = tempDir.appendingPathComponent("disposable-restored.sqlite")

        let liveKey = try SensitiveBytes.random(byteCount: 32)
        let wrongKey = try SensitiveBytes.random(byteCount: 32)
        let restoredKey = try SensitiveBytes.random(byteCount: 32)
        let backupPassphrase = SensitiveBytes(Array(testPassphrase.utf8))
        let wrongPassphrase = SensitiveBytes(Array("salah passphrase".utf8))
        defer {
            liveKey.clear()
            wrongKey.clear()
            restoredKey.clear()
            backupPassphrase.clear()
            wrongPassphrase.clear()
        }

        let runtime: SQLCipherRuntimeInfo

        // 1. Create encrypted disposable vault with raw 32-byte key
        do {
            let conn = try SQLCipherConnection.open(url: liveURL, key: .rawKey(liveKey))
            guard let info = conn.runtimeInfo else {
                conn.close()
                throw SQLCipherError.encryptionUnavailable
            }
            runtime = info
            try createProbeSchema(conn)
            try conn.setUserVersion(1)
            try conn.transaction {
                try conn.execute(
                    "INSERT INTO probe_meta (key, value) VALUES (?, ?);",
                    bindings: [.text("format"), .text("arah-probe-v1")]
                )
                try conn.execute(
                    "INSERT INTO probe_notes (id, body, payload) VALUES (?, ?, ?);",
                    bindings: [.text("note-1"), .text(unicodeSample), .blob(Data([0xDE, 0xAD, 0xBE, 0xEF]))]
                )
            }
            try conn.verifyIntegrity()
            conn.close()
            results.append(ProbeCheckResult(
                id: "sqlcipher-runtime",
                title: "SQLCipher 4 runtime loaded",
                status: .passed,
                detail: "SQLCipher \(info.cipherVersion) / SQLite \(info.sqliteVersion) / \(info.cipherProvider) (kdf_iter=\(info.kdfIter), page_size=\(info.pageSize))"
            ))
        }

        // 2. Verify raw file header is NOT plaintext SQLite
        let fileHeader = try Data(contentsOf: liveURL).prefix(16)
        let plainMagic = Data("SQLite format 3\0".utf8)
        let isEncryptedHeader = fileHeader != plainMagic
        results.append(ProbeCheckResult(
            id: "header-encrypted",
            title: "File is encrypted (not plaintext SQLite)",
            status: isEncryptedHeader ? .passed : .failed,
            detail: isEncryptedHeader
                ? "16-byte header does not match 'SQLite format 3\\0'."
                : "CRITICAL: file header matches plaintext SQLite!"
        ))

        // 3. Reopen encrypted vault with matching raw key
        do {
            let conn = try SQLCipherConnection.open(url: liveURL, key: .rawKey(liveKey), readOnly: true)
            defer { conn.close() }
            let body = try conn.querySingleString(
                "SELECT body FROM probe_notes WHERE id = ?;",
                bindings: [.text("note-1")]
            )
            let version = try conn.userVersion()
            let passed = (body == unicodeSample && version == 1)
            results.append(ProbeCheckResult(
                id: "create-reopen",
                title: "Encrypted create & reopen (Unicode + BLOB)",
                status: passed ? .passed : .failed,
                detail: passed ? "Reopened cleanly, user_version=1, Unicode note matched exactly." : "Mismatch reading reopened row."
            ))
        }

        // 4. Reject wrong raw key
        do {
            let conn = try SQLCipherConnection.open(url: liveURL, key: .rawKey(wrongKey), readOnly: true)
            conn.close()
            results.append(ProbeCheckResult(
                id: "wrong-key-rejected",
                title: "Wrong raw key rejected",
                status: .failed,
                detail: "CRITICAL: wrong key unexpectedly opened the vault!"
            ))
        } catch {
            results.append(ProbeCheckResult(
                id: "wrong-key-rejected",
                title: "Wrong raw key rejected",
                status: .passed,
                detail: "Rejected cleanly: \(error.localizedDescription)"
            ))
        }

        // 5. Export to passphrase-encrypted backup via two independently keyed connections
        try copyProbeDatabase(from: liveURL, fromKey: .rawKey(liveKey), to: backupURL, toKey: .passphrase(backupPassphrase))

        // 6. Independently reopen backup with exact Unicode passphrase & verify integrity
        do {
            let conn = try SQLCipherConnection.open(url: backupURL, key: .passphrase(backupPassphrase), readOnly: true)
            defer { conn.close() }
            try conn.verifyIntegrity()
            let version = try conn.userVersion()
            let count = try conn.querySingleInt64("SELECT count(*) FROM probe_notes;") ?? 0
            let passed = (version == 1 && count == 1)
            results.append(ProbeCheckResult(
                id: "passphrase-export-verify",
                title: "Passphrase export & integrity verification",
                status: passed ? .passed : .failed,
                detail: passed ? "Reopened with Unicode passphrase (spaces/quotes), user_version=1, cipher/integrity/FK checks OK." : "Unexpected version or count."
            ))
        }

        // 7. Reject wrong passphrase on backup
        do {
            let conn = try SQLCipherConnection.open(url: backupURL, key: .passphrase(wrongPassphrase), readOnly: true)
            conn.close()
            results.append(ProbeCheckResult(
                id: "wrong-passphrase-rejected",
                title: "Wrong backup passphrase rejected",
                status: .failed,
                detail: "CRITICAL: wrong passphrase unexpectedly opened backup!"
            ))
        } catch {
            results.append(ProbeCheckResult(
                id: "wrong-passphrase-rejected",
                title: "Wrong backup passphrase rejected",
                status: .passed,
                detail: "Rejected cleanly: \(error.localizedDescription)"
            ))
        }

        // 8. Import backup into a fresh vault with a DIFFERENT 32-byte random key
        try copyProbeDatabase(from: backupURL, fromKey: .passphrase(backupPassphrase), to: restoredURL, toKey: .rawKey(restoredKey))
        do {
            let conn = try SQLCipherConnection.open(url: restoredURL, key: .rawKey(restoredKey), readOnly: true)
            defer { conn.close() }
            try conn.verifyIntegrity()
            let rows = try conn.query("SELECT id, body, payload FROM probe_notes WHERE id = ?;", bindings: [.text("note-1")])
            let matched = rows.count == 1 &&
                rows[0][1] == .text(unicodeSample) &&
                rows[0][2] == .blob(Data([0xDE, 0xAD, 0xBE, 0xEF]))

            // Also prove original key cannot open the newly re-keyed restored vault
            var oldKeyRejected = false
            do {
                let wrongConn = try SQLCipherConnection.open(url: restoredURL, key: .rawKey(liveKey), readOnly: true)
                wrongConn.close()
            } catch {
                oldKeyRejected = true
            }

            let passed = matched && oldKeyRejected
            results.append(ProbeCheckResult(
                id: "backup-import-rekey",
                title: "Import into fresh vault with new random key",
                status: passed ? .passed : .failed,
                detail: passed ? "All rows, Unicode text, and BLOB matched; original vault key rejected on restored vault." : "Data mismatch or old key still worked."
            ))
        }

        return (runtime, results)
    }

    /// Saves a security-scoped bookmark BLOB into a disposable encrypted SQLCipher vault,
    /// closes it, reopens it, resolves the bookmark, and verifies scoped file read access.
    static func runBookmarkRoundTripProbe(fileURL: URL) throws -> ProbeCheckResult {
        let bookmarkService = SecurityScopedBookmarkService()
        let created = try bookmarkService.createBookmark(for: fileURL)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-bookmark-probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let vaultURL = tempDir.appendingPathComponent("bookmark-probe.sqlite")
        let key = try SensitiveBytes.random(byteCount: 32)
        defer { key.clear() }

        // Write bookmark into encrypted vault
        do {
            let conn = try SQLCipherConnection.open(url: vaultURL, key: .rawKey(key))
            defer { conn.close() }
            try conn.execute("""
                CREATE TABLE probe_bookmarks (
                    id TEXT PRIMARY KEY,
                    display_name TEXT NOT NULL,
                    last_path TEXT NOT NULL,
                    bookmark BLOB NOT NULL
                );
                """)
            try conn.execute(
                "INSERT INTO probe_bookmarks (id, display_name, last_path, bookmark) VALUES (?, ?, ?, ?);",
                bindings: [.text("bm-1"), .text(created.displayName), .text(created.lastKnownPath), .blob(created.bookmarkData)]
            )
        }

        // Reopen vault and resolve bookmark
        let conn = try SQLCipherConnection.open(url: vaultURL, key: .rawKey(key), readOnly: true)
        defer { conn.close() }
        let rows = try conn.query("SELECT display_name, bookmark FROM probe_bookmarks WHERE id = ?;", bindings: [.text("bm-1")])
        guard let row = rows.first, case .blob(let storedBookmark) = row[1] else {
            return ProbeCheckResult(
                id: "bookmark-roundtrip",
                title: "Security-scoped bookmark round-trip",
                status: .failed,
                detail: "Could not read bookmark BLOB back from encrypted vault."
            )
        }

        let resolved = try bookmarkService.resolveAndInspect(bookmarkData: storedBookmark)
        let sizeText = resolved.fileSizeBytes.map { "\($0) bytes" } ?? "folder/unknown size"
        let staleText = resolved.refreshedBookmarkData != nil ? " (stale, refreshed)" : ""
        return ProbeCheckResult(
            id: "bookmark-roundtrip",
            title: "Security-scoped bookmark round-trip",
            status: .passed,
            detail: "Stored in SQLCipher, reopened, resolved '\(resolved.url.lastPathComponent)' (\(sizeText))\(staleText)."
        )
    }

    /// Tests signed data protection Keychain add, user-presence read (Touch ID / system auth),
    /// byte-for-byte match, and cleanup using a disposable probe service and account.
    static func runKeychainUserPresenceProbe(reason: String) -> ProbeCheckResult {
        let store = KeychainVaultKeyStore(service: KeychainVaultKeyStore.phase1ProbeService)
        let account = "phase1-probe-\(UUID().uuidString)"
        do {
            let generated = try SensitiveBytes.random(byteCount: 32)
            let expected = generated.copyData()
            defer { generated.clear() }

            try store.saveKey(generated, account: account, label: "Arah Phase 1 Probe")
            defer { try? store.deleteKey(account: account) }

            let readBack = try store.readKey(account: account, reason: reason)
            defer { readBack.clear() }

            let matched = readBack.copyData() == expected
            return ProbeCheckResult(
                id: "keychain-user-presence",
                title: "Data protection Keychain (.userPresence)",
                status: matched ? .passed : .failed,
                detail: matched
                    ? "Saved 32-byte key, authenticated via macOS, read back identical bytes, and cleaned up probe item."
                    : "Keychain read succeeded but bytes did not match!"
            )
        } catch let error as KeychainError {
            try? store.deleteKey(account: account)
            return ProbeCheckResult(
                id: "keychain-user-presence",
                title: "Data protection Keychain (.userPresence)",
                status: .failed,
                detail: error.localizedDescription
            )
        } catch {
            try? store.deleteKey(account: account)
            return ProbeCheckResult(
                id: "keychain-user-presence",
                title: "Data protection Keychain (.userPresence)",
                status: .failed,
                detail: error.localizedDescription
            )
        }
    }

    private static func createProbeSchema(_ conn: SQLCipherConnection) throws {
        try conn.execute("""
            CREATE TABLE probe_meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """)
        try conn.execute("""
            CREATE TABLE probe_notes (
                id TEXT PRIMARY KEY,
                body TEXT NOT NULL,
                payload BLOB NOT NULL
            );
            """)
    }

    /// Safe two-connection transactional typed copy (zero SQL string concatenation for passphrases).
    static func copyProbeDatabase(
        from sourceURL: URL,
        fromKey: SQLCipherKeyMaterial,
        to destURL: URL,
        toKey: SQLCipherKeyMaterial
    ) throws {
        let source = try SQLCipherConnection.open(url: sourceURL, key: fromKey, readOnly: true)
        defer { source.close() }

        let version = try source.userVersion()
        let metaRows = try source.query("SELECT key, value FROM probe_meta;")
        let noteRows = try source.query("SELECT id, body, payload FROM probe_notes;")

        try? FileManager.default.removeItem(at: destURL)
        let dest = try SQLCipherConnection.open(url: destURL, key: toKey, readOnly: false, createIfMissing: true)
        defer { dest.close() }

        try createProbeSchema(dest)
        try dest.transaction {
            for row in metaRows {
                try dest.execute(
                    "INSERT INTO probe_meta (key, value) VALUES (?, ?);",
                    bindings: row
                )
            }
            for row in noteRows {
                try dest.execute(
                    "INSERT INTO probe_notes (id, body, payload) VALUES (?, ?, ?);",
                    bindings: row
                )
            }
        }
        try dest.setUserVersion(version)
        try dest.verifyIntegrity()
    }
}
