# Ask Arah review and UI brief for Gemini

Reviewed [commit 3b950a4](https://github.com/marendra/commercialDesktop/commit/3b950a4) against the [Ask Arah plan](ASK_ARAH_PLAN.md).

**Gemini, please deliver two changes together.** Fix the answer accuracy and recording issues below, and redesign the Ask Arah panel so it feels like a polished native part of Arah. The user should be able to see what question was answered, what period it covers and where the answer came from at a glance.

Keep the read-only architecture, local processing, authenticated vault, manual microphone activation and clickable records. Preserve the existing keyboard shortcut, toolbar, menu bar and Siri entry points. Leave spoken answers and external AI integrations out of this revision.

## What passed

- The signed Debug suite passed 45 of 45 tests, including eight Ask Arah tests. The signed Release build and signature verification passed. All eight app shortcuts were present as foreground actions.
- The engine can count more than 25 decisions, deduplicate linked references and goals, distinguish reflections from completed tasks, and handle the tested ISO week 53 boundary.
- The extra checks below used fictional records, a simulated recorder and simulated model responses. Live Siri, microphone use and visual appearance on a signed Mac remain unverified. The UI recommendations are based on SwiftUI source inspection.

## Seven findings to fix

### 1. High — English questions can silently select the wrong records

[Parser](Arah/Domain/AskArahEngine.swift#L166-L319) · [Priority filtering](Arah/Domain/AskArahEngine.swift#L451-L462)

Two reproduced examples show different failure modes.

| Question | Observed result | Expected result |
| --- | --- | --- |
| What decision did I make last week? | The parser treated “did I make” as the subject because “on” matched the end of “decision”. | Search all decisions from the previous Monday through Sunday. |
| What are my priorities this week? | The query held a weekly range but the answer used only Monday. | Include the full week or ask whether the user wants a single day. |

Match complete words, validate the date range against the question type and derive headings from the resolved period. Ask for clarification when the engine cannot honor a request. Add tests for singular and plural wording and a priority scheduled on Wednesday.

### 2. High — A client filter can include another client’s weekly reflection

[Weekly summary](Arah/Domain/AskArahEngine.swift#L742-L812)

“Summarize my week for Medco” returned an unrelated ABC reflection. The weekly review filter checks the date and nonempty text but skips the subject. The unrelated excerpt can also reach the local summarizer.

Apply the subject filter to weekly reflections and next steps before building sections or excerpts. Test with two clients in the same week. Confirm the unrelated record is absent from both the displayed results and the model input.

### 3. High — Citation validation can accept a source the model never saw

[Excerpt selection](Arah/Domain/AskArahEngine.swift#L147-L156) · [Validation](Arah/App/AskArahSession.swift#L50-L71) · [Summary request](Arah/App/AskArahSession.swift#L166-L198) · [Summary label](Arah/UI/AskArahView.swift#L237-L250)

With 21 matching records, the model received 18 excerpts. A simulated response citing an omitted record was accepted. The parser also drops unknown IDs while retaining the accompanying prose if another ID is valid.

Build the excerpt text and allowed IDs from the same selected records. Reject incomplete or invalid citation sets and fall back to the structured answer. Show “Based on 18 of 21 records” and make each citation open its source. A valid ID alone cannot verify a factual claim. Remove the “Grounded in … validated source(s)” assurance.

Test omitted IDs, mixed valid and unknown IDs, missing citations, and a saved note containing instructions. The [current validation test](ArahTests/AskArahTests.swift#L182-L193) exercises ID filtering only.

### 4. Medium — Find Reference shows a different question from the one it runs

[Question buttons](Arah/UI/AskArahView.swift#L97-L117) · [Reference preset](Arah/Domain/AskArahEngine.swift#L28-L36) · [Query construction](Arah/Domain/AskArahEngine.swift#L75-L81)

The button fills in “Find my Medco contract.” but submits a blank subject. It returned both Medco and ABC contracts. Typing the same sentence returned only Medco.

Make **Find a reference** focus an empty subject field with a generic example as placeholder text. Run the same query path for typed, spoken and preset questions. Test that the visible subject matches the executed filter. Remove the hardcoded client name from production prompts.

### 5. Medium — Voice input can get stuck while summarizing

[Session lifecycle](Arah/App/AskArahSession.swift#L102-L209) · [Microphone](Arah/UI/AskArahView.swift#L79-L87) · [Summary action](Arah/UI/AskArahView.swift#L210-L218)

Starting a summary during recording increments the shared generation counter. The recorder’s completion callback is then ignored. A simulated recorder stayed in the finishing state even after returning its completion event.

Make recording and summarization mutually exclusive in the session and controls. Provide Cancel and a bounded finishing timeout. Test both operation orders, interruption, lock during an actual pending summary and late callbacks. The [current lock test](ArahTests/AskArahTests.swift#L195-L223) starts a recorder but does not start a summary.

### 6. Medium — An unsubmitted question can be paired with a previous answer

[Summary input](Arah/App/AskArahSession.swift#L166-L185) · [Answer creation](Arah/App/AskArahSession.swift#L283-L291)

After retrieving one set of records, editing the question without pressing Ask caused the next summary request to use the unsent wording with the old records. This can mix clients.

Keep the submitted question, resolved filters and source set together. Show the submitted question above its answer. Disable or clear the summary when input changes. Test an ABC search followed by typing Medco without submitting, then submit and verify the new sources.

### 7. Low — Broaden Search may repeat the same search

[Broaden and annual goals](Arah/Domain/AskArahEngine.swift#L362-L379) · [Weekly range](Arah/Domain/AskArahEngine.swift#L742-L745)

Clearing the period can cause the answer function to restore the same default year or week. This finding comes from source inspection.

Use explicit actions such as **Search all years**, **Remove client filter** or **Show previous week**. Offer only actions that change the effective query. Verify the displayed period and results both change as expected.

## UI redesign brief

**Design goal:** A calm, readable Mac workspace for asking a question and checking the evidence. Use Arah’s deep teal for the main action and selection, the existing direction mark for identity, and warm gold sparingly. Use native window materials, system typography and semantic colors so the design works in light and dark mode.

### First impression

The [current panel](Arah/UI/AskArahView.swift#L8-L128) uses a fixed 660-point width, a long placeholder, a horizontally scrolling row of seven buttons and a second block of instructions. The result list repeats badges, small captions and rounded backgrounds on every row. These elements compete with the question and answer.

- Make the question field the visual focus. Give it a short placeholder such as “Ask about your work…” and room for two or three lines. Keep the microphone and **Ask** aligned beside it. Return submits and Shift-Return adds a line.
- Use one quiet header with **Ask Arah**, a brief “Private · Saved records” label and Done. Keep the WIB date beside the answer where it matters.
- On first open, show all seven suggestions in a compact adaptive layout grouped by **Plan**, **Reflect** and **Find**. Use simple SF Symbols and short labels. Avoid hidden horizontal scrolling. Once results appear, collapse suggestions behind **More questions**.
- Keep Ask Arah recognizable in the [toolbar](Arah/UI/MainRootView.swift#L98-L104) and [menu bar](Arah/UI/ArahMenuBarView.swift#L93). Preserve ⌘⇧K.

### Answer layout

Example using fictional data. The exact spacing and styling are open to design judgment.

```text
Ask Arah                                   Private · Saved records     Done

[ What did we decide about Medco last week?                 ]  Mic   Ask

Decisions       Medco ×       7–13 Dec 2026 · WIB           Edit filters

2 decisions recorded
On-device summary · 2 of 2 decisions
Revise the proposal [1] and confirm delivery dates [2].

Decisions                                                        2
  [1] 09 Dec   Revise the proposal before procurement review          ›
  [2] 11 Dec   Confirm delivery dates with operations                  ›

Related references                                               1
  Pricing  Medco pricing schedule                                 ›

Linked goals                                                     1
  Annual   Renew the Medco agreement                         40%  ›

More questions                                          Summarize locally
```

- Lead with a concise factual result. Place optional generated wording in a separate section labeled **On-device summary** with coverage and clickable citations. Never imply that a linked contract proves approval.
- Put editable filters directly below the question. Let users change period, subject and archive inclusion where supported. Avoid static “Today” or “Last week” labels for a different period.
- Replace repeated gray cards with grouped native rows, aligned dates and restrained separators. Use readable body text for the information people need to compare. Reserve badges for meaningful exceptions such as overdue items. Give long client names and document titles room to wrap.
- Make the whole source row clickable. Provide hover, keyboard focus and a clear destination. For large result sets, show accurate full counts and allow sections to collapse without truncating the underlying results.

### States and accessibility

| State | Expected behavior |
| --- | --- |
| Listening | Visible recording indicator, live transcript and labeled Stop control. Allow correction before submission. |
| Summarizing | Keep verified records visible. Show progress and Cancel. Disable recording until the operation ends. |
| No matches | Repeat the subject and date range. Offer one useful way to widen the search. |
| Ambiguous question | Offer specific choices that preserve the user’s subject and dates. |
| Unsaved edits | Show one quiet warning near the answer that only saved records were searched. |
| Model or microphone unavailable | Keep typed search and structured records usable. Explain the unavailable action briefly. |
| Locked | Dismiss the panel, stop capture, cancel work and clear all questions, excerpts and answers. |

Support keyboard-only use, VoiceOver labels and visible focus. Respect Increase Contrast, Reduce Motion and larger text. Keep controls reachable at the app’s 900 × 600 minimum window size. Never use color alone to communicate status.

## What to deliver for the next review

1. Add regression coverage for all seven findings. Run the full suite and a signed Release build. Verify the eight existing shortcut registrations and report any hardware checks still outstanding.
2. Provide before-and-after screenshots using fictional data in light and dark mode. Include first open, a decision with linked sources, a long result list, recording and no matches. Show the compact layout at 900 × 600.
3. Demonstrate one complete path from a Medco decision to its reference and linked goal. Verify that switching to another client, locking mid-query and reopening the panel never shows stale text.
4. Keep the scope focused on accuracy, privacy and presentation. Defer additional question categories until the existing seven are reliable.
