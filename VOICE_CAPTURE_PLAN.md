# Arah voice capture
Implementation plan · Baseline `1e545d0` · Phases 1 and 2 implemented

## English practice at Medco

Voice capture uses English only. The daily exercise is to give a short work update in your own words. Read the transcript before saving, then edit or re-record any answer you want to phrase differently. Keep the original wording unless you choose to change it. Improve My English offers an optional rewrite on supported Macs. Accept, reject or restore the wording before applying. There is no automatic grading.

## The morning experience

Say “Hey Siri, start my morning reflection in Arah.” The proposed shortcut opens Today. If Arah is locked, unlock it normally. Press **Record** to speak in English. There is no language picker. Arah shows the active question and a live transcript. Use **Next** to move to the next question, **Stop** to review, or **Cancel** to discard the recording.

| Arah asks | Example answer |
| --- | --- |
| What did I achieve yesterday? | I met with the procurement team and we agreed on a delivery schedule. |
| What matters most today? | I’ll send the revised proposal to our international partners. |
| What is blocking me, or what did I learn? | I’m still waiting for finance to approve the revised pricing. |

The preview shows each proposed addition alongside the text already in Today. Edit it, skip a field, or select a line to turn into a task. **Apply to Today** appends the approved text and uses Arah's encrypted autosave. Existing writing and goal links stay intact. A task opens in the existing task editor for confirmation. No task is created from speech alone.

**Recommendation:** Ship guided capture first. You can use all three prompts or answer just one. Speaking freely and having Arah decide which sentences belong where is a separate feature, described in phase 4.

## What works on this Mac

A read-only capability check on this Apple silicon Mac running macOS 27.3 found the following.

- English speech recognition models are installed, including US, UK and Singapore English.
- Use the Mac’s preferred English locale when installed, otherwise use an installed English variant. Test with a short spoken update that includes names, dates, prices and workplace terms.

The check did not record audio, change settings or install models. Installed models alone do not establish transcription quality. Arah currently supports macOS 14 and later. Keep that minimum and make advanced speech features conditional on system capabilities.

## Delivery plan

### 1. Guided voice capture in Today

- Add **Voice Reflection** to Today and a shortcut from the menu bar. Both open the same main window. Show the target date in Jakarta time. Default to today and require an explicit choice before editing a historical date.
- Start with a small on-device transcription test. On macOS 26 and later, check Apple’s SpeechAnalyzer modules for an installed English locale at runtime. Use the existing models on this Mac. If no local English model is available, explain how to enable English dictation and keep typing available.
- On older Macs, use the older recognizer only when local recognition is supported and enforce the on-device setting. If unavailable, keep typing available and explain why recording is disabled. Never switch to server transcription automatically.
- Request microphone access on first use and speech permission where required. Configure the sandbox audio input entitlement, usage descriptions and project generator settings. Show a persistent recording indicator, elapsed time, Stop and Cancel.
- Keep raw audio and unapproved text in memory only. Replace partial results with final segments without duplication. On lock, sleep or session change, stop capture immediately, clear the preview and ignore late callbacks. Warn that an unapproved preview is discarded on lock. Never log audio or transcript contents.
- At approval, check the vault, date and draft revisions again. If typing changed a field during capture, show the updated merge before applying. Preserve goal links, prevent double submission and keep failed writes recoverable through the existing draft system.

**Release check:** Complete one English reflection offline, then quit and reopen the vault to verify text and links. Re-record one answer and verify the other two stay intact. Test denied permission, silence, interruption, cancellation, lock mid-sentence, midnight rollover and save failure.

### 2. Siri and Shortcuts

- Add an App Intent and App Shortcut for **Start Morning Reflection**. Test the proposed phrase in Siri and the Shortcuts app, including a cold launch, a closed main window and a locked vault. Check how Siri recognizes “Arah” and provide a shorter phrase if needed.
- Siri only requests navigation. Arah handles authentication, recording and approval. Pass no journal content to Siri and return no private text. Siri itself follows Apple's processing settings and may need a connection. Keep the in-app button usable without Siri.
- Once the first shortcut is reliable, add **New Journal Entry**, **New Task** and **Open Weekly Review**. Open the appropriate editor or screen for review.

**Release check:** Repeated commands reuse one window. A locked app reveals no content, never bypasses authentication and never starts the microphone automatically.

### 3. Accessible controls and optional Skydive use

Give every control a stable accessibility label, keyboard action and clear state. Test with VoiceOver and synthetic journal entries. If desired, try Skydive with a disposable vault and dummy data only. It can see screen content with permission. It is optional and outside Arah's local processing boundary. No Skydive SDK or credentials are needed in Arah.

### 4. Optional free-form reflection

After guided capture is reliable, evaluate an on-device model for turning a single monologue into the three fields and suggested tasks. Check device and English support separately from speech recognition. Show the original transcript next to suggestions. Leave ambiguous dates, names and goal links for confirmation. Never invent commitments or silently change a reference. Keep guided capture available if the model is unavailable or suggestions are inaccurate.

## Boundaries and verification

- No cloud transcription, background listening, wake-word service, persistent audio archive or new vault schema is planned. Journal remains the dated record. Save as Reference stays an explicit action.
- Primary integration points are TodayView, AppStore, ArahApp, ArahMenuBarView, the lock lifecycle, Info.plist, entitlements and project.yml. Isolate recognition behind a service so test runs can supply synthetic transcripts without a microphone.
- Extend the current 29-test baseline with transcript assembly, stale callbacks, draft conflicts, retry, missing English models and locked shortcut routing. Run the full suite and a Release build. Verify microphone permission, offline operation and Siri on a signed build before declaring those paths ready.

## Implementation status

The first release includes guided English capture, optional Improve My English and four foreground shortcuts. Free-form interpretation and Skydive testing remain future work. See [README](README.md) for usage and [CHECKLIST](CHECKLIST.md) for remaining hardware checks.

## Platform references

- [Apple SpeechTranscriber and locale checks](https://developer.apple.com/documentation/speech/speechtranscriber)
- [Apple DictationTranscriber](https://developer.apple.com/documentation/speech/dictationtranscriber)
- [Apple on-device recognition support](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition)
- [Apple App Intents and Siri shortcuts](https://developer.apple.com/documentation/appintents/getting-started-with-the-app-intents-framework)
- [OpenAI Skydive on Mac](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac)
