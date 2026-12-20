# Arah for macOS — Build Documentation

**Arah** (Bahasa Indonesia: *direction*) is a private, local-only native macOS app for morning coffee reflection, annual direction, weekly planning, Sunday afternoon review, and reusable cross-year reference notes (such as client GSAs and playbooks).

- **Platform:** macOS 14.0+ (built & verified on macOS 27.3, Xcode 27.3, Swift 6.4.4)
- **Language & Concurrency:** Swift 6 with `SWIFT_STRICT_CONCURRENCY = complete`
- **Bundle Identifier:** `com.marendra.arah` (tests: `com.marendra.arah.tests`)
- **Backup Format:** `.arahbackup` (portable passphrase-encrypted SQLCipher 4)
- **Current Schema Version:** `3` (auto-migrates `v1 → v2 → v3`)
- **App Icon:** Deep-teal squircle with faceted off-white direction arrow and muted gold pivot dot (`Arah/Assets.xcassets/AppIcon.appiconset`, compiled as `AppIcon.icns`)

---

## 1. Design Principles & Non-Goals

- **Local processing** — Arah has no network entitlements. Voice transcription and optional English suggestions use local Apple models. Invoking Siri is optional and subject to system settings. Shortcuts route to screens without passing private text.
- **Unicode-ready:** English UI with full Unicode support including Bahasa Indonesia.
- **Fixed planning zone:** Gregorian calendar fixed to `Asia/Jakarta` (WIB, UTC+7), Monday week start, ISO 8601 week numbering. Civil dates stored as `YYYY-MM-DD`; instants stored as UTC ISO 8601.
- **Fail-closed security:** Never silently falls back to plaintext SQLite or unprotected Keychain storage, and never modifies/recreates an unreadable existing vault.
- **Link, never copy:** Local and OneDrive files remain in place via macOS app-scoped security-scoped bookmarks.

---

## 2. Tech Stack, Dependency & Entitlements

### Frameworks
`SwiftUI`, `Observation`, `AppKit`, `Security`, `LocalAuthentication`, `UserNotifications`, `SQLCipher`

### Pinned Dependency
- **Package:** [`SQLCipher.swift`](https://github.com/sqlcipher/SQLCipher.swift) (official Zetetic SwiftPM binary XCFramework)
- **Pinned Version:** `4.22.0` (exact)
- **Git Revision:** `356aa093b6b29a66b015f6adb11cf08663504a48`
- **Checksum:** `6f9bb444b0044ef5d05dd4fdcc85c0b4d4b5ce4ed938d7b6684c6b23fd4d960a`
- **License:** SQLCipher Community Edition Open Source License (BSD-style, Copyright (c) 2025, ZETETIC LLC)
- **Build Flags:** `SQLITE_HAS_CODEC=1` (preprocessor) and `-DSQLITE_HAS_CODEC` (Swift)
- **Symbol Isolation:** Verified via `otool -L` and `nm -u` — both Debug and Release binaries link `@rpath/SQLCipher.framework/Versions/A/SQLCipher` exclusively with **zero `/usr/lib/libsqlite3.dylib`** references.

### Entitlements (`Arah/Arah.entitlements`)
- `com.apple.security.app-sandbox`: `true`
- `com.apple.security.files.user-selected.read-write`: `true`
- `com.apple.security.files.bookmarks.app-scope`: `true`
- `keychain-access-groups`: `$(AppIdentifierPrefix)com.marendra.arah`
- Microphone and audio input entitlements support user-initiated recordings in the sandbox and hardened runtime. Usage descriptions live in Arah/Info.plist.
- **Network entitlements:** None (omitted intentionally)

### Project Generation
- `project.yml` (XcodeGen) generates `Arah.xcodeproj` with shared scheme `Arah`, App Sandbox, Hardened Runtime, and **no hardcoded `DEVELOPMENT_TEAM`**.

---

## 3. Architecture & File Map

```mermaid
flowchart TB
    UI["SwiftUI Views (Arah/UI)"] --> Store["AppStore (@MainActor @Observable)"]
    Store --> Domain["Domain Logic (Arah/Domain)"]
    Store --> Services["LockMonitor & Notifications (Arah/Services)"]
    Store --> Security["Keychain, SensitiveBytes & Bookmarks (Arah/Security)"]
    Store --> Manager["VaultManager (Arah/Persistence)"]
    Manager --> DB["VaultDatabase (actor)"]
    DB --> Cipher["SQLCipherConnection (SQLCipher 4 C API)"]
    Store --> Backup["BackupService (.arahbackup)"]
    Backup --> Cipher
```

### `Arah/App/`
- `ArahShortcuts.swift` — Four foreground App Intents and a main-window router. A pending destination waits for authentication and draft recovery.
- `VoiceReflection.swift` — Tracks the three answers, recording state, re-recording, suggestions and approval. Checks session identity, day and existing draft snapshots before appending.
- `ArahApp.swift` — App entry point, window sizing (`1150 × 760` default, `900 × 600` min), keyboard shortcuts and menus.
- `AppStore.swift` — Central `@MainActor @Observable` state coordinator: auth state machine, session generation guard, immediate lock wipe, 400ms debounced draft autosave with monotonic revision tracking, CRUD dispatch, linked-file operations, backup/restore/rollback orchestration, and `urgentTasks` helper.

### `Arah/Domain/`
- `PlanningCalendar.swift` — `LocalDay`, `DateRange`, `ISOWeekIdentifier`, injectable `PlanningClock`, fixed `Asia/Jakarta` Gregorian calendar arithmetic (leap days, ISO W53, midnight boundaries), and `UTCInstantCoder`.
- `Models.swift` — All value types: `Goal`, `GoalLevel`, `GoalState`, `ProgressMode`, `GoalProgressSnapshot`, `TaskItem`, `TaskState`, `TaskSeries`, `RecurrencePattern`, `Entry`, `EntryType`, `LibraryNote`, `LinkedFile`, `EventRecord`, `VaultMetadata`, `AppPreferences`, `QuickFindResult`, `BackupPreview`, `ActiveVaultPointer`.
- `DomainLogic.swift` — Pure deterministic business rules:
  - `GoalHierarchy`: cycle/self-parent rejection, level ordering (`Vision > Year > Quarter > Month > Week`), period overlap check, subtree move path preview, open-descendant count.
  - `ProgressCalculator`: manual percent/value clamping, automatic equal-weight mean of direct unarchived child goals (including paused) + direct uncanceled tasks, empty `No items` rule, `100% · Confirm`, explicit completion/reopen, and 7-full-planning-day `Needs attention` check.
  - `SchedulingLogic`: time validation, overlap detection (adjacent blocks valid), 15-min drag snap, overdue by `dueDay`, out-of-period warning, carryover list, and **`urgentTasks(today:limit:5)`** ranking.
  - `RecurrenceEngine`: `daily`, `weekdays`, and selected-weekday `weekly` lazy occurrence generation through visible range + 30 days.

### `Arah/Security/`
- `SensitiveBytes.swift` — Zeroizable secret buffer (`memset_s`), 32-byte `SecRandomCopyBytes` generator, and SQLCipher raw key encoder (`x'<64 lowercase hex>'`).
- `KeychainStore.swift` — `kSecUseDataProtectionKeychain`, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, `kSecAttrSynchronizable = false`, `.userPresence`, fresh `LAContext`, explicit mapping for `-34018` (`errSecMissingEntitlement`), user cancel, missing item, unavailable, and interaction-not-allowed.
- `SecurityScopedBookmarkService.swift` — App-scoped bookmark creation, resolution, stale-bookmark refresh, scoped access guards (`start/stopAccessingSecurityScopedResource`), and graceful missing-file errors.

### `Arah/Persistence/`
- `SQLCipherConnection.swift` — Direct Swift 6 wrapper over SQLCipher C API (`sqlite3_key_v2` with zero SQL concatenation, `sqlite3_enable_load_extension(db, 0)`, `PRAGMA cipher_version` 4.x gate, forced schema read, `trusted_schema = OFF`, `foreign_keys = ON`, `temp_store = MEMORY`, `journal_mode = DELETE`, bound parameters, `cipher_integrity_check`, `integrity_check`, `foreign_key_check`).
- `VaultSchema.swift` — Schema `v1`, `v1 → v2 → v3` migration, untrusted backup validator (rejects triggers, views, virtual tables, unexpected tables, missing columns, newer schema versions), and `escapeLikePattern` for literal `LIKE` search.
- `VaultDatabase.swift` — Single serialized `actor` owning the live `SQLCipherConnection` off the main actor. Handles all CRUD, recursive CTE descendant lookup, append-only `events` written in the same transaction, recurrence lazy generation/skip/future edit, literal search (goals, tasks, entries, references, linked files), and transactional table export.
- `VaultManager.swift` — Versioned vault directories, atomic `active-vault.json` pointer, rollback retention/discard, interrupted `staging-*` cleanup, and injectable `VaultKeyStoreProtocol`.
- `BackupService.swift` — Two-connection transactional `.arahbackup` export (verify before atomic replace) and untrusted read-only preview/restore into a fresh staging vault with a new 32-byte local key.
- `Phase1ProbeRunner.swift` — Disposable-vault verification suite (used by `Phase1VerificationTests`).

### `Arah/Services/`
- `VoiceSpeech.swift` — English audio capture and on-device transcription through SpeechAnalyzer or local-only SFSpeechRecognizer. EnglishCoach uses Foundation Models on supported Macs.
- `LockLifecycleMonitor.swift` — In-app `NSEvent.addLocalMonitorForEvents` idle timer (no global keyboard monitoring), plus `NSWorkspace.willSleepNotification`, `sessionDidResignActiveNotification`, `didWakeNotification`, `com.apple.screenIsLocked`, and `didBecomeActiveNotification`.
- `ReminderNotificationService.swift` — Local `UNUserNotificationCenter` scheduler (default off, generic lock-screen text only, stable request IDs `arah.reminder.morning` and `arah.reminder.weekly`, permission asked only when enabled, routes to Today or Weekly Review after unlock).

### `Arah/UI/`
- `VoiceReflectionView.swift` — Recording, English practice, editable review, field selection and optional task handoff.
- `MainRootView.swift` — `NavigationSplitView` shell, sidebar, toolbar, global sheets & alerts, lock switching.
- `LockAndWelcomeView.swift` — First launch, locked, unlocking, missing entitlement (`-34018`), missing key, corrupt vault, missing vault file, plus Restore from Backup and Roll Back buttons.
- `DashboardView.swift` — Opening summary dashboard (`⌘0`), greeting, quick actions, 4 stat tiles, **Urgent Tasks (Top 5 Near Target)** tile, Active Goals snapshot, References preview, Today's Schedule.
- `TodayView.swift` — Daily morning coffee workspace (`⌘1`).
- `WeekView.swift` — Monday–Sunday scheduling grid (`⌘2`) with drag-to-move, horizontal scroll, backlog, all-day tasks, current-time marker, planned minutes/day.
- `GoalsView.swift` — Expandable goal outline & detail view (`⌘3`) including **References (All Years)**, Linked Files, and deduplicated timeline (`Direct only` switch).
- `LibraryView.swift` — Knowledge Base (`⌘6`) with search, category presets, pinning, all-year goal chip picker, linked files, and `NewLibraryNoteSheet`.
- `JournalView.swift` — Chronological journal browser & editor (`⌘4`) with date/type/goal filters and clickable links.
- `ReviewView.swift` — Weekly & Yearly reviews (`⌘5`) with integrated **Plan Next Week** flow (Mon–Fri).
- `SettingsView.swift` — Reminders, idle lock (`1`/`5`/`15`/`30` min), backup export/restore, rollback management, vault details (`⌘,`).
- `EditorSheets.swift` — `TaskEditorSheet`, `GoalEditorSheet`, `NewNoteSheet`, `QuickFindSheet` (`⌘K`), `ExportBackupSheet`, `RestoreBackupSheet`.
- `SharedComponents.swift` — `SaveStatusBadge`, `StatusPill`, `GoalChipBar`, `LinkedFilesSection`.

### `ArahTests/`
- `VoiceReflectionTests.swift` (8 tests) — Synthetic recorder events, authentication, routing, interruption, late callbacks, suggestions, approvals, conflicts, date rollover and failed saves.
- `Phase1VerificationTests.swift` (5 tests)
- `DomainAndPersistenceTests.swift` (6 tests)
- `AcceptanceTests.swift` (6 tests)
- `ReviewRegressionTests.swift` (12 tests)

---

## 4. Database Schema (Version 3)

| Table | Purpose | Key Constraints & Indexes |
| --- | --- | --- |
| `vault_metadata` | Format ID (`arah-vault`), schema version (`3`), creation time, planning zone | `key` PK |
| `goals` | Hierarchy (`vision` → `year` → `quarter` → `month` → `week`), period, state, progress | FK `parent_id`, valid period range, `manual_target > 0`, indexed parent & period |
| `series` | Recurrence templates (`daily`, `weekdays`, `weekly`), weekday mask, `skipped_days_json` | Valid time pair & date range |
| `tasks` | Actionable items (optional goal, due day, planned day, start/end minutes, priority, recurrence identity) | Valid time pair, unique `(recurrence_id, original_occurrence_day)` partial index |
| `entries` | Morning 3 fields, freeform notes (`observation`, `decision`, `achievement`, `blocker`), weekly/yearly review fields | Partial unique index on `(local_day, type)` for morning & review fields |
| `entry_goals` | Many-to-many entry ↔ goal links | Composite PK + reverse index on `goal_id` |
| `library_notes` *(v2)* | Persistent cross-year reference notes (client GSAs, contracts, pricing, playbooks) | `is_pinned`, indexed `title` & `category` |
| `library_note_goals` *(v2)* | Many-to-many library note ↔ goal links across **any year** | Composite PK + reverse index on `goal_id` |
| `entry_references` (v3) | Journal entries ↔ Knowledge Base references | Composite key, cascading link removal, reverse index |
| `linked_files` | External local & OneDrive file/folder links (display name, last known path, security-scoped bookmark BLOB, note) | `target_type IN ('goal','task','entry','library_note')`, indexed target & name |
| `events` | Append-only history written in the same transaction as goal/task/schedule mutations | Indexed `event_day`, `entity_id`, `occurred_at` |
| `preferences` | Reminder choices, idle lock minutes, last successful export timestamp | `key` PK |

**v1 → v2 Migration (`VaultSchema.migrateV1ToV2`):**
Creates `library_notes` and `library_note_goals`, rebuilds `linked_files` transactionally to extend the `CHECK` constraint with `'library_note'` while preserving every existing row, updates `vault_metadata.schema_version = 2`, and bumps `PRAGMA user_version = 2`.

---

**v2 → v3 migration** adds the entry-to-reference table and updates both version markers in one transaction. Restoring a v2 backup creates an empty link table. New exports include links in the verified row counts.

## 5. Features & Keyboard Shortcuts

| Shortcut | Screen / Action |
| --- | --- |
| `⌘0` | **Dashboard** (default landing screen after unlock) |
| `⌘1` | **Today** (morning entry, carryover, yesterday suggestions, priorities, schedule) |
| `⌘2` | **Week** (Mon–Sun time grid, backlog, all-day row, drag-to-move) |
| `⌘3` | **Goals** (outline, progress, `Needs attention`, linked files, References, timeline) |
| `⌘4` | **Journal** (chronological search & filters, clickable links) |
| `⌘5` | **Review** (Weekly & Yearly review + integrated **Plan Next Week**) |
| `⌘6` | **Knowledge Base** (cross-year reference docs: Client GSAs, Playbooks, Contracts, Pricing) |
| `⌘,` | **Settings** (reminders, idle lock, encrypted backup/restore, rollback) |
| `⌘N` | New Task |
| `⇧⌘N` | New Journal Entry |
| `⌘K` | Quick Find (goals, tasks, entries, references, linked files) |
| `⌘L` | Lock Vault immediately |
| `Esc` | Cancel open sheet |

### Key Workflows Built
- **Journal and Knowledge Base** — Save as Reference copies the current text and goal links and attaches the original entry in the same transaction. Link Existing Reference and Unlink change only the relationship. The database and internal Swift types retain their existing Library names.
- **Draft safety** — Morning and review edits share the same autosave draft in Journal, Today and Review. Standalone entries and references have explicit saves. Lock retains pending editor drafts in memory by vault. Resolve them before switching vaults or exporting. Quitting checks retained edits across vaults.
- **Opening Dashboard & Top 5 Urgent Tasks:** Shows overdue items first (earliest due date), then upcoming due dates, then near-term priorities/planned tasks within 7 days — capped at 5 with countdown pills (`5d overdue`, `Due today`, `Due tomorrow`, `In 2d`) and one-click completion.
- **Morning Coffee Flow:** Three separate multiline fields with independent goal links, read-only yesterday completion suggestions (insert on request), `Create task` from text, 400ms debounced autosave with visible `Saved` / `Saving…` / `Save failed` state, and failed drafts kept strictly in private process memory across forced lock until re-auth and retry.
- **Sunday Afternoon Weekly Review:** Integrated **Plan Next Week** flow moves remaining commitments directly onto Mon–Fri of the upcoming week and lets you add new priorities without bouncing to Week view.
- **Cross-Year References:** Attach reusable docs (e.g., signed client GSAs + summary notes) to goals from any year (`2026`, `2027`, archived or active), open/link/unlink straight from any goal detail view, search via `⌘K`, and carry them cleanly in encrypted `.arahbackup` files.
- **Linked Local & OneDrive Files:** Attach via `NSOpenPanel` or drag-and-drop; **Open**, **Reveal in Finder**, **Relink**, and **Unlink** (database link only, never deletes files). Missing/cross-Mac bookmarks gracefully show **`Missing on this Mac — Relink`**.

---

## 6. Storage Locations & Backup / Restore

- **Active vault pointer (non-secret):**
  `~/Library/Containers/com.marendra.arah/Data/Library/Application Support/Arah/active-vault.json`
- **Encrypted vault database:**
  `~/Library/Containers/com.marendra.arah/Data/Library/Application Support/Arah/vaults/<vault-id>/vault.sqlite`
- **Live vault key:**
  macOS data protection Keychain (service `com.marendra.arah.vault-key`, account `vault-<vault-id>`, `.userPresence`, non-synchronizing).
- **Backup export (`.arahbackup`):**
  Requires matching passphrase (≥ 12 chars; spaces, quotes, and Unicode preserved verbatim). Creates a fresh SQLCipher 4 DB via two independently keyed connections (zero SQL concatenation), independently reopens and verifies `cipher_integrity_check`, `integrity_check`, `foreign_key_check`, schema, and exact row counts, then publishes atomically.
- **Restore & rollback:**
  Opens backup read-only with extension loading and `trusted_schema` disabled, validates schema/DDL, previews counts, restores into a fresh staging directory with a **new random 32-byte key** and **new Keychain account**, atomically swaps `active-vault.json`, and keeps the previous vault/key pair for rollback until explicitly discarded in Settings.

> **Important:** Losing both your local Keychain key and a usable `.arahbackup` file causes permanent data loss. Always sign updates with the same Apple Development / Developer ID team and bundle ID (`com.marendra.arah`).

---

## 7. Automated Verification Results

All automated checks were executed on this Mac using the shared `Arah` scheme:

- **Debug Unit, Integration & Acceptance Suite:**
  `xcodebuild -project Arah.xcodeproj -scheme Arah -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO test`
  - **Result:** **37/37 PASSED** (0 failures)
  - Coverage includes: SQLCipher 4 runtime & encrypted header, wrong key/passphrase rejection, plain `/usr/bin/sqlite3` rejection, truncated & trigger-injected backup rejection, invalid bookmark handling, Keychain `-34018`/cancel error mapping, GanoAi 2027 vertical slice & timeline deduplication, progress weighting/cycles/7-day `Needs attention`, ISO W53 (`28 Dec 2026–3 Jan 2027`) + leap day + Jakarta midnight, overlap vs adjacent blocks, recurrence lazy generation/skip/`thisAndFuture`, blank morning draft skip + rapid edit flush, task reopen distinct count & event history, subtree move preservation, **Top 5 Urgent Tasks ranking**, and **schema `v1 → v2 → v3` migration + cross-year References + backup/restore**.
- **Release Build:**
  `xcodebuild -project Arah.xcodeproj -scheme Arah -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build`
  - **Result:** **SUCCEEDED** (universal `arm64` + `x86_64`), `AppIcon.icns` verified (`65 KB`).
- **Release Link Audit:**
  `otool -L .build/DerivedData/Build/Products/Release/Arah.app/Contents/MacOS/Arah | grep -i libsqlite3`
  - **Result:** Zero `libsqlite3.dylib` links; only `@rpath/SQLCipher.framework/Versions/A/SQLCipher`.

---

## 8. Remaining Manual Hardware Drills (Owner)

- Signed full-app launch (`⌘R` with Apple Development team): create vault, add annual goal, add morning entry & reference, lock (`⌘L`), unlock with Touch ID, restart app, confirm persistence.
- Export `.arahbackup` and test restoring on a second Mac or isolated macOS user profile, including **`Missing on this Mac — Relink`** for OneDrive/local files and rollback.
- Enable Morning/Weekly reminders in Settings to verify macOS notification permission prompt and generic lock-screen text.
