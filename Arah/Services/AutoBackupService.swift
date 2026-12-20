import CryptoKit
import Foundation

/// Per-Mac automatic backup configuration (stored locally outside the database; contains ZERO secrets).
/// The backup passphrase lives exclusively in the local Data Protection Keychain under `auto-backup-passphrase.<vaultID>`.
struct AutoBackupConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool = false
    var folderBookmarkData: Data? = nil
    var folderDisplayPath: String? = nil
    var intervalMinutes: Int = 30
    var retentionCount: Int = 10
    var lastAutoBackupAt: Date? = nil
    var lastAutoBackupFileName: String? = nil
    var lastBackedUpContentDigest: String? = nil

    static let allowedIntervals = [15, 30, 60]
    static let allowedRetentions = [5, 10, 20]
    static let filePrefix = "Arah-Auto-"
    static let fileExtension = "muhasabahbackup"

    static func keychainAccount(for vaultID: String) -> String {
        "auto-backup-passphrase.\(vaultID)"
    }
}

enum AutoBackupError: LocalizedError, Sendable {
    case notConfigured
    case passphraseRequired
    case passphraseMismatch
    case passphraseTooShort
    case folderUnavailable(String)
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Automatic backup is not configured yet. Choose a backup folder in Settings."
        case .passphraseRequired:
            return "Enter your backup passphrase in Settings to resume automatic backups."
        case .passphraseMismatch:
            return "The two backup passphrases do not match."
        case .passphraseTooShort:
            return "Backup passphrase must be at least 12 characters."
        case .folderUnavailable(let detail):
            return "Backup folder unavailable (\(detail)). Relink or choose a new folder in Settings."
        case .accessDenied:
            return "Arah could not access the selected backup folder. Please re-select the folder in Settings."
        }
    }
}

enum AutoBackupStatus: Equatable, Sendable {
    case disabled
    case needsPassphrase
    case folderMissing(String)
    case backingUp
    case upToDate
    case pendingChanges
    case failed(String)
}

struct AutoBackupRunResult: Sendable {
    let fileURL: URL
    let fileName: String
    let refreshedBookmark: Data?
    let prunedCount: Int
    let completedAt: Date
}

struct AutoBackupService: Sendable {
    private let configURL: URL
    private let bookmarkService: SecurityScopedBookmarkService

    init(rootDirectory: URL, bookmarkService: SecurityScopedBookmarkService = SecurityScopedBookmarkService()) {
        self.configURL = rootDirectory.appendingPathComponent("auto-backup-config.json")
        self.bookmarkService = bookmarkService
    }

    // MARK: - Config Persistence (non-secret, keyed by vaultID)

    func loadConfig(for vaultID: String) -> AutoBackupConfig {
        let map = loadAllConfigs()
        return map[vaultID] ?? AutoBackupConfig()
    }

    func saveConfig(_ config: AutoBackupConfig, for vaultID: String) throws {
        var map = loadAllConfigs()
        map[vaultID] = config
        let parent = configURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(map)
        try data.write(to: configURL, options: [.atomic])
    }

    private func loadAllConfigs() -> [String: AutoBackupConfig] {
        guard FileManager.default.fileExists(atPath: configURL.path),
              let data = try? Data(contentsOf: configURL)
        else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: AutoBackupConfig].self, from: data)) ?? [:]
    }

    // MARK: - Deterministic Data Digest (survives restarts; ignores preferences.lastSuccessfulExportAt)

    static func computeContentDigest(
        goals: [Goal],
        tasks: [TaskItem],
        series: [TaskSeries],
        entries: [Entry],
        libraryNotes: [LibraryNote],
        entryReferences: [UUID: Set<UUID>],
        linkedFiles: [LinkedFile],
        events: [EventRecord]
    ) -> String {
        func maxMillis(_ dates: [Date]) -> Int64 {
            Int64(((dates.max()?.timeIntervalSince1970) ?? 0) * 1000)
        }
        let refCount = entryReferences.values.reduce(0) { $0 + $1.count }
        let lastEventID = events.last?.id.uuidString ?? "-"
        let parts: [String] = [
            "g:\(goals.count):\(maxMillis(goals.map(\.updatedAt)))",
            "t:\(tasks.count):\(maxMillis(tasks.map(\.updatedAt)))",
            "s:\(series.count):\(maxMillis(series.map(\.updatedAt)))",
            "e:\(entries.count):\(maxMillis(entries.map(\.updatedAt)))",
            "l:\(libraryNotes.count):\(maxMillis(libraryNotes.map(\.updatedAt)))",
            "r:\(refCount)",
            "f:\(linkedFiles.count):\(maxMillis(linkedFiles.map(\.updatedAt)))",
            "v:\(events.count):\(lastEventID)"
        ]
        let payload = Data(parts.joined(separator: "|").utf8)
        let digest = SHA256.hash(data: payload)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Naming & Safe Retention Pruning

    static func backupFileName(for date: Date, calendar: PlanningCalendar = .shared) -> String {
        let day = calendar.localDay(from: date)
        let mins = calendar.localMinutesOfDay(from: date)
        return String(
            format: "%@%04d-%02d-%02d-%02d%02d.%@",
            AutoBackupConfig.filePrefix,
            day.year,
            day.month,
            day.day,
            mins / 60,
            mins % 60,
            AutoBackupConfig.fileExtension
        )
    }

    /// Removes oldest `Arah-Auto-*.muhasabahbackup` files exceeding `keepCount`.
    /// Never deletes manual `Muhasabah-*.muhasabahbackup` or unrelated user files.
    @discardableResult
    static func pruneOldAutoBackups(in directory: URL, keepCount: Int) -> Int {
        guard keepCount > 0 else { return 0 }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        let matching = items.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix(AutoBackupConfig.filePrefix) && name.hasSuffix(".\(AutoBackupConfig.fileExtension)")
        }
        guard matching.count > keepCount else { return 0 }

        // Sort lexicographically descending (YYYY-MM-DD-HHmm timestamp order, deterministic across clouds).
        let sorted = matching.sorted { lhs, rhs in
            if lhs.lastPathComponent != rhs.lastPathComponent {
                return lhs.lastPathComponent > rhs.lastPathComponent
            }
            let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return ld > rd
        }

        var pruned = 0
        for stale in sorted.dropFirst(keepCount) {
            if (try? fm.removeItem(at: stale)) != nil {
                pruned += 1
            }
        }
        return pruned
    }

    // MARK: - Folder Bookmark & Verified Export

    func makeFolderBookmark(for url: URL) throws -> (bookmark: Data, displayPath: String) {
        let created = try bookmarkService.createBookmark(for: url)
        return (created.bookmarkData, url.path)
    }

    /// Exports a verified encrypted snapshot to the bookmarked folder (or an explicit direct URL for tests).
    func runExport(
        from database: VaultDatabase,
        config: AutoBackupConfig,
        passphrase: SensitiveBytes,
        now: Date,
        calendar: PlanningCalendar = .shared,
        directDirectoryOverride: URL? = nil
    ) async throws -> AutoBackupRunResult {
        var refreshedBookmark: Data? = nil
        let targetDir: URL
        var needsStopAccess = false

        if let override = directDirectoryOverride {
            targetDir = override
        } else {
            guard let bookmark = config.folderBookmarkData else {
                throw AutoBackupError.notConfigured
            }
            let resolved: BookmarkResolutionResult
            do {
                resolved = try bookmarkService.resolveAndInspect(bookmarkData: bookmark)
            } catch {
                throw AutoBackupError.folderUnavailable(error.localizedDescription)
            }
            guard resolved.isDirectory else {
                throw AutoBackupError.folderUnavailable("selected path is not a folder")
            }
            targetDir = resolved.url
            refreshedBookmark = resolved.refreshedBookmarkData
            needsStopAccess = targetDir.startAccessingSecurityScopedResource()
        }

        defer {
            if needsStopAccess {
                targetDir.stopAccessingSecurityScopedResource()
            }
        }

        guard FileManager.default.isWritableFile(atPath: targetDir.path) else {
            throw AutoBackupError.accessDenied
        }

        let fileName = Self.backupFileName(for: now, calendar: calendar)
        let destinationURL = targetDir.appendingPathComponent(fileName)

        // Reuse the existing atomic temp-file + read-only verify + row-count check export pipeline.
        try await BackupService.exportBackup(from: database, to: destinationURL, passphrase: passphrase)

        let pruned = Self.pruneOldAutoBackups(in: targetDir, keepCount: max(1, config.retentionCount))

        return AutoBackupRunResult(
            fileURL: destinationURL,
            fileName: fileName,
            refreshedBookmark: refreshedBookmark,
            prunedCount: pruned,
            completedAt: now
        )
    }
}
