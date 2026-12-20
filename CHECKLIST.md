# Arah for macOS — Build Checklist

## Current Status: **Phases 1–4 Complete — All Automated Checks Passing**

All code implemented, Swift 6 strict concurrency (`complete`) clean, **37/37 automated tests passing**, **Release build succeeded** with compiled `AppIcon.icns`, and Release binary verified to link zero `/usr/lib/libsqlite3.dylib`.

---

## Dependency Record

- **Package:** `SQLCipher.swift` (official Zetetic SwiftPM binary XCFramework)
- **Origin:** `https://github.com/sqlcipher/SQLCipher.swift.git`
- **Pinned Version:** `4.22.0` (exact)
- **Git Revision:** `356aa093b6b29a66b015f6adb11cf08663504a48`
- **Binary Checksum:** `6f9bb444b0044ef5d05dd4fdcc85c0b4d4b5ce4ed938d7b6684c6b23fd4d960a`
- **License:** SQLCipher Community Edition Open Source License (BSD-style, Copyright (c) 2025, ZETETIC LLC)
- **Linking Verification:** Both Debug (`Arah.debug.dylib`) and Release (`Arah`) link `@rpath/SQLCipher.framework/Versions/A/SQLCipher` exclusively. Zero `/usr/lib/libsqlite3.dylib`.

---

## Phase Summary

### Phase 1 — Stop & Verify Gate (**PASS — Owner Approved**)
- Renamed project cleanly from `Muhasabah` to **`Arah`** (`com.marendra.arah`).
- Verified SQLCipher 4 runtime, encrypted header, raw-key create/reopen, wrong-key HMAC rejection, plain `sqlite3` rejection, passphrase export/import into fresh re-keyed vault, truncated backup rejection, invalid bookmark graceful handling, and `-34018`/cancel Keychain error mapping.
- Owner signed with Apple Development team and approved Phase 1 gate.

### Phase 2 — Domain, Persistence, Vault Manager & Backup (**PASS**)
- `Arah/Domain/PlanningCalendar.swift` — `LocalDay`, `DateRange`, `ISOWeekIdentifier`, injectable `PlanningClock`, fixed `Asia/Jakarta` Gregorian calendar (Monday start, ISO weeks, leap day, midnight arithmetic)
- `Arah/Domain/Models.swift` — Goals, Tasks, TaskSeries, Entries, LinkedFiles, EventRecords, VaultMetadata, AppPreferences, QuickFindResult, BackupPreview, ActiveVaultPointer
- `Arah/Domain/DomainLogic.swift` — `GoalHierarchy` (cycle/self-parent/level/overlap validation, move preview), `ProgressCalculator` (manual/automatic/empty `No items`/pending confirm/7-day `Needs attention`), `SchedulingLogic` (overlap vs adjacent, snap 15m, carryover, overdue by dueDay, out-of-period), `RecurrenceEngine` (daily/weekdays/weekly, lazy generation, uniqueness)
- `Arah/Persistence/VaultSchema.swift` — Schema v1 with all required tables, constraints, partial unique indexes, literal LIKE escaping, untrusted backup DDL validator
- `Arah/Persistence/VaultDatabase.swift` — Serialized `actor` owning single `SQLCipherConnection`, bound parameters, append-only `events` in same transaction, recursive CTE descendants, literal search, recurrence generation & skip/future edit
- `Arah/Persistence/BackupService.swift` — Safe two-connection transactional `.arahbackup` export (verify before atomic replace) & untrusted read-only preview/restore
- `Arah/Persistence/VaultManager.swift` — Versioned vault directories, atomic `active-vault.json`, rollback retention/discard, interrupted staging cleanup, injectable `VaultKeyStoreProtocol`

### Phase 3 — Native macOS App & UI (**PASS**)
- `Arah/Services/ReminderNotificationService.swift` — Local `UNUserNotificationCenter`, default off, generic lock-screen text, stable IDs, denied-permission safe
- `Arah/Services/LockLifecycleMonitor.swift` — In-app idle timer (no global keyboard monitoring), sleep/screen-lock/session-switch lock, wake/foreground Today refresh without redirecting historical edits
- `Arah/App/AppStore.swift` — Auth state machine, immediate lock obscuration + DB close + key wipe + session generation guard, failed drafts retained privately in memory until re-auth, 400ms debounced autosave with revision guard, linked files attach/open/reveal/relink/unlink, backup export/restore/rollback
- `Arah/UI/SharedComponents.swift` — `SaveStatusBadge`, `StatusPill`, `GoalChipBar`, `LinkedFilesSection` (drag-drop + `NSOpenPanel` + `Missing on this Mac — Relink`)
- `Arah/UI/LockAndWelcomeView.swift` — First launch, locked, unlocking, missing entitlement, missing key, corrupt vault, missing vault file
- `Arah/UI/TodayView.swift` — `⌘1` Today with morning 3-field prompts, yesterday suggestions (insert on request), active week goals + annual breadcrumb, carryover actions, priorities, schedule, blank-vault CTA
- `Arah/UI/WeekView.swift` — `⌘2` Mon–Sun grid, horizontal scroll, backlog, all-day row, time blocks, current-time marker, click-to-create, drag-to-move (15m snap + overlap warning), planned minutes/day
- `Arah/UI/GoalsView.swift` — `⌘3` Expandable outline, purpose/criterion/children/tasks/linked files/deduplicated timeline with Direct only, Add child/Edit/Move/Pause/Complete (open descendants warning)/Reopen/Archive
- `Arah/UI/JournalView.swift` — `⌘4` Chronological list, date/type/goal filters, search, editor, clickable goal & linked file controls
- `Arah/UI/ReviewView.swift` — `⌘5` Weekly & Yearly review, editable reflections, source links, integrated **Plan Next Week** flow (Mon–Fri)
- `Arah/UI/SettingsView.swift` — `⌘,` Reminders, idle lock (1/5/15/30 min), last export, Export/Restore, Rollback management, vault details
- `Arah/UI/EditorSheets.swift` — Task editor (recurring + overlap + out-of-period), Goal editor (move preview), New Note, Quick Find (`⌘K`), Export Backup, Restore Backup preview
- `Arah/UI/MainRootView.swift` & `Arah/App/ArahApp.swift` — `NavigationSplitView`, toolbar, shortcuts (`⌘1`–`⌘5`, `⌘,`, `⌘N`, `⇧⌘N`, `⌘K`, `⌘L`, `Esc`)
- Removed temporary `Arah/UI/Phase1VerificationView.swift`

### Phase 4 — Verification & Docs (**PASS**)
- `ArahTests/DomainAndPersistenceTests.swift` (6 tests) — GanoAi 2027 slice + deduplication, progress weighting/cycles/7-day attention, ISO W53 (28 Dec 2026–3 Jan 2027)/leap day/Jakarta midnight, overlap/adjacent/recurrence skip, backup/restore/rollback/literal search, untrusted trigger rejection
- `ArahTests/AcceptanceTests.swift` (4 tests) — empty morning draft skip + rapid edit flush, task reopen preserves event history & distinct count, recurring `thisAndFuture` preserves completed/moved instances, moving goal subtree preserves IDs/notes/files/tasks
- `ArahTests/Phase1VerificationTests.swift` (5 tests) — SQLCipher suite, plain `sqlite3` rejection, truncated backup rejection, invalid bookmark graceful error, Keychain error mapping
- **Test Result:** `xcodebuild ... test` — **15/15 PASSED** in `1.59s`
- **Release Build:** `xcodebuild ... -configuration Release ... build` — **SUCCEEDED** (universal arm64 + x86_64)
- **Link Check:** `otool -L` on Release `Arah` binary — **zero `libsqlite3.dylib`**
- `README.md` written with full signing, build/test, storage location, backup/restore, rollback, and update instructions

---

## Journal and Knowledge Base

- [x] Group navigation and add a unified Create menu.
- [x] Share reflection drafts and protect pending edits across lock, restore and quit.
- [x] Test reference pinning, goal changes, v2 backup restore and v3 link round trips.
- [ ] Open the main window repeatedly from the menu bar, confirm one window and verify Keep Editing, Save as Reference and navigation in both directions.

## Voice capture and Siri

- [x] Signed test suite, generated foreground actions and synthetic English transcription and correction.
- [ ] Verify real microphone consent, denial, device changes, silence and recording offline on a signed Mac.
- [ ] Try Siri with Arah closed, locked and unlocked. Check all four destinations and verify that recording requires pressing Record.
- [ ] Confirm a reflection on the intended WIB date, review a task draft and check the saved entry after relaunch.
- [ ] Verify the local-only fallback on a Mac running macOS 14 or 15.

## Remaining Manual Hardware Checks (Owner)
- [ ] Run signed `Arah` (`⌘R` with your Apple Development team), create vault, add an annual goal + morning entry, lock (`⌘L`), unlock with Touch ID, confirm persistence
- [ ] Export a `.arahbackup` backup via Settings, verify restore preview, and test restoring on a second Mac (or isolated macOS user profile) to drill the `Missing on this Mac — Relink` flow for OneDrive/local files
- [ ] Toggle Morning/Weekly reminders in Settings to verify macOS notification permission prompt and generic lock-screen text
