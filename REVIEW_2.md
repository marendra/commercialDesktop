# Arah for macOS — Second review

Reviewed commit `1425adc` against the [first review](REVIEW.md) of `1c5eba8`.

**Recommendation** — Resolve the three high-priority risks before relying on Arah as the only copy of important notes. All 22 automated tests passed, but the current suite leaves gaps around quitting while locked, leaving an editor and exporting after a failed save.

## Progress since the first review

| Original finding | Assessment at `1425adc` |
| --- | --- |
| Private content visible during locking | Addressed in code. The workspace is hidden before writes begin, and sensitive editor sheets belong to the unlocked workspace. |
| Recent edits lost on quit | Partially addressed. The termination handler flushes active morning and review drafts while unlocked. Locked sessions still need protection. |
| Failed drafts crossing vault boundaries | Addressed. Retained drafts are keyed by their originating vault ID. |
| Stale date after overnight lock | Addressed. Unlock refreshes the Jakarta date and preserves an explicitly selected historical day. |
| Silent Journal and Library save failures | Partially addressed. Editors show errors and offer retry, but leaving the editor can still discard changes. |

## Findings

These findings come from source inspection. The checks below are proposed regression tests. The SwiftUI interaction risks still need confirmation in a running app.

### 1. High — Quitting while locked can discard drafts

[Termination handler](Arah/App/ArahApp.swift#L8-L18) · [Lock and draft retention](Arah/App/AppStore.swift#L300-L382) · [Termination flush](Arah/App/AppStore.swift#L527-L536)

Locking hides the workspace and clears the active draft collection before the database finishes writing. The termination handler allows immediate exit whenever the vault is locked. Quitting during that interval can interrupt writes. Quitting after a failed write also discards the only in-memory copy of the affected draft.

**Fix** — Wait for lock-time writes to finish before deciding whether to quit. If any vault still has failed drafts, offer to cancel quitting or explicitly discard them without exposing their contents on the lock screen.

**Verify** — Delay a draft write, lock, then immediately quit. Reopen and check the final text. Repeat with a forced write failure, cancel quitting, unlock the originating vault and retry the save.

### 2. High — Leaving Journal or Library can discard unsaved changes

[Sidebar navigation](Arah/UI/MainRootView.swift#L39-L73) · [Journal selection](Arah/UI/JournalView.swift#L210-L235) · [Library selection](Arah/UI/LibraryView.swift#L252-L278)

Both editors keep changes in local view state. Their discard prompts observe changes to the selected record. Switching to Dashboard, locking or quitting can remove the editor without triggering that check. This also affects text retained after a failed save.

**Fix** — Track pending edits by vault and record outside the view. Guard navigation and termination. On lock, hide the editor immediately and make its pending edits recoverable only after the same vault is unlocked.

**Verify** — Edit text and linked goals in both editors. Test sidebar navigation, keyboard shortcuts, automatic locking and quitting separately. Repeat after a failed save. Confirm the edits survive unless the user explicitly discards them.

### 3. High — Backup can report success after a failed draft write

[Draft persistence](Arah/App/AppStore.swift#L485-L525) · [Backup export](Arah/App/AppStore.swift#L778-L785)

Export waits for the draft flush but does not check its outcome. If a write fails and the database remains readable, export can copy the previous version, update the last successful export time and show a success message.

**Fix** — Require a successful flush before starting export. If edits remain pending, offer retry and leave the previous backup and success timestamp unchanged.

**Verify** — Force a draft write to fail while keeping database reads available. Check that export stops without reporting success. Retry, restore the resulting backup into a separate vault and compare the latest text.

### 4. Medium — The save indicator can describe an older revision

[Journal save](Arah/UI/JournalView.swift#L246-L269) · [Library save](Arah/UI/LibraryView.swift#L296-L324) · [Save status badge](Arah/UI/SharedComponents.swift#L4-L35)

Editing sets `isDirty` while the badge can still display “Saved.” If the user continues typing during a save, completion of the earlier write also clears the dirty flag unconditionally. This can suppress the discard prompt for newer changes.

**Fix** — Show an explicit unsaved state. Capture the record ID and revision when a save begins, and mark the editor saved only if both still match when it finishes.

**Verify** — Save revision A, delay completion and type revision B. When A completes, confirm B remains marked unsaved and protected during navigation. Save B and reopen the record.

### 5. Medium — Keep Editing may reload the saved record

[Library selection observer](Arah/UI/LibraryView.swift#L253-L278) · [Journal selection observer](Arah/UI/JournalView.swift#L211-L235)

When a user selects another record with unsaved edits, the observer changes the selection back to the original ID. That reversal can invoke the observer again and reload persisted values before the user chooses Keep Editing. The outcome depends on SwiftUI callback timing.

**Fix** — Hold the requested selection separately and change the active record only after the user confirms the switch.

**Verify** — Edit record A, select B and choose Keep Editing. Confirm A retains the exact edited text and goal links. Repeat with Discard Changes and confirm B opens. Run both paths in Journal and Library.

## Verification and next steps

The unsigned Debug test run passed **22 of 22 tests in 2.07 seconds**, including the five new [regression tests](ArahTests/ReviewRegressionTests.swift). Those tests exercise store and database behavior. They do not drive the macOS quit dialog or SwiftUI selection prompts. Signed Touch ID operation, live UI interactions and cross-Mac restoration remain unverified.

Start with locked termination and backup export. Then give Journal and Library the same revision checks and vault-specific draft recovery used for morning reflections and reviews. Add UI tests for navigation and Keep Editing before closing the editor findings.
