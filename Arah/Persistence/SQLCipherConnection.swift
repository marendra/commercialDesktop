import Foundation
import SQLCipher

enum SQLCipherError: LocalizedError, Sendable {
    case encryptionUnavailable
    case unsupportedCipherVersion(String)
    case openFailed(code: Int32, message: String)
    case keyFailed(code: Int32, message: String)
    case invalidKeyOrCorrupt(code: Int32, message: String)
    case sqlFailed(code: Int32, message: String, sql: String)
    case integrityCheckFailed(String)
    case foreignKeyCheckFailed(String)
    case emptyPassphrase
    case databaseClosed

    var errorDescription: String? {
        switch self {
        case .encryptionUnavailable:
            return "SQLCipher encryption is unavailable (PRAGMA cipher_version returned empty). Refusing to proceed with unencrypted storage."
        case .unsupportedCipherVersion(let version):
            return "Unsupported SQLCipher version '\(version)'. Expected SQLCipher 4.x."
        case .openFailed(let code, let message):
            return "Failed to open encrypted database (\(code)): \(message)"
        case .keyFailed(let code, let message):
            return "Failed to apply database key (\(code)): \(message)"
        case .invalidKeyOrCorrupt(let code, let message):
            return "Database could not be decrypted with the provided key or passphrase, or the file is corrupt (\(code)): \(message)"
        case .sqlFailed(let code, let message, _):
            // Never include SQL arguments or user text in errors.
            return "Database operation failed (\(code)): \(message)"
        case .integrityCheckFailed(let detail):
            return "Database integrity check failed: \(detail)"
        case .foreignKeyCheckFailed(let detail):
            return "Database foreign key check failed: \(detail)"
        case .emptyPassphrase:
            return "Passphrase cannot be empty."
        case .databaseClosed:
            return "Database connection is closed."
        }
    }
}

enum SQLiteValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

enum SQLCipherKeyMaterial: Sendable {
    /// 32-byte random key encoded as SQLCipher raw key `x'<64 hex chars>'`.
    case rawKey(SensitiveBytes)
    /// Exact UTF-8 passphrase bytes (never trimmed or altered).
    case passphrase(SensitiveBytes)
}

struct SQLCipherRuntimeInfo: Sendable, Equatable {
    let cipherVersion: String
    let sqliteVersion: String
    let cipherProvider: String
    let kdfIter: Int64
    let pageSize: Int64
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Direct, minimal Swift 6 wrapper around the official `SQLCipher.swift` (Zetetic) C API.
/// Not Sendable by design: confine each instance to a single actor or isolated execution context.
final class SQLCipherConnection {
    private var db: OpaquePointer?
    private(set) var runtimeInfo: SQLCipherRuntimeInfo?

    deinit {
        close()
    }

    var isOpen: Bool {
        db != nil
    }

    /// Opens an encrypted SQLCipher 4 database and immediately verifies both the active
    /// SQLCipher runtime and the supplied key via a forced schema read.
    static func open(
        url: URL,
        key: SQLCipherKeyMaterial,
        readOnly: Bool = false,
        createIfMissing: Bool = true
    ) throws -> SQLCipherConnection {
        let connection = SQLCipherConnection()
        let flags: Int32
        if readOnly {
            flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        } else if createIfMissing {
            flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        } else {
            flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        }

        var handle: OpaquePointer?
        let openResult = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard openResult == SQLITE_OK, let openedDB = handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown open error"
            if let handle { sqlite3_close_v2(handle) }
            throw SQLCipherError.openFailed(code: openResult, message: msg)
        }
        connection.db = openedDB

        do {
            // Ensure extension loading is disabled on every connection.
            sqlite3_enable_load_extension(openedDB, 0)

            // Verify SQLCipher is actually linked before touching schema or keys.
            let cipherVersion = try connection.querySingleString("PRAGMA cipher_version;") ?? ""
            guard !cipherVersion.isEmpty else {
                throw SQLCipherError.encryptionUnavailable
            }
            guard cipherVersion.hasPrefix("4.") else {
                throw SQLCipherError.unsupportedCipherVersion(cipherVersion)
            }

            // Apply key material using sqlite3_key_v2 (never concatenated into SQL).
            try connection.applyKey(key)

            // Fail closed on untrusted/wrong key with an actual schema read.
            do {
                _ = try connection.querySingleInt64("SELECT count(*) FROM sqlite_master;")
            } catch let error as SQLCipherError {
                if case .sqlFailed(let code, let message, _) = error {
                    throw SQLCipherError.invalidKeyOrCorrupt(code: code, message: message)
                }
                throw error
            }

            // Security & consistency pragmas on every connection.
            try connection.execute("PRAGMA trusted_schema = OFF;")
            try connection.execute("PRAGMA foreign_keys = ON;")
            try connection.execute("PRAGMA temp_store = MEMORY;")
            if !readOnly {
                try connection.execute("PRAGMA journal_mode = DELETE;")
            }

            let sqliteVersion = String(cString: sqlite3_libversion())
            let cipherProvider = (try? connection.querySingleString("PRAGMA cipher_provider;")) ?? "unknown"
            let kdfIter = (try? connection.querySingleInt64("PRAGMA kdf_iter;")) ?? 0
            let pageSize = (try? connection.querySingleInt64("PRAGMA cipher_page_size;")) ?? 0

            connection.runtimeInfo = SQLCipherRuntimeInfo(
                cipherVersion: cipherVersion,
                sqliteVersion: sqliteVersion,
                cipherProvider: cipherProvider,
                kdfIter: kdfIter,
                pageSize: pageSize
            )
            return connection
        } catch {
            connection.close()
            throw error
        }
    }

    func close() {
        guard let handle = db else { return }
        sqlite3_close_v2(handle)
        db = nil
    }

    private func applyKey(_ key: SQLCipherKeyMaterial) throws {
        guard let db else { throw SQLCipherError.databaseClosed }

        let status: Int32
        switch key {
        case .rawKey(let bytes):
            status = try bytes.withSQLCipherRawKeyBytes { raw in
                sqlite3_key_v2(db, "main", raw.baseAddress, Int32(raw.count))
            }
        case .passphrase(let bytes):
            guard bytes.count > 0 else { throw SQLCipherError.emptyPassphrase }
            status = bytes.withUnsafeBytes { raw in
                sqlite3_key_v2(db, "main", raw.baseAddress, Int32(raw.count))
            }
        }

        guard status == SQLITE_OK else {
            throw SQLCipherError.keyFailed(code: status, message: String(cString: sqlite3_errmsg(db)))
        }
    }

    func execute(_ sql: String, bindings: [SQLiteValue] = []) throws {
        guard let db else { throw SQLCipherError.databaseClosed }

        var statement: OpaquePointer?
        let prepStatus = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepStatus == SQLITE_OK, let stmt = statement else {
            throw SQLCipherError.sqlFailed(
                code: prepStatus,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        defer { sqlite3_finalize(stmt) }

        try bind(bindings, to: stmt, db: db, sql: sql)

        while true {
            let stepStatus = sqlite3_step(stmt)
            if stepStatus == SQLITE_DONE {
                break
            } else if stepStatus == SQLITE_ROW {
                continue
            } else {
                throw SQLCipherError.sqlFailed(
                    code: stepStatus,
                    message: String(cString: sqlite3_errmsg(db)),
                    sql: sql
                )
            }
        }
    }

    func executeScript(_ sql: String) throws {
        guard let db else { throw SQLCipherError.databaseClosed }
        var errMsg: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if status != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errMsg)
            throw SQLCipherError.sqlFailed(code: status, message: message, sql: "<script>")
        }
    }

    func query(_ sql: String, bindings: [SQLiteValue] = []) throws -> [[SQLiteValue]] {
        guard let db else { throw SQLCipherError.databaseClosed }

        var statement: OpaquePointer?
        let prepStatus = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepStatus == SQLITE_OK, let stmt = statement else {
            throw SQLCipherError.sqlFailed(
                code: prepStatus,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        defer { sqlite3_finalize(stmt) }

        try bind(bindings, to: stmt, db: db, sql: sql)

        var rows: [[SQLiteValue]] = []
        let columnCount = sqlite3_column_count(stmt)
        while true {
            let stepStatus = sqlite3_step(stmt)
            if stepStatus == SQLITE_ROW {
                var row: [SQLiteValue] = []
                row.reserveCapacity(Int(columnCount))
                for col in 0..<columnCount {
                    switch sqlite3_column_type(stmt, col) {
                    case SQLITE_NULL:
                        row.append(.null)
                    case SQLITE_INTEGER:
                        row.append(.integer(sqlite3_column_int64(stmt, col)))
                    case SQLITE_FLOAT:
                        row.append(.real(sqlite3_column_double(stmt, col)))
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(stmt, col) {
                            let len = Int(sqlite3_column_bytes(stmt, col))
                            let data = Data(bytes: ptr, count: len)
                            row.append(.text(String(decoding: data, as: UTF8.self)))
                        } else {
                            row.append(.text(""))
                        }
                    case SQLITE_BLOB:
                        let len = Int(sqlite3_column_bytes(stmt, col))
                        if len > 0, let ptr = sqlite3_column_blob(stmt, col) {
                            row.append(.blob(Data(bytes: ptr, count: len)))
                        } else {
                            row.append(.blob(Data()))
                        }
                    default:
                        row.append(.null)
                    }
                }
                rows.append(row)
            } else if stepStatus == SQLITE_DONE {
                break
            } else {
                throw SQLCipherError.sqlFailed(
                    code: stepStatus,
                    message: String(cString: sqlite3_errmsg(db)),
                    sql: sql
                )
            }
        }
        return rows
    }

    func querySingleString(_ sql: String, bindings: [SQLiteValue] = []) throws -> String? {
        let rows = try query(sql, bindings: bindings)
        guard let first = rows.first?.first else { return nil }
        if case .text(let value) = first { return value }
        return nil
    }

    func querySingleInt64(_ sql: String, bindings: [SQLiteValue] = []) throws -> Int64? {
        let rows = try query(sql, bindings: bindings)
        guard let first = rows.first?.first else { return nil }
        if case .integer(let value) = first { return value }
        return nil
    }

    func userVersion() throws -> Int64 {
        try querySingleInt64("PRAGMA user_version;") ?? 0
    }

    func setUserVersion(_ version: Int64) throws {
        try execute("PRAGMA user_version = \(version);")
    }

    func verifyIntegrity() throws {
        let cipherChecks = try query("PRAGMA cipher_integrity_check;")
        if !cipherChecks.isEmpty {
            let messages = cipherChecks.compactMap { row -> String? in
                if case .text(let msg) = row.first { return msg }
                return nil
            }
            throw SQLCipherError.integrityCheckFailed("cipher_integrity_check: \(messages.joined(separator: "; "))")
        }

        let integrity = try querySingleString("PRAGMA integrity_check;") ?? ""
        guard integrity.lowercased() == "ok" else {
            throw SQLCipherError.integrityCheckFailed("integrity_check: \(integrity)")
        }

        let fkErrors = try query("PRAGMA foreign_key_check;")
        if !fkErrors.isEmpty {
            throw SQLCipherError.foreignKeyCheckFailed("Found \(fkErrors.count) foreign key violation(s).")
        }
    }

    func transaction<R>(_ body: () throws -> R) throws -> R {
        try execute("BEGIN IMMEDIATE;")
        do {
            let result = try body()
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func bind(_ bindings: [SQLiteValue], to stmt: OpaquePointer, db: OpaquePointer, sql: String) throws {
        for (index, value) in bindings.enumerated() {
            let col = Int32(index + 1)
            let status: Int32
            switch value {
            case .null:
                status = sqlite3_bind_null(stmt, col)
            case .integer(let v):
                status = sqlite3_bind_int64(stmt, col, v)
            case .real(let v):
                status = sqlite3_bind_double(stmt, col, v)
            case .text(let v):
                let utf8 = Array(v.utf8)
                status = utf8.withUnsafeBufferPointer { buffer in
                    sqlite3_bind_text(stmt, col, buffer.baseAddress?.withMemoryRebound(to: CChar.self, capacity: buffer.count) { $0 }, Int32(buffer.count), sqliteTransient)
                }
            case .blob(let data):
                if data.isEmpty {
                    status = sqlite3_bind_zeroblob(stmt, col, 0)
                } else {
                    status = data.withUnsafeBytes { raw in
                        sqlite3_bind_blob(stmt, col, raw.baseAddress, Int32(raw.count), sqliteTransient)
                    }
                }
            }
            guard status == SQLITE_OK else {
                throw SQLCipherError.sqlFailed(
                    code: status,
                    message: String(cString: sqlite3_errmsg(db)),
                    sql: sql
                )
            }
        }
    }
}
