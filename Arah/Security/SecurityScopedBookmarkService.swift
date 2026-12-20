import Foundation

struct BookmarkCreationResult: Sendable {
    let bookmarkData: Data
    let displayName: String
    let lastKnownPath: String
}

struct BookmarkResolutionResult: Sendable {
    let url: URL
    let refreshedBookmarkData: Data?
    let fileSizeBytes: Int64?
    let isDirectory: Bool
    let modificationDate: Date?
}

enum BookmarkError: LocalizedError, Sendable {
    case creationFailed(String)
    case missingOrUnresolvable(String)
    case accessDenied(String)

    var errorDescription: String? {
        switch self {
        case .creationFailed(let detail):
            return "Could not create a security-scoped bookmark: \(detail)"
        case .missingOrUnresolvable(let detail):
            return "Missing on this Mac — Relink required. (\(detail))"
        case .accessDenied(let path):
            return "macOS denied sandboxed access to \(path). Please relink this item."
        }
    }
}

/// Creates and resolves macOS app-scoped security-scoped bookmarks for files or folders
/// stored locally or in OneDrive-synced folders.
struct SecurityScopedBookmarkService: Sendable {
    func createBookmark(for url: URL) throws -> BookmarkCreationResult {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: [.nameKey, .isDirectoryKey],
                relativeTo: nil
            )
            let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            return BookmarkCreationResult(
                bookmarkData: data,
                displayName: name,
                lastKnownPath: url.path
            )
        } catch {
            throw BookmarkError.creationFailed(error.localizedDescription)
        }
    }

    /// Resolves a bookmark, checks existence and metadata within a scoped access block,
    /// and returns refreshed bookmark data if macOS flagged the original as stale.
    func resolveAndInspect(bookmarkData: Data) throws -> BookmarkResolutionResult {
        var isStale = false
        let resolvedURL: URL
        do {
            resolvedURL = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            throw BookmarkError.missingOrUnresolvable(error.localizedDescription)
        }

        let accessed = resolvedURL.startAccessingSecurityScopedResource()
        guard accessed else {
            throw BookmarkError.accessDenied(resolvedURL.path)
        }
        defer {
            resolvedURL.stopAccessingSecurityScopedResource()
        }

        guard FileManager.default.fileExists(atPath: resolvedURL.path) else {
            throw BookmarkError.missingOrUnresolvable("File no longer exists at \(resolvedURL.path)")
        }

        let values = try? resolvedURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .contentModificationDateKey])
        let size = values?.fileSize.map { Int64($0) }
        let isDir = values?.isDirectory ?? false
        let modDate = values?.contentModificationDate

        var refreshedData: Data?
        if isStale {
            refreshedData = try? resolvedURL.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: [.nameKey, .isDirectoryKey],
                relativeTo: nil
            )
        }

        return BookmarkResolutionResult(
            url: resolvedURL,
            refreshedBookmarkData: refreshedData,
            fileSizeBytes: size,
            isDirectory: isDir,
            modificationDate: modDate
        )
    }

    /// Executes an action (such as opening or revealing in Finder) while holding
    /// security-scoped access for the exact duration of the closure.
    func withResolvedURL<R>(bookmarkData: Data, _ body: (URL, Data?) throws -> R) throws -> R {
        var isStale = false
        let resolvedURL: URL
        do {
            resolvedURL = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            throw BookmarkError.missingOrUnresolvable(error.localizedDescription)
        }

        guard resolvedURL.startAccessingSecurityScopedResource() else {
            throw BookmarkError.accessDenied(resolvedURL.path)
        }
        defer {
            resolvedURL.stopAccessingSecurityScopedResource()
        }

        guard FileManager.default.fileExists(atPath: resolvedURL.path) else {
            throw BookmarkError.missingOrUnresolvable("File no longer exists at \(resolvedURL.path)")
        }

        let refreshedData: Data?
        if isStale {
            refreshedData = try? resolvedURL.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: [.nameKey, .isDirectoryKey],
                relativeTo: nil
            )
        } else {
            refreshedData = nil
        }

        return try body(resolvedURL, refreshedData)
    }
}
