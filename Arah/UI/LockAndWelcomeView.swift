import SwiftUI

struct LockAndWelcomeView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: iconName)
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(titleText)
                    .font(.largeTitle.weight(.semibold))
                Text(subtitleText)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            if let message = store.lockMessage ?? detailError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.callout)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: 500, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }

            actionButtons

            Spacer()

            Text("Local-only · SQLCipher 4 encrypted · No cloud sync or telemetry")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var iconName: String {
        switch store.authState {
        case .firstLaunch: return "compass.drawing"
        case .locked, .unlocking: return "lock.shield"
        case .missingEntitlement: return "signature"
        case .missingKey: return "key.slash"
        case .corruptVault, .missingVaultFile: return "exclamationmark.shield"
        case .unlocked: return "lock.open"
        }
    }

    private var iconColor: Color {
        switch store.authState {
        case .firstLaunch, .locked, .unlocking, .unlocked: return .teal
        case .missingEntitlement, .missingKey, .corruptVault, .missingVaultFile: return .orange
        }
    }

    private var titleText: String {
        switch store.authState {
        case .firstLaunch: return "Welcome to Arah"
        case .locked, .unlocking: return "Arah is Locked"
        case .missingEntitlement: return "Signing Required"
        case .missingKey: return "Vault Key Not Found"
        case .corruptVault: return "Vault Could Not Open"
        case .missingVaultFile: return "Vault File Missing"
        case .unlocked: return "Unlocked"
        }
    }

    private var subtitleText: String {
        switch store.authState {
        case .firstLaunch:
            return "A quiet, encrypted space for your morning reflection, annual direction, and weekly review."
        case .locked:
            return "Authenticate with Touch ID or your Mac login password to open your encrypted vault."
        case .unlocking:
            return "Waiting for macOS authentication…"
        case .missingEntitlement:
            return "Open Arah.xcodeproj in Xcode, choose your Apple Development team under Signing & Capabilities, and rebuild."
        case .missingKey:
            return "The Keychain key for this vault is missing on this Mac. You can retry or restore from an encrypted backup."
        case .corruptVault:
            return "The vault file could not be decrypted or failed integrity verification. Your existing file has not been modified."
        case .missingVaultFile:
            return "The vault pointer exists, but the encrypted database file is missing. Restore from a backup or locate your previous vault."
        case .unlocked:
            return ""
        }
    }

    private var detailError: String? {
        switch store.authState {
        case .missingEntitlement(let s), .missingKey(let s), .corruptVault(let s), .missingVaultFile(let s):
            return s
        default:
            return nil
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch store.authState {
        case .firstLaunch:
            HStack(spacing: 12) {
                Button {
                    store.createVault()
                } label: {
                    Label("Create Encrypted Vault", systemImage: "lock.fill")
                        .frame(minWidth: 190)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    store.showRestoreBackupSheet = true
                } label: {
                    Label("Restore from Backup…", systemImage: "arrow.counterclockwise")
                }
                .controlSize(.large)
            }

        case .locked:
            HStack(spacing: 12) {
                Button {
                    store.unlockVault()
                } label: {
                    Label("Unlock Vault", systemImage: "touchid")
                        .frame(minWidth: 160)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)

                Button {
                    store.showRestoreBackupSheet = true
                } label: {
                    Label("Restore from Backup…", systemImage: "arrow.counterclockwise")
                }
                .controlSize(.large)
            }

        case .unlocking:
            ProgressView()
                .controlSize(.regular)

        case .missingEntitlement, .missingKey, .corruptVault, .missingVaultFile:
            HStack(spacing: 12) {
                Button {
                    store.unlockVault()
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    store.showRestoreBackupSheet = true
                } label: {
                    Label("Restore from Backup…", systemImage: "arrow.counterclockwise")
                }
                .controlSize(.large)

                if store.activePointer?.previousVaultID != nil {
                    Button("Roll Back to Previous Vault") {
                        Task { await store.rollbackToPreviousVault() }
                    }
                    .controlSize(.large)
                }
            }

        case .unlocked:
            EmptyView()
        }
    }
}
