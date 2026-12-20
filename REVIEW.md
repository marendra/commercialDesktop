# Arah for macOS — Application review

Reviewed commit `1c5eba8` against the [README](README.md), [technical documentation](DOCUMENTATION.md) and [build checklist](CHECKLIST.md).

**Recommendation:** Prioritize reliable saving, locking and recovery before adding features. Arah's strongest workflow connects annual direction to daily reflection and weekly review. The cross-year Library gives commercial notes and agreements a useful home beyond any one planning period.

## Findings

These five risks come from source inspection. The scenarios below are proposed regression tests. They have not been reproduced in a signed, unlocked app.

### 1. High — Private content can remain visible during locking

[AppStore.swift, lines 283–328](Arah/App/AppStore.swift#L283-L328) · [MainRootView.swift, lines 8–48](Arah/UI/MainRootView.swift#L8-L48)

`lock()` waits for pending draft writes before changing the authentication state. A slow write can leave the workspace visible. Sheets are attached outside the authentication switch, and lock cleanup leaves the new-goal and backup presentation flags set.

**Fix** — Hide the workspace and dismiss sensitive sheets before the first suspension point. Prevent further editing while pending writes and database cleanup finish. Keep restore available as a separate action from the locked screen.

**Verify** — Delay a draft write and trigger manual and idle locks. Confirm the workspace disappears immediately. Repeat with the new-goal and backup sheets open and check that no private text remains visible.

### 2. High — Quitting can lose the most recent edit

[AppStore.swift, lines 409–459](Arah/App/AppStore.swift#L409-L459) · [ArahApp.swift](Arah/App/ArahApp.swift)

Morning and review drafts wait 400 ms before autosaving. The app has no termination handler that waits for pending writes. Pressing ⌘Q immediately after typing can discard the last edit.

**Fix** — Defer termination until pending writes complete. If saving fails, let the user retry or cancel quitting.

**Verify** — Type in a morning reflection and quit within 400 ms. Reopen and confirm the final characters persisted. Repeat with a review and with a simulated write failure.

### 3. High — Failed drafts can appear in a different vault

[AppStore.swift, lines 243–250](Arah/App/AppStore.swift#L243-L250) · [Lock cleanup](Arah/App/AppStore.swift#L292-L318) · [Restore and rollback](Arah/App/AppStore.swift#L716-L753)

Failed drafts survive locking in memory. Unlock merges them by day and entry type without checking the originating vault. After a restore or rollback, retrying a save could write the previous vault's content into the newly active vault.

**Fix** — Scope retained drafts to their vault ID. Resolve outstanding write failures before switching vaults and only recover drafts when their original vault is unlocked.

**Verify** — Force a failed save in vault A, then attempt restore and rollback. Confirm the draft never appears in vault B and remains recoverable in A.

### 4. Medium — Today can show yesterday after an overnight lock

[AppStore.swift, lines 224–256](Arah/App/AppStore.swift#L224-L256) · [Date refresh](Arah/App/AppStore.swift#L374-L385) · [LockLifecycleMonitor.swift](Arah/Services/LockLifecycleMonitor.swift)

Locking stops the wake and activation observers. Unlock restarts them without explicitly refreshing the Jakarta planning date. A morning entry could be recorded against the previous day.

**Fix** — Refresh the current planning date on unlock before displaying the dashboard or routing notifications. Preserve deliberately selected historical dates.

**Verify** — Lock before midnight WIB, advance the clock past midnight and unlock. Check the dashboard, Write Today and the saved entry date. Repeat while editing a historical date.

### 5. Medium — Journal and Library save failures are silent

[JournalView.swift, lines 170–175](Arah/UI/JournalView.swift#L170-L175) · [LibraryView.swift, lines 200–220](Arah/UI/LibraryView.swift#L200-L220)

Both editors use `try?` for Save Changes. If a write throws, the user receives no error and may navigate away believing the change was saved.

**Fix** — Surface the error, preserve unsaved text and goal links, and offer retry. Warn before discarding pending edits.

**Verify** — Force a write failure in each editor, retry successfully, then reopen the record and confirm the text and linked goals persisted.

## Verification and coverage

The documented unsigned Debug test run passed **17 of 17 tests** in 1.91 seconds with zero failures. The [morning draft acceptance test](ArahTests/AcceptanceTests.swift#L15) writes directly to the database. It does not exercise the app's debounce timer, termination handling or vault switching.

Signed Touch ID use, cross-Mac restore and relinking, and live notifications remain unverified. The UX assessment is based on SwiftUI source inspection.

## Product priorities after the fixes

1. Give today's three most important commitments prominence on the dashboard.
2. Use the weekly review to compare planned and completed work, identify repeated carryover and highlight neglected goals.
3. Test the morning and Sunday routines in daily use before expanding client and opportunity tracking.
