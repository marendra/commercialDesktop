import Darwin
import Foundation
import Security

/// Holds sensitive key bytes in memory and zeroes them on explicit clear or deallocation.
/// Note: Swift value copies of `Data` cannot be guaranteed wiped everywhere, so pass this
/// reference wrapper and keep raw material scoped as tightly as possible.
final class SensitiveBytes: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [UInt8]
    private var isCleared = false

    init(_ bytes: [UInt8]) {
        self.buffer = bytes
    }

    convenience init(data: Data) {
        self.init(Array(data))
    }

    deinit {
        clear()
    }

    var count: Int {
        lock.withLock { buffer.count }
    }

    static func random(byteCount: Int = 32) throws -> SensitiveBytes {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        guard status == errSecSuccess else {
            throw SensitiveBytesError.randomGenerationFailed(status)
        }
        return SensitiveBytes(bytes)
    }

    func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try lock.withLock {
            try buffer.withUnsafeBytes(body)
        }
    }

    /// Produces a SQLCipher raw key byte representation: `x'<64 lowercase hex chars>'`.
    /// Passing this directly to `sqlite3_key_v2` avoids PBKDF2 stretching and SQL concatenation.
    func withSQLCipherRawKeyBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) throws -> R {
        try lock.withLock {
            guard !isCleared, buffer.count == 32 else {
                throw SensitiveBytesError.invalidRawKeyLength(buffer.count)
            }
            var asciiBytes = [UInt8]()
            asciiBytes.reserveCapacity(67)
            asciiBytes.append(UInt8(ascii: "x"))
            asciiBytes.append(UInt8(ascii: "'"))
            let hexAlphabet = Array("0123456789abcdef".utf8)
            for byte in buffer {
                asciiBytes.append(hexAlphabet[Int(byte >> 4)])
                asciiBytes.append(hexAlphabet[Int(byte & 0x0F)])
            }
            asciiBytes.append(UInt8(ascii: "'"))
            defer {
                Self.zero(&asciiBytes)
            }
            return try asciiBytes.withUnsafeBytes(body)
        }
    }

    func copyData() -> Data {
        lock.withLock { Data(buffer) }
    }

    func clear() {
        lock.withLock {
            Self.zero(&buffer)
            isCleared = true
        }
    }

    private static func zero(_ bytes: inout [UInt8]) {
        guard !bytes.isEmpty else { return }
        bytes.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                _ = memset_s(base, raw.count, 0, raw.count)
            }
        }
        bytes.removeAll(keepingCapacity: false)
    }
}

enum SensitiveBytesError: LocalizedError, Sendable {
    case randomGenerationFailed(OSStatus)
    case invalidRawKeyLength(Int)

    var errorDescription: String? {
        switch self {
        case .randomGenerationFailed(let status):
            return "Failed to generate cryptographically secure random bytes (OSStatus \(status))."
        case .invalidRawKeyLength(let count):
            return "Expected a 32-byte raw vault key, got \(count) bytes."
        }
    }
}
