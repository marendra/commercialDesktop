# Arah implementation plan

Baseline `c7b23b6`. Keep the existing encrypted vault, keyboard shortcuts and user data.

1. Protect edits. Check retained drafts in every vault before quit or vault changes. Share morning and review drafts with Journal. Keep edits made during saves, including a return to the original text.
2. Fix reference behavior. Keep goal changes consistent with pending edits, surface errors, refresh pinned ordering immediately and use one main window for menu bar actions.
3. Clarify navigation. Group the sidebar, rename Library to Knowledge Base in the interface and provide a Create menu for tasks, goals, journal entries and references.
4. Connect dated Journal entries to reusable references. Support Save as Reference, linking existing references, unlinking and opening related entries. Store links inside the encrypted database and include them in migration, export and restore.
5. Verify with regression tests, the complete macOS test suite and a Release build. Update documentation, inspect the diff, commit and push to the tracked branch.
