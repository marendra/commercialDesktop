# Arah for macOS

A private, local-only native macOS app for morning coffee reflection, annual direction, weekly planning, and Sunday afternoon review. Zero accounts, zero cloud sync, zero telemetry, zero network entitlements.

- **Platform:** macOS 14.0+ (Swift 6 with strict concurrency `complete`, SwiftUI, Observation, AppKit, Security, LocalAuthentication, UserNotifications, SQLCipher 4)
- **Planning Calendar:** Gregorian, fixed `Asia/Jakarta` (WIB, UTC+7), Monday week start, ISO week numbering
- **Bundle ID:** `com.marendra.arah`
- **Backup Format:** `.arahbackup` (portable passphrase-encrypted SQLCipher 4)

## Dependency

- **Package:** [`SQLCipher.swift`](https://github.com/sqlcipher/SQLCipher.swift) (official Zetetic SwiftPM XCFramework)
- **Pinned Version:** `4.22.0` (exact)
- **Git Revision:** `356aa093b6b29a66b015f6adb11cf08663504a48`
- **Checksum:** `6f9bb444b0044ef5d05dd4fdcc85c0b4d4b5ce4ed938d7b6684c6b23fd4d960a`
- **License:** SQLCipher Community Edition Open Source License (BSD-style, Copyright (c) 2025, ZETETIC LLC)
- **Flags:** `SQLITE_HAS_CODEC=1` and `-DSQLITE_HAS_CODEC`. Only `SQLCipher.framework` is linked — verified zero `/usr/lib/libsqlite3.dylib` references in both Debug and Release binaries.

## Signing Setup (Required for Keychain & Touch ID)

`Arah` stores its 32-byte raw vault key in the macOS **data protection Keychain** (`kSecUseDataProtectionKeychain`) with `.userPresence` access control and `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. This requires a valid Apple Development / Developer ID signing identity and Keychain Access Group entitlement (`$(AppIdentifierPrefix)com.marendra.arah`). Ad-hoc signing ("Sign to Run Locally") returns `-34018` (`errSecMissingEntitlement`), which the app detects and displays clearly.

No developer team ID is hardcoded in the project:
1. Open `Arah.xcodeproj`.
2. Select project **Arah** → target **Arah** → **Signing & Capabilities**.
3. Keep **Automatically manage signing** checked and pick your **Team**.
4. Build & Run (`⌘R`).

## Build & Test Commands

```bash
# Regenerate Xcode project from project.yml (if modified)
xcodegen generate

# Run full automated test suite (no Touch ID prompts — uses in-memory test key store)
xcodebuild -project Arah.xcodeproj -scheme Arah -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData \
  CODE_SIGNING_ALLOWED=NO test

# Release build (signed — replace YOUR_TEAM_ID)
xcodebuild -project Arah.xcodeproj -scheme Arah -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData \
  -allowProvisioningUpdates DEVELOPMENT_TEAM=YOUR_TEAM_ID build

# Verify Release binary links only SQLCipher.framework (no system libsqlite3)
otool -L .build/DerivedData/Build/Products/Release/Arah.app/Contents/MacOS/Arah | grep -iE 'sqlite|sqlcipher'
```

## Voice Reflection and Siri

Open **Today → Morning Entry → Voice Reflection**, or choose **Voice Reflection** in the menu bar. Check the date in WIB. The Today screen uses the day you selected, while Siri and the menu bar open today.

1. Press **Record** and allow microphone access. Speak in English. **Stop** lets you edit, and **Stop & Next** moves to the next question. You can also type or skip questions.
2. Choose **Improve My English** to see a proposed rewrite alongside your answer. Check facts and names before choosing **Use Suggestion**. **Restore Original** undoes the accepted wording in the preview. Only the wording you approve is appended.
3. Choose **Review** and check the existing text, additions and date. Uncheck any answer to skip it. Optionally choose one line to open as a task draft.
4. Choose **Apply to Today** (or the displayed date). Arah appends the selected answers and keeps existing goal links. Confirm any task separately in the task editor. Check the save indicator and retry if needed.

Audio is processed locally. Arah does not save recordings. Locking clears any unapproved preview. Microphone access starts only after you press Record. On macOS 26 and later, capture requires an installed English SpeechTranscriber model. On older systems Arah requires local speech recognition support and Speech Recognition permission. Typing remains available without speech. Writing suggestions require an available on-device Apple Intelligence model on macOS 26 or later.

### Siri phrases

Open the signed app once. Try these phrases in Siri or look for Arah in Shortcuts.

- “Start my morning reflection in Arah” or “Morning reflection in Arah”
- “New journal entry in Arah”
- “Add a task in Arah”
- “Open weekly review in Arah”

The shortcuts open screens only. Unlock Arah normally if prompted. Finish any open editor before requesting another destination. Siri uses your system's processing settings. Arah passes no reflection content to the shortcuts.

## Journal and Knowledge Base

Use **Create** to start a task, goal, journal entry or reference.

- **Journal** records what happened on a date. For example, log a client's approval of a pilot as a decision. Morning and review fields autosave across Journal, Today and Review. Use **Save Changes** for standalone entries.
- **Knowledge Base** keeps information you expect to reuse. For example, save the client's approved pricing as a reference and pin it for quick access.

From Journal, choose **Save as Reference** to copy the current text and goals into a new reference. Review the title and save. The original entry stays in place, and the two texts can change independently. Choose **Link Existing Reference** to connect an existing reference without copying it. Open **Related Journal Entries** from a reference to revisit the original context. Unlinking keeps both records.

Vault schema 3 includes these links in encrypted backups. Existing vaults migrate on open, and version 2 backups remain restorable. Older builds cannot open an upgraded vault. Keep a pre-upgrade backup if you need to return to an older build.

## Keyboard Shortcuts

- `⌘0` Dashboard · `⌘1` Today · `⌘2` Week · `⌘3` Goals · `⌘4` Journal · `⌘5` Review · `⌘6` Knowledge Base · `⌘,` Settings
- `⌘N` New Task · `⇧⌘N` New Journal Entry · `⌘K` Quick Find · `⌘L` Lock Vault · `Esc` Cancel Sheet

## Where Your Encrypted Data Lives

- **Active vault pointer (non-secret):** `~/Library/Containers/com.marendra.arah/Data/Library/Application Support/Arah/active-vault.json`
- **Encrypted SQLCipher database:** `~/Library/Containers/com.marendra.arah/Data/Library/Application Support/Arah/vaults/<vault-id>/vault.sqlite`
- **Live vault key:** macOS data protection Keychain (service `com.marendra.arah.vault-key`, account `vault-<vault-id>`, non-synchronizing, Touch ID / system credential protected)
- **Linked local & OneDrive files:** Never copied into the vault. Only app-scoped security-scoped bookmarks, display name, and last known path are stored in SQLCipher.

## Backup, Restore on a New Mac & Rollback

1. **Export:** Open **Settings (`⌘,`) → Export Encrypted Backup…**. Enter a strong passphrase twice (minimum 12 characters; spaces, quotes, and Unicode are preserved verbatim). Arah creates a fresh SQLCipher 4 database (`Arah-YYYY-MM-DD-HHmm.arahbackup`), verifies `cipher_integrity_check`, `integrity_check`, `foreign_key_check`, schema, and exact row counts, then publishes atomically.
2. **Restore (same or new Mac):** Open **Restore from Backup…** from the locked Welcome screen or Settings. Arah opens the backup read-only with extension loading and `trusted_schema` disabled, rejects unexpected triggers/views/tables or newer schema versions, shows a count preview, restores into a separate staging vault with a **new random 32-byte local key** and **new Keychain account**, and atomically swaps `active-vault.json`.
   - Linked files from another Mac appear with **`Missing on this Mac — Relink`** so you can point them to the new local/OneDrive path without crashing or losing the database record.
3. **Rollback:** Restoring keeps your previous vault directory and Keychain key intact. Use **Settings → Roll Back** to return to it, or **Discard Previous** once you have confirmed the restored vault works cleanly.

## Important Warnings

- **Losing both your local Keychain key and a usable backup means permanent data loss.** Arah has no cloud copy, backdoor, or passphrase recovery.
- **Updating the app:** Always install updates signed with the **same Team / signing identity** and bundle ID (`com.marendra.arah`) so macOS continues granting Keychain access to your existing vault key and existing security-scoped bookmarks remain valid.
- **Back up regularly:** Arah reminds you after 7 days without an export (this is a reminder, not an automatic backup).
