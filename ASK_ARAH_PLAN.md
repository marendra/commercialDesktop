# Ask Arah
Proposal for review · Based on `f9f6785` · No implementation yet

## The experience

Say **“Hey Siri, ask Arah”** to open a private question panel. Unlock Arah normally if prompted. Then type or press the microphone and ask in English, **“What did we decide about the Medco proposal last week?”**

An example with fictional records might look like this.

> **Medco proposal · 7–13 December 2026 · WIB**
>
> You recorded one decision on 9 December. The team agreed to revise the proposal before sending it to procurement.
>
> **Open decision** · **Open related pricing reference** · **View linked goal**

The decision comes from a dated Journal entry. The pricing reference supplies context. A goal link lets you check progress. Arah should never imply that a proposal was approved just because a pricing document exists.

**My recommendation is to start with private, read-only answers.** Siri opens the panel. Arah handles the actual question and displays the answer after unlock. This takes an extra step, but you can keep client names, journal text and answers out of the Siri request. No microphone starts automatically.

## Questions for the first release

| Ask in English | What Arah should show |
| --- | --- |
| What are my goals this year? | Annual goals for the current planning year, their status and progress. Show archived items only on request. |
| Which goals need attention? | Goals meeting Arah’s existing seven-day inactivity rule. Explain the last recorded activity. Inactivity alone does not mean a goal is behind schedule. |
| What are my priorities today? | Open priorities for today. Show overdue tasks separately so urgency and priority stay distinct. |
| What did I achieve yesterday? | Completed tasks and dated achievements. Show this morning’s “Yesterday” reflection separately to avoid counting the same work twice. |
| What decisions did I make last week? | Journal entries marked Decision from the previous Monday through Sunday, with dates and links. |
| Find my Medco contract. | Matching Knowledge Base references and linked filenames. Offer a choice if several match. Do not read external file contents or claim to know terms from a filename. |
| Summarize my week. | Completed tasks, open commitments, decisions, blockers and saved review text for the displayed period. Keep recorded facts separate from suggested next steps. |

All dates use Jakarta time. Show the exact date range, identify which records support the answer and make each source clickable. Search saved records only. If relevant drafts are pending, show a reminder that the answer may be incomplete.

## Build order

### 1. Private answers inside Arah

Add **Ask Arah** beside Quick Find, in the menu bar and through a proposed **⌘⇧K** shortcut. Keep Quick Find for opening a known record. Use Ask Arah for questions that need filtering, counting or combining records.

Start with question buttons and common English phrases. Convert each request to a supported question, date range and optional subject. Show these choices so you can correct them. If a question is ambiguous, ask for clarification. When nothing matches, say “I couldn’t find a saved decision for that period” and offer to broaden the search.

Reuse the planning calendar, goal progress calculations, review filters and existing Journal–Knowledge Base links. Query the full matching set for counts. Quick Find limits results per category, so counting its previews would give incorrect totals. No database migration or additional search index is planned for this milestone.

**Ready when** the answers match Goals, Today and Review on the same test data, work without an AI model and open the correct source records.

### 2. Siri and voice

Add an **Ask Arah** foreground shortcut alongside the existing four actions. Test the proposed phrase and a longer alternative such as “Open questions in Arah.” Add optional fixed shortcuts for priorities, decisions and goal progress. These open a predefined query inside Arah without requesting private text from Siri.

Reuse English on-device transcription from Voice Reflection. Show the transcript for correction before running the query. Keep typing and question buttons available when local speech is unavailable. Siri itself follows macOS settings and may require connectivity.

**Ready when** a cold launch, closed main window, repeated shortcut or locked vault all reach one panel without bypassing authentication or starting the microphone.

### 3. Optional on-device summaries

Use Apple’s local language model, when available, to interpret varied English wording and condense selected records. Arah calculates all dates, counts and progress. Give the model only the relevant excerpts. Treat stored text as data, never instructions. Validate source IDs and fall back to a structured answer if the summary cannot be supported.

Keep follow-ups within the open panel. For example, after asking about last week’s decisions, ask “Which of those relate to Medco?” Show the active period and subject. Closing the panel clears that context.

**Ready when** the feature works with the model disabled, missing or interrupted, and unsupported claims never replace the underlying record list.

### 4. Decide separately whether Siri should speak answers

| Mode | Proposed behavior |
| --- | --- |
| Private · default | Siri launches Arah. Questions, records and answers stay inside the unlocked app. |
| Counts only · optional later | After authentication, return a limited answer such as “Three tasks are overdue.” Even a count may be audible to others. |
| Detailed spoken answers · deferred | Evaluate a separate opt-in, disclosure and confirmation flow before exposing titles, names or journal text outside the app. |

For the first release, keep private records out of Siri suggestions, searchable system entities, Spotlight and notifications. No external AI service, saved chat history, automatic edits or background listening.

## Verification before shipping

- Use a disposable vault with more than 25 matching decisions, similarly named contracts, duplicate goal links, a reopened task and an unlinked reference. Check exact totals and navigation.
- Test Sunday to Monday, Jakarta midnight and ISO week 53 across New Year. Verify “yesterday” against the correct morning reflection.
- Lock during recording, search and summarization. Cancel work, clear the question and results immediately, and reject late responses after unlock, restore or rollback.
- Check denied microphone permission, offline operation, missing models, ambiguous phrases and text that tries to instruct the model.
- Run the existing 37 tests plus new coverage, build a signed Release and verify the shortcut metadata. Test spoken Siri phrases separately on a signed Mac.

## Proposed first milestone

Build phases 1 and 2 together. The first useful result is asking about a decision, finding the supporting Journal entry and opening its linked reference or goal. Try that workflow before adding generated summaries or spoken answers.
