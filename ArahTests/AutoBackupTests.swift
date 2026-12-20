import Foundation
import XCTest
@testable import Arah

final class AutoBackupTests: XCTestCase {
    private let cal = PlanningCalendar.shared
    private let day = LocalDay(year: 2026, month: 12, day: 20)

    private func makeTempDir(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ArahAutoBackup-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testConfigRoundTripIsolatedPerVault() throws {
        let root = try makeTempDir("config")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = AutoBackupService(rootDirectory: root)

        var cfg = AutoBackupConfig()
        cfg.isEnabled = true
        cfg.folderDisplayPath = "/tmp/iCloud Drive/Arah Backups"
        cfg.intervalMinutes = 30
        cfg.retentionCount = 10
        cfg.lastBackedUpContentDigest = "abc123"
        try service.saveConfig(cfg, for: "vault-a")

        XCTAssertEqual(service.loadConfig(for: "vault-a"), cfg)
        XCTAssertFalse(service.loadConfig(for: "vault-b").isEnabled)
    }

    func testPruningOnlyRemovesOldAutoBackupsAndPreservesManualBackups() throws {
        let dir = try makeTempDir("prune")
        defer { try? FileManager.default.removeItem(at: dir) }

        let manual = dir.appendingPathComponent("Muhasabah-2026-01-01-0800.muhasabahbackup")
        let unrelated = dir.appendingPathComponent("notes.txt")
        try Data("manual".utf8).write(to: manual)
        try Data("keep".utf8).write(to: unrelated)

        let autoNames = [
            "Arah-Auto-2026-12-20-0800.muhasabahbackup",
            "Arah-Auto-2026-12-20-0830.muhasabahbackup",
            "Arah-Auto-2026-12-20-0900.muhasabahbackup",
            "Arah-Auto-2026-12-20-0930.muhasabahbackup"
        ]
        for name in autoNames {
            try Data("snap".utf8).write(to: dir.appendingPathComponent(name))
        }

        let pruned = AutoBackupService.pruneOldAutoBackups(in: dir, keepCount: 2)
        XCTAssertEqual(pruned, 2)

        let remaining = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertTrue(remaining.contains("Muhasabah-2026-01-01-0800.muhasabahbackup"))
        XCTAssertTrue(remaining.contains("notes.txt"))
        XCTAssertTrue(remaining.contains("Arah-Auto-2026-12-20-0900.muhasabahbackup"))
        XCTAssertTrue(remaining.contains("Arah-Auto-2026-12-20-0930.muhasabahbackup"))
        XCTAssertFalse(remaining.contains("Arah-Auto-2026-12-20-0800.muhasabahbackup"))
        XCTAssertFalse(remaining.contains("Arah-Auto-2026-12-20-0830.muhasabahbackup"))
    }

    @MainActor
    func testAutoBackupSkipsUnchangedBacksUpDirtyAndRestoresToFreshVault() async throws {
        let root = try makeTempDir("vault")
        let backupDir = try makeTempDir("dest")
        let restoreRoot = try makeTempDir("restore")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: backupDir)
            try? FileManager.default.removeItem(at: restoreRoot)
        }

        let now = cal.date(for: day, minutesOfDay: 10 * 60)
        let keyStore = InMemoryKeyStore()
        let mgr = VaultManager(rootDirectory: root, keyStore: keyStore, calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try mgr.createNewVault()
        let store = AppStore(vaultManager: mgr, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)

        // Reject short/mismatched passphrases
        XCTAssertThrowsError(try store.configureAutoBackup(
            folderBookmark: Data([1, 2, 3]),
            folderDisplayPath: backupDir.path,
            passphrase: "short",
            confirmPassphrase: "short"
        ))
        XCTAssertThrowsError(try store.configureAutoBackup(
            folderBookmark: Data([1, 2, 3]),
            folderDisplayPath: backupDir.path,
            passphrase: "correct horse battery staple",
            confirmPassphrase: "wrong confirmation phrase"
        ))

        let passphrase = "correct horse battery staple — kopi pagi"
        try store.configureAutoBackup(
            folderBookmark: Data([1, 2, 3]),
            folderDisplayPath: backupDir.path,
            passphrase: passphrase,
            confirmPassphrase: passphrase,
            intervalMinutes: 30,
            retentionCount: 5
        )
        XCTAssertTrue(store.hasUnbackedUpChanges)

        // Add a real note
        let entry = Entry(
            id: UUID(),
            localDay: day,
            type: .decision,
            body: "Auto-backup roundtrip verification note (Bahasa: selesai).",
            goalIDs: [],
            createdAt: now,
            updatedAt: now
        )
        try await store.saveFreeformEntry(entry)
        XCTAssertTrue(store.hasUnbackedUpChanges)

        // Run first auto-backup
        let ok = await store.performAutoBackupNow(onlyIfChanged: true, directDirectoryOverride: backupDir)
        XCTAssertTrue(ok)
        XCTAssertFalse(store.hasUnbackedUpChanges, "Updating lastSuccessfulExportAt must not flip dirty flag back on")
        XCTAssertEqual(store.autoBackupStatus, .upToDate)

        let files = try FileManager.default.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Arah-Auto-") }
        XCTAssertEqual(files.count, 1)

        // Restore into a completely fresh staging vault with a new random local key (simulating new MacBook)
        let stagingURL = restoreRoot.appendingPathComponent("restored.sqlite")
        let freshKey = try SensitiveBytes.random()
        let _ = try BackupService.restoreBackup(
            from: files[0],
            passphrase: SensitiveBytes(Array(passphrase.utf8)),
            intoStagingURL: stagingURL,
            newLocalKey: freshKey
        )
        let restoredConn = try SQLCipherConnection.open(url: stagingURL, key: .rawKey(freshKey), readOnly: true)
        let restoredDB = VaultDatabase(connection: restoredConn, calendar: cal, clock: FixedClock(now: now))
        let restoredSnap = try await restoredDB.loadSnapshot(generatingRecurrencesThrough: day)
        XCTAssertTrue(restoredSnap.entries.contains { $0.id == entry.id && $0.body.contains("selesai") })
        await restoredDB.close()

        // Lock clears in-memory passphrase and stops timer without deleting Keychain entry
        await store.lock()
        XCTAssertNil(store.autoBackupPassphrase)
        XCTAssertNil(store.autoBackupTimerTask)
        XCTAssertEqual(store.autoBackupStatus, .disabled)
        XCTAssertNotNil(try? keyStore.readKey(account: AutoBackupConfig.keychainAccount(for: ptr.activeVaultID), reason: "check"))
    }
}
