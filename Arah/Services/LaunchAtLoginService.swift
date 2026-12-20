import Foundation
import ServiceManagement

enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case notFound

    var label: String {
        switch self {
        case .enabled: return "Enabled"
        case .disabled: return "Off"
        case .requiresApproval: return "Approval needed in System Settings → Login Items"
        case .notFound: return "Move signed Arah.app to /Applications to enable"
        }
    }
}

/// Manages opt-in macOS Launch at Login registration via `SMAppService.mainApp`.
/// Never silently registers from temporary DerivedData builds or modifies Login Items without user action.
enum LaunchAtLoginService {
    static var currentStatus: LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .notRegistered: return .disabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        @unknown default: return .disabled
        }
    }

    static func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginStatus {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        return currentStatus
    }
}
