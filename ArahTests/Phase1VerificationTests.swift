import Foundation
import LocalAuthentication
import XCTest
@testable import Arah

final class Phase1VerificationTests: XCTestCase {
    func testDisposableVaultSuiteAllPassed() throws {
        let output = try Phase1ProbeRunner.runDisposableVaultSuite()
        XCTAssertTrue(output.runtime.cipherVersion.hasPrefix("4."), "Expected SQLCipher 4.x, got \(output.runtime.cipherVersion)")
        XCTAssertFalse(output.runtime.sqliteVersion.isEmpty)
        for result in output.results {
            XCTAssertEqual(result.status, .passed, "Probe '\(result.id)' failed: \(result.detail)")
        }
    }

    func testPlainSQLiteCannotReadEncryptedDatabaseOrBackup() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-plain-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let liveURL = tempDir.appendingPathComponent("live.sqlite")
        let backupURL = tempDir.appendingPathComponent("backup.arahbackup")
        let rawKey = try SensitiveBytes.random(byteCount: 32)
        let passphrase = SensitiveBytes(Array("uji coba 'rahasia' — 2027".utf8))
        defer {
            rawKey.clear()
            passphrase.clear()
        }

        let conn = try SQLCipherConnection.open(url: liveURL, key: .rawKey(rawKey))
        try conn.execute("CREATE TABLE probe_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);")
        try conn.execute("CREATE TABLE probe_notes (id TEXT PRIMARY KEY, body TEXT NOT NULL, payload BLOB NOT NULL);")
        try conn.execute(
            "INSERT INTO probe_notes (id, body, payload) VALUES (?, ?, ?);",
            bindings: [.text("1"), .text("Rahasia GanoAi"), .blob(Data([1, 2, 3]))]
        )
        conn.close()

        try Phase1ProbeRunner.copyProbeDatabase(
            from: liveURL,
            fromKey: .rawKey(rawKey),
            to: backupURL,
            toKey: .passphrase(passphrase)
        )

        // Confirm /usr/bin/sqlite3 (plain system SQLite) fails on both files
        for url in [liveURL, backupURL] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            process.arguments = [url.path, "SELECT count(*) FROM sqlite_master;"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            process.waitUntilExit()
            XCTAssertNotEqual(process.terminationStatus, 0, "Plain system sqlite3 must not read \(url.lastPathComponent)")
        }
    }

    func testTruncatedBackupRejected() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-truncate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let backupURL = tempDir.appendingPathComponent("truncated.arahbackup")
        let passphrase = SensitiveBytes(Array("dua belas karakter aman!".utf8))
        defer { passphrase.clear() }

        let conn = try SQLCipherConnection.open(url: backupURL, key: .passphrase(passphrase))
        try conn.execute("CREATE TABLE t (id TEXT PRIMARY KEY, v TEXT NOT NULL);")
        try conn.execute("INSERT INTO t (id, v) VALUES (?, ?);", bindings: [.text("a"), .text(String(repeating: "x", count: 8000))])
        conn.close()

        let originalData = try Data(contentsOf: backupURL)
        let truncated = originalData.prefix(max(512, originalData.count / 2))
        try truncated.write(to: backupURL)

        XCTAssertThrowsError(try SQLCipherConnection.open(url: backupURL, key: .passphrase(passphrase), readOnly: true))
    }

    func testInvalidBookmarkFailsGracefully() {
        let service = SecurityScopedBookmarkService()
        XCTAssertThrowsError(try service.resolveAndInspect(bookmarkData: Data("not-a-bookmark".utf8))) { error in
            XCTAssertTrue(error.localizedDescription.contains("Missing on this Mac"))
        }
    }

    func testKeychainErrorMappingCoversSigningAndCancel() {
        XCTAssertEqual(KeychainError.map(errSecMissingEntitlement, context: "read"), .missingEntitlement(errSecMissingEntitlement))
        XCTAssertEqual(KeychainError.map(errSecUserCanceled, context: "read"), .userCanceled)
        XCTAssertEqual(KeychainError.map(OSStatus(LAError.userCancel.rawValue), context: "read"), .userCanceled)
        XCTAssertEqual(KeychainError.map(errSecItemNotFound, context: "read"), .itemNotFound)
        let message = KeychainError.missingEntitlement(errSecMissingEntitlement).localizedDescription
        XCTAssertTrue(message.contains("-34018") || message.contains("errSecMissingEntitlement"))
    }
}
