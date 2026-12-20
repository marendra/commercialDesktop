import Foundation
import LocalAuthentication
import Security

enum KeychainError: LocalizedError, Sendable, Equatable {
    case missingEntitlement(OSStatus)
    case userCanceled
    case itemNotFound
    case duplicateItem
    case interactionNotAllowed(OSStatus)
    case temporarilyUnavailable(OSStatus)
    case accessControlCreationFailed(String)
    case unexpectedData
    case osStatus(OSStatus, String)

    var errorDescription: String? {
        switch self {
        case .missingEntitlement(let status):
            return """
            Keychain access failed with errSecMissingEntitlement (\(status)). \
            The macOS data protection Keychain (kSecUseDataProtectionKeychain) requires a valid \
            code-signing identity and Keychain Access Group entitlement. Ad-hoc signing \
            ("Sign to Run Locally") is not sufficient. Open Arah.xcodeproj, select your \
            Apple Development team under Signing & Capabilities, and rebuild.
            """
        case .userCanceled:
            return "Authentication was canceled. The vault remains locked."
        case .itemNotFound:
            return "No Keychain key was found for this vault account."
        case .duplicateItem:
            return "A Keychain item already exists for this vault account."
        case .interactionNotAllowed(let status):
            return "Keychain interaction is currently unavailable (\(status)). Unlock your Mac and try again."
        case .temporarilyUnavailable(let status):
            return "The Keychain is temporarily unavailable (\(status)). Please retry."
        case .accessControlCreationFailed(let detail):
            return "Could not create user-presence Keychain access control: \(detail)"
        case .unexpectedData:
            return "The Keychain returned unexpected data format."
        case .osStatus(let status, let context):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
            return "Keychain error during \(context): \(message) (OSStatus \(status))."
        }
    }

    static func map(_ status: OSStatus, context: String) -> KeychainError {
        switch status {
        case errSecMissingEntitlement:
            return .missingEntitlement(status)
        case errSecUserCanceled, OSStatus(LAError.userCancel.rawValue), OSStatus(LAError.appCancel.rawValue), OSStatus(LAError.systemCancel.rawValue):
            return .userCanceled
        case errSecItemNotFound:
            return .itemNotFound
        case errSecDuplicateItem:
            return .duplicateItem
        case errSecInteractionNotAllowed:
            return .interactionNotAllowed(status)
        case errSecNotAvailable, errSecAuthFailed:
            return .temporarilyUnavailable(status)
        default:
            return .osStatus(status, context)
        }
    }
}

/// Manages non-synchronizing vault keys in the macOS data protection Keychain
/// protected by `.userPresence` and `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
struct KeychainVaultKeyStore: Sendable {
    static let productionService = "com.marendra.arah.vault-key"
    static let phase1ProbeService = "com.marendra.arah.phase1-probe"

    let service: String

    init(service: String = KeychainVaultKeyStore.productionService) {
        self.service = service
    }

    func saveKey(_ key: SensitiveBytes, account: String, label: String = "Arah Vault Key") throws {
        try saveKey(key, account: account, label: label, requireUserPresence: true)
    }

    func saveKey(
        _ key: SensitiveBytes,
        account: String,
        label: String,
        requireUserPresence: Bool
    ) throws {
        let secretData = key.copyData()
        defer {
            var mutable = secretData
            mutable.resetBytes(in: 0..<mutable.count)
        }

        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: false,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrLabel: label,
            kSecValueData: secretData
        ]

        if requireUserPresence {
            var cfError: Unmanaged<CFError>?
            guard let accessControl = SecAccessControlCreateWithFlags(
                kCFAllocatorDefault,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                .userPresence,
                &cfError
            ) else {
                let description = cfError?.takeRetainedValue().localizedDescription ?? "unknown"
                throw KeychainError.accessControlCreationFailed(description)
            }
            query[kSecAttrAccessControl] = accessControl
        } else {
            // Strictly for auxiliary auto-backup passphrase ONLY (never for the live vault key).
            // Live vault unlock still requires Touch ID (.userPresence); this avoids a second prompt.
            query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        }

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.map(status, context: "saveKey")
        }
    }

    /// Reads an auxiliary passphrase item without triggering a second Touch ID prompt.
    /// Never used for the live vault key (`readKey(account:reason:)`).
    func readAuxiliarySecret(account: String) throws -> SensitiveBytes {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: false,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            throw KeychainError.map(status, context: "readAuxiliarySecret")
        }
        guard var data = result as? Data else {
            throw KeychainError.unexpectedData
        }
        let sensitive = SensitiveBytes(data: data)
        data.resetBytes(in: 0..<data.count)
        return sensitive
    }

    /// Reads the secret using a fresh `LAContext` so macOS handles Touch ID or system credential
    /// fallback directly without double prompting. Caller is responsible for invalidating the
    /// context or letting this function invalidate it right after reading.
    func readKey(account: String, reason: String) throws -> SensitiveBytes {
        let context = LAContext()
        context.localizedReason = reason
        defer {
            context.invalidate()
        }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: false,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecUseAuthenticationContext: context
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            throw KeychainError.map(status, context: "readKey")
        }
        guard var data = result as? Data else {
            throw KeychainError.unexpectedData
        }
        let sensitive = SensitiveBytes(data: data)
        data.resetBytes(in: 0..<data.count)
        return sensitive
    }

    func deleteKey(account: String) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: false,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.map(status, context: "deleteKey")
        }
    }
}
