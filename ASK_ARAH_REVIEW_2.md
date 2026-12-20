# Ask Arah review 2 — Gemini handoff

Reviewed [2b3c2b2](https://github.com/marendra/commercialDesktop/commit/2b3c2b2) against the [original plan](ASK_ARAH_PLAN.md) and [first review](ASK_ARAH_REVIEW.md).

**Gemini, fix the two ways Ask Arah can answer the wrong question first.** Changing a client filter can leave the old client in the summary prompt. Ordinary English can also silently widen the search to every client or substitute the wrong dates. Both failures produce plausible answers that are hard for the user to catch.

Then refine the native macOS panel and add the optional on-device language interpreter described below. Keep the app useful without a model. Preserve read-only access, vault authentication, English voice input, manual microphone activation, clickable sources and all existing entry points. Keep private answers inside Arah.

## Progress since the first review

The singular decision question and full-week priorities now work in the cases tested. Direct subject filters exclude unrelated weekly reflections. Citation validation checks the excerpt IDs supplied to the model, and users can see coverage and open cited records. Recording and summarization exclude each other. Editing an unanswered draft blocks summarization of stale results. Find Reference starts without a client name, and explicit controls let users widen the search.

The Plan, Reflect and Find groups make the first screen easier to scan. Keep the teal accent, collapsible sections and numbered source links.

## Findings and acceptance tests

### 1. High — A filter change can pair one client’s question with another client’s records

[Filter controls](Arah/UI/AskArahView.swift#L413-L499) · [Answer creation](Arah/App/AskArahSession.swift#L386-L395) · [Summary request](Arah/App/AskArahSession.swift#L233-L255)

**Reproduced** with fictional Medco and ABC decisions. Ask “What did we decide about Medco last week?” Change the subject to ABC and apply. The rows switch to ABC, the submitted question still names Medco, and summarization remains enabled. The model can receive conflicting instructions and evidence.

Keep the editable draft, last submitted input and resolved query separate. Derive the answer heading and summary request from the same resolved query, including subject, period and archive scope. On a filter change, cancel obsolete work and rebuild the answer and excerpts together. If the original wording remains visible, label it clearly as history.

**Pass when** Apply and Return both switch to ABC consistently across the heading, rows, prompt and citations. Removing the subject, selecting All dates and toggling archived goals must also update the scope. Simulate a delayed Medco summary and verify it cannot replace the ABC answer.

### 2. High — Natural English can silently change the search scope

[Question parser](Arah/Domain/AskArahEngine.swift#L228-L460)

| Question tested | Observed | Required behavior |
| --- | --- | --- |
| What did Medco decide last week? | Subject was empty. Both clients appeared. | Resolve Medco or ask the user to confirm the subject. |
| What did we decide about Medco last week? | Only Medco appeared. | Keep this working as a control. |
| What did we decide last month? | Used the previous week. | Use the previous calendar month or request clarification. |

Treat an unrecognized date phrase or possible subject as unresolved. Never silently discard it. Add deterministic support for this and last month, then quarter boundaries. Use the planning calendar in Asia/Jakarta. Test January rollover, two clients in one week and a device without model access. A clarification should offer a concrete choice such as “Medco only” or “All clients” before retrieving results.

### 3. Medium — Find Reference looks edited immediately after submission

[Preset submission](Arah/App/AskArahSession.swift#L359-L373) · [Draft comparison](Arah/App/AskArahSession.swift#L142-L145) · [Summary control](Arah/UI/AskArahView.swift#L614)

**Reproduced** by choosing Find Reference and entering “Medco contract”. The field contains “Medco contract” while the submitted label becomes “Find Medco contract”. The comparison marks the answer dirty and disables summarization.

Compare the normalized draft with the actual submitted input. Keep presentation labels separate. Test a literal search, an empty search for all references, a subsequent edit and undo. With matching records and a model available, the summary action should be enabled immediately after submission, disabled after editing and restored on undo.

### 4. Medium — Longer summaries omit weekly reflections and next steps

[Weekly review selection](Arah/Domain/AskArahEngine.swift#L988-L996)

**Found by source inspection.** The filter requires the record’s local day to equal the first day of the entire range. A year-long summary can therefore omit every later weekly review.

Use range containment for the stored week start. Document how a week crossing a month or year boundary is counted. I recommend assigning it once to the period containing its Monday. Test two weeks in one year, a boundary week and an unrelated client. Check both the visible sections and the excerpts.

### 5. Low — Restore regression coverage removed during the rewrite

[Current tests](ArahTests/AskArahTests.swift) · [Previous tests](https://github.com/marendra/commercialDesktop/blob/3b950a4/ArahTests/AskArahTests.swift)

Restore the distinct assertions from `testPrioritiesAndYesterdaySectionsStayDistinct` and `testISOWeek53AndJakartaMidnightParser`. Keep the nine current Ask Arah tests and add the cases above. A higher test count alone does not establish coverage of the original boundaries.

## Proposed hybrid architecture

**Use the model to interpret English. Let Swift decide which records qualify.** A user practicing English should get the same answer for “What did Medco decide last week?” and “What did we decide about Medco last week?” without learning a command syntax.

1. **Start with the deterministic parser.** Presets and fully understood questions take the fast path. Track unresolved subject and time phrases explicitly so a partial match cannot masquerade as a complete query.
2. **Offer optional on-device interpretation.** When available, use Apple Foundation Models for unresolved English. Give it the question and allowed query vocabulary only. Request structured fields for intent, subject, period, record types and archive scope. Keep relative dates symbolic. The interpreter has no database access and cannot execute arbitrary queries.
3. **Validate in Swift.** Map the proposal into the existing `AskQuery`. Check supported combinations, subject evidence in the question, date boundaries and explicit permission to widen scope. Resolve dates with `PlanningCalendar`. If a field is ambiguous, unsupported or inconsistent, ask one focused question. Use the same clarification path if the model is unavailable, fails or times out.
4. **Retrieve once from the unlocked vault.** Run the validated query through `AskArahEngine`. Build the displayed scope, counts, sections, source links and selected excerpts from one answer snapshot. Reject stale work after a new request, lock, vault switch or dismissal.
5. **Summarize only on request.** Send the resolved scope and selected excerpts to the local summarizer. Validate citations against exactly those excerpts and show coverage. Keep the structured answer accessible on failure. Valid IDs establish traceability but cannot guarantee factual accuracy.

For the Medco example, the proposal is decisions, subject Medco, previous week, decision records only. Swift computes the Monday–Sunday dates in WIB. If no Medco decisions match, show an empty result and offer an explicit wider search. Never substitute ABC results.

**Implementation order** — Ship the state and parser fixes with regression tests first. Refine the UI against those states. Add the optional interpreter behind an injectable interface and test it with simulated valid, ambiguous, invalid, unavailable and late responses. Compare model-assisted and deterministic results using the same fictional records.

## UI brief for Gemini

Aim for a calm, compact Mac panel where the user can immediately read the answer, verify its scope and open the evidence.

| Surface | Requested change |
| --- | --- |
| First open | Use a small Arah arrow beside the title. Tighten the gap below the composer and let the empty panel fit its content. Keep Plan, Reflect and Find visible. Use specific English examples such as “What did I finish yesterday?” and “Which goals need attention?” |
| Composer | Align the microphone and Ask button to the same height and baseline. Give Ask the strongest accent. Use a clear recording state with Stop and Cancel, tooltips and accessible names. |
| Results | Lead with a short answer such as **3 decisions**. Put **Medco · 7–13 Dec 2026 · WIB** directly below it. Avoid repeating the full question when it is already visible in the field. Make changed filters obvious. |
| Reading and evidence | Give the answer stronger typography than dates, badges and source metadata. Keep numbered citations clickable, preserve source coverage and allow long titles to wrap. Use native semantic colors in both appearances. |
| Clarification and empty results | Put the unresolved phrase and choices beside the composer. Distinguish “Which client?” from “No decisions for Medco last week”. Offer one relevant next action and show what it will change. |

**Please include before-and-after screenshots** using fictional data in light and dark mode at 620 × 520 and 900 × 600. Cover first open, results, a changed client, clarification and no matches. Verify keyboard focus, Return, Escape, VoiceOver labels, readable contrast and long English questions. Keep the composer reachable while scrolling results.

## Verification record

At the reviewed commit, the signed Debug suite passed **46 of 46 tests**, including **9 Ask Arah tests**. The signed Release build and signature verification passed. All eight shortcuts were present as foreground actions in the generated metadata.

The review used fictional records and offscreen SwiftUI renders at 620 × 520 in light and dark appearances. Live Siri invocation, physical microphone capture, VoiceOver and the larger layout remain unverified. The hybrid interpreter and UI changes above are proposals. This review makes no application changes.
