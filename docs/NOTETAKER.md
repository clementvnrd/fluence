# Meeting Notetaker — design

A local, bot-free meeting note-taker: detect the meeting, capture **my voice (mic)** and
**everyone else (system audio)**, transcribe on-device, attribute every word to a named
speaker, and produce notes. Nothing leaves the machine, except the call's audio of a
meeting recorded in *Précis* mode (§2.4.1, FLU-132).

Status: **built for macOS (milestones 1–3), never run on a real call yet.** The pure logic
(`FluenceMeetingCore`, `FluenceNotesCore`) is unit tested against the contracts in
`Tests/FluenceMeetingCoreTests/`; the app code is compiled by CI. Versions checked 2026-10-07.

### Where things are

| Piece | Code |
|---|---|
| Model, merge, echo dedupe, word→speaker, naming, VAD cutting | `Sources/FluenceMeetingCore/` |
| Detection (mic in use, browser titles, calendar) | `Notetaker/MeetingDetector.swift`, `CalendarContext.swift`, `MeetingWindowReader.swift` |
| Capture (process tap, meeting mic, encrypted spool) | `SystemAudioTap.swift`, `MicCapture.swift`, `MeetingAudioSpool.swift` |
| Echo cancellation, VAD, Parakeet per utterance | `ChannelPipeline.swift`, `MeetingSpeechModels.swift` |
| Final pass: diarization, naming | `MeetingFinalizer.swift` |
| Orchestration and panels | `MeetingController.swift`, `MeetingSession.swift`, `MeetingPanels.swift` |
| Notes (Foundation Models map-reduce), library, export, settings | `Notetaker/Notes/`, `Notetaker/Library/`, `Notetaker/Settings/`, `Sources/FluenceNotesCore/` |
| Encrypted storage | `MeetingStore.swift` |

Since FLU-12 (`docs/DESIGN-FLU-12.md`) the meetings live in the main window's sidebar
(*Toutes les réunions*, *À venir*), a recording shows a detection card, then a pill that
unfolds into a panel, plus a "Réunion en cours" banner in the main window, and red marks a
meeting recording only. Meeting settings are split between *Réunions* and *Confidentialité*.

Deviations from the design below: utterances are capped at **14.5 s** (Parakeet's single-pass
window, to avoid FluidAudio's chunk seams); live labels are **You / Others** by channel (shown as *Vous* / *Les autres*) and
speaker names arrive with the final pass (no live diarizer). Voice prints were removed on
2026-12-10 (FLU-158, Clément): nothing ever enrolled one.

## Decisions (FLU-9, Clement, 2026-10-07)

| # | Decision |
|---|---|
| 1 | Hardening first (FLU-1…FLU-4), then the Notetaker (FLU-6…FLU-8). |
| 2 | Meeting audio is **not kept** by default; a per-meeting checkbox keeps it. |
| 3 | Voice prints are **opt-in, off by default**; names come first from Zoom/Teams/Meet and the calendar. Removed in FLU-158. |
| 4 | FluidAudio is upgraded 0.15.6 → 0.17.5 at the start of the Notetaker. |
| 6 | The product is named **Fluence**. |
| 7 | Windows hardware testing later; the Windows port (FLU-10) waits. Superseded: the Windows app was removed (FLU-75). |

---

## 1. What Wispr Flow does, and where we differ

Wispr Flow Notetaker (macOS since 2026-08-05, Windows since 2026-09-15):

- Bot-free: records mic + system audio locally, **transcribes and summarises in the cloud**.
- Detection: Google/Outlook calendar reminders + "automatically detect any call", with a
  *Meeting detected* card and a 5–60 s countdown (default 10 s); browser meetings need
  Accessibility. Shortcut ⌥M. Stops on call end, 10 min of silence, event end, max 2–3 h.
- Speakers: live labels "You / Others" by audio source; names read from **Zoom/Teams/Meet
  display names via Accessibility**; numbered elsewhere; rename once, applied everywhere;
  post-processing removes mic echo. Independent reviews rate attribution its weakest part.
- Notes: Recap, Next Steps (owner + verb), Decisions, Transcript; "My thoughts" side notes;
  Ask-your-meetings chat; Markdown export; MCP access.
- Consent: automatic notice posted in the meeting chat (default on).
- 22 languages for Notetaker. Transcripts kept forever by default, audio 7 days.

**We keep** the UX (detection card, You/Others by channel, names from the meeting window,
rename-once, Recap/Next steps/Decisions, Markdown export, consent notice). **We drop** the
default countdown (FLU-34): our card asks and records nothing until a click.
**We differ** on processing: everything on-device, audio discarded by default, encrypted
storage, and real acoustic diarization of the remote side instead of relying on display
names alone.

---

## 2. Architecture (macOS first)

```
 Detector ──► MeetingSession ◄── Calendar (EventKit, attendees)
                 │
      ┌──────────┴──────────┐
  MicCapture            SystemCapture (Core Audio process tap,
  (AVAudioEngine)        scoped to the meeting app)
      │                      │  (reference)
      ▼                      │
  Echo canceller ◄───────────┘   FluidAudio LocalVqeManager, bypassed on headphones
      │                      │
  VAD (Silero)          VAD (Silero)
      │                      │
  ASR per utterance     ASR per utterance          Parakeet v3 / ultra, word timings
      │  speaker = Me         │
      │                  Diarizer (system channel only)
      │                      │  speaker = S1…Sn → names
      └──────► Merger ◄──────┘   time-ordered, dedupe mic/system echo
                 │
          Encrypted store ──► Notes (Foundation Models map-reduce) ──► Markdown export
```

### 2.1 Detection
- Listener on `kAudioDevicePropertyDeviceIsRunningSomewhere` (same signal as the orange
  mic dot) → enumerate audio process objects, filter `kAudioProcessPropertyIsRunningInput`
  → PID → bundle ID. Poll per-process properties on device change; their own listeners are
  unreliable.
- Browser meetings (Meet in Chrome/Arc/Safari): read window/tab titles through
  **Accessibility**, which the app already holds — not `CGWindowList`, which needs Screen
  Recording.
- EventKit: match an event with a conferencing URL in the current window; gives title and
  attendees.
- UX: *Réunion détectée* card, **records only after a click** (FLU-34, decided in FLU-39):
  *Enregistrer* / *Pas cette fois*, and a one-click copy of the FR/EN notice for the call's
  chat. A card left alone records nothing. Recording on its own after 10–60 s exists only
  as a setting the user turns on (*Enregistrer sans clic*); the card then counts down.
  Ignoring a card is not consent: in France a recording is presumed accepted only when made
  openly (Code pénal art. 226-1). The pure clock is `DetectionOffer` (FluenceMeetingCore,
  tested); the old `notetaker.countdownSeconds` (10 s by default) is dropped, not carried
  over. Reference implementation: Hyprnote/anarlog `crates/detect`.

### 2.2 Capture
- System audio: **Core Audio process tap** (`CATapDescription.bundleIDs`, macOS 26) →
  private aggregate device hosted on the **built-in output** (survives Bluetooth profile
  switches). Permission: `NSAudioCaptureUsageDescription` (TCC "System Audio Recording
  Only"), lighter than Screen Recording. Browsers render from helper processes: tap the
  whole helper family, resolved at runtime. Reference: insidegui/AudioCap.
- Known traps: permission denied = `noErr` + all-zero buffers; taps can go silent after a
  sample-rate change or AirPods sleep → **zero-buffer watchdog** that rebuilds the tap when
  the meeting app is outputting but samples are zero for 5 s, then on a backoff of
  5, 10, 20, 40 and 60 s with no cap (`TapWatchdog`, FLU-32); from the second rebuild the
  panel says the call's sound is cut and when the next try comes, and the message goes when
  sound returns.
- Audio blocks wait in bounded queues (10,000 blocks per channel) for transcription. A
  block dropped because a queue is full is counted (never its content), logged, and the
  panel says that part of the audio could not be kept (`DroppedAudio`, FLU-32).
- Mic: a second `AVAudioEngine`, independent of the dictation one. Both streams stamped on
  the host clock (`AudioChunk` gains `hostTime` and `source`).
- ScreenCaptureKit only as a fallback.
- **Ahead of the first call** (FLU-45): « Préparer les réunions » (Settings › Réunions and the
  onboarding's meetings step) asks the microphone, the call's sound and the calendar, and
  downloads the four models (Parakeet ~600 MB, VAD ~2 MB, LocalVQE ~19 MB, offline diarizer
  ~30 MB) into the folders their loaders read, with progress. The call's sound has no public
  status query: a 2-second global tap with its audio dropped makes macOS ask, and any tap start
  sets `meetingPreparation.systemAudioAsked`. The card says "Demandé", never "Autorisé". It
  runs only on a click, never during a dictation or a meeting (`AppUpdater.isBusy`). Pure
  logic: `MeetingReadiness` (FluenceCore, tested).

### 2.2.1 Meetings that survive real calls (FLU-32)
- **Back to back**: a call starting while the previous meeting is being finalised is
  offered and recorded; the final pass runs beside it (`MeetingController.finalizing`), and
  `isBusy` stays true until every final pass is done, so no update relaunches the app under
  one. The detector marks an app offered only when the card was actually shown; a call
  that could not be offered (another one is recording) comes back on a later poll.
- **Lock and sleep** (`StopPolicy.reason(for:)`): a locked or dark screen keeps recording,
  and idle sleep is held off by a power assertion
  (`kIOPMAssertionTypePreventUserIdleSystemSleep`) only while recording; real sleep and fast
  user switching stop and save. After any automatic stop the call can be offered again;
  after the user's own Stop it is not, until the app leaves the microphone.
- **Saves**: the meeting is saved every 10 s while recording. The spool, the recording
  marker and the recovery count are deleted only once the final save succeeded; a failed
  save keeps them and says so, and recovery tries again at the next launch.
- **Recovery** (`RecoveryPlan`): each attempt on an interrupted meeting is counted in
  `recovery.attempts` beside the marker *before* it runs, so a crash inside the final pass
  counts too. After two attempts the files stay as they are and the user is told once.
- **Quitting during a recording** (FLU-54, `QuitPlan`): ⌘Q, « Quitter Fluence », the Dock or
  another app's quit event asks « Arrêter et enregistrer la réunion ? » (*Arrêter et
  quitter* / *Annuler*); a log out, restart or shut down (the quit event carries a `why?`
  reason) stops and saves without asking. Fluence then stops the meeting, takes in its last
  sentences, saves the transcript and waits for the final pass, at most 30 s (15 s for a log
  out). Past that it quits anyway: the transcript is on disk, the marker stays, and the
  next launch's recovery runs the final pass. A quit while only a final pass runs does not
  ask or wait: recovery finishes it. `applicationWillTerminate` also saves a meeting still
  recording, as a last resort.
- **Failed utterances** (FLU-54, `TranscriptionRetry`): an utterance the engine could not
  transcribe (offline before the first download, a model error) is kept as a time span in
  the encrypted meeting (`Meeting.untranscribed`, saved by the autosave too), never its
  text or audio outside the spool. At the end of the meeting each is tried once more, from
  the analysed history when it still holds it, otherwise from the spool (captured audio,
  before echo cancellation). If the engine cannot even load, nothing is tried. Speech
  still missing keeps the spools and the marker (`MeetingCompletion`), the panel says so,
  the notes wait, and recovery at the next launches transcribes the spans from the spool
  before the final pass (two launches, `RecoveryPlan`). When recovery gives up, the notes
  are written from what was transcribed.

### 2.3 Echo and bleed
On speakers, the mic hears the remote side → duplicated text attributed to "Me".
1. `LocalVqeManager` (FluidAudio ≥ 0.17.5, Apache-2.0, **beta**): `enhance(mic:reference:)`
   with the tap as reference; ~1.2 ms per 16 ms hop. Bypassed when output is headphones.
2. Backstop, always on: drop a mic segment whose normalised tokens match a system segment
   (Jaccard > 0.6 within ±1.5 s).

### 2.4 Transcription
- Per channel: **Silero VAD** (`VadManager`) → utterances capped at 15–25 s → Parakeet per
  utterance → word timings offset by utterance start. Avoids chunk-seam errors (dropped,
  glued or duplicated words) that FluidAudio documents for fixed windows.
- Model: Parakeet v3 (25 EU languages incl. French, auto language ID, FLEURS FR ≈ 5 % WER),
  or **Parakeet ultra** (FluidAudio ≥ 0.17.3, same API, better on all 24 measured languages).
  Not Phonon-2 (English-only).
- Dictionary: `DictionaryCorrector` per segment; FluidAudio `CustomVocabularyContext` for
  biasing Parakeet (also fixes the dictation gap).
- Live transcript in a window that never takes focus; final pass replaces it.
- Memory bounded: audio spooled to an encrypted temp file, never one growing `[Float]`.

### 2.4.1 Précis mode: the call transcribed by ElevenLabs (FLU-132)
Clement's decisions (2026-11-12, « 1 A / 2 A / 3 A / 4 A »): **after** the meeting, not live;
**ElevenLabs separates the voices**; the **notes stay on the Mac**; **automatic** in Précis
mode (Réglages › Transcription, `Settings.cloudProvider == .elevenLabs` and a key saved).
- **Decided at recording time** (`Meeting.cloudAllowed`, set in `begin()`): only a meeting
  recorded in Précis is ever sent, and only if Précis still has its key when the final pass
  runs. A meeting recorded in Privé stays on the Mac even if Précis is turned on before its
  final pass or its recovery. In Privé nothing changes.
- **Said where it matters**: the consent notice (`ConsentNotice.text(_:cloud:)`: « vos voix
  sont transcrites par ElevenLabs »), the live panel (« ElevenLabs après l'appel » instead of
  « sur ce Mac »), the first-meeting line of the detection card, the Préparer card's ⓘ,
  Réglages › Réunions (amber line) and the Précis note in Réglages › Transcription. A meeting
  being recorded uses its own flag; anything before a recording follows the current mode.
- **Only the call's channel is sent.** The mic spool is written before echo cancellation, so on
  speakers it holds the call's echo; a cloud transcript of it merged echo and reply into one
  segment, and the echo dedupe then dropped the user's words or kept the call's as « Vous »
  (audit A3-4). The mic keeps its live, echo-cancelled segments, the user's by construction.
- What is sent (`MeetingCloud`, `CloudRequest.meeting`): the call's spool, decrypted **in
  memory** a minute at a time straight into the multipart body (the channel is held once,
  about 115 MB an hour; no codec, nothing written to disk), as 16 kHz 16-bit mono PCM
  (`file_format=pcm_s16le_16`), uploaded from memory (`URLSession.upload(for:from:)`,
  ephemeral session) to `api.elevenlabs.io/v1/speech-to-text` with `model_id=scribe_v3`,
  `timestamps_granularity=word`, `tag_audio_events=false`, `diarize=true` and the
  dictionary's terms as `keyterms` (at most 100, the dictation's list). No `language_code` (a
  meeting is not always in the dictation's language) and no `num_speakers` (rarely known for
  sure; the window/calendar cap applies afterwards in `SpeakerConsolidation`, as for the local
  diarizer). ElevenLabs takes up to 5 GB.
- What comes back is read by `CloudTranscript` (FluenceMeetingCore, tested): words of type
  `word` with `start`, `end`, `speaker_id`, cut into segments where `UtteranceSegmenter`
  would cut (0.5 s pause, 14.5 s) and at each speaker change, one `SpeakerTurn` per
  segment. These replace the live system segments and the local diarizer's turns;
  consolidation (by time: no embeddings, so no voice prints), `SpeakerAssignment`, the echo
  dedupe of `TranscriptMerger`, naming and notes run unchanged. Call spans the live pass
  missed (`untranscribed`, FLU-54) are covered by the whole-spool transcript.
- Wait: **one deadline for the whole cloud pass**, upload and retry included: `60 s + 0.25 ×
  audio`, at most 15 min (`CloudFallback.meetingDeadline`); one retry after 10 s on 429 / 5xx
  inside it. Past it, the Mac takes over.
- **Fallback**: no key, a refusal, the network, the deadline, a malformed answer, or no word
  where the live pass heard some → that meeting's whole final pass runs on the Mac as before.
  Logged as a kind and counted in Diagnostics (`meeting.cloud.fallback`); never a body.
- **Survival**: the cloud step is part of the final pass, so a quit during the upload leaves
  the marker and the next launch's recovery tries again (two attempts, `RecoveryPlan`),
  falling back to the Mac the same way, and only for a meeting recorded in Précis.

### 2.5 Speaker diarization and naming
- **Mic = Me. Diarize the system channel only.** Fewer speakers to separate, and my own
  voice can never be split into clusters.
- Live: Sortformer (4 slots) or `Nemotron3Diarizer` (8 speakers, ~2.9 s latency — **licence
  to check**: final model OpenMDW 1.1, preview evaluation-only; French untested).
- Final, after the meeting: `OfflineDiarizerManager` (pyannote-style segmentation +
  WeSpeaker + VBx; 15.1 % DER on VoxConverse at 122× real-time) relabels everything.
- **Consolidation before attribution (FLU-22)**, `FluenceMeetingCore/SpeakerConsolidation.swift`,
  contract `Tests/FluenceMeetingCoreTests/speaker-consolidation-vectors.json`: VoIP audio
  splits one person into several clusters and a cough becomes a voice, so the diarizer's voices are merged when their
  embeddings reach cosine 0.68, a voice heard less than min(8 s, 3 % of remote speech) joins
  the closest major voice, and the count is capped by the call window's participants (or the
  calendar's invitees + 1). The cap is also FluidAudio's `maxSpeakers`. The thresholds are a
  first setting, to calibrate on the planned diarization bench (§5).
- Word → speaker: each word goes to the speaker with the most activity over its time span.
- Names, in order of confidence:
  1. Display names read from the Zoom/Teams/Meet window via Accessibility, matched to the
     active-speaker indicator over time (what Wispr and Granola do).
  2. Calendar attendees as the candidate list and the speaker-count hint.
  3. Manual rename, applied to every segment of that speaker and remembered. Renaming a
     voice to another speaker's name, or picking one under « Même personne que », **merges**
     the two voices (FLU-22); the user's own voice can absorb another, never the reverse.
- Voice prints (biometric data) were planned and removed unused (FLU-158). A `VoicePrints`
  folder an older version left is not deleted automatically; « Tout effacer » removes it.

### 2.6 Notes
- Apple Foundation Models: 4,096-token context shared by prompt and output → **map-reduce**.
  Chunks of ~2.2 k estimated tokens on speaker-turn boundaries, 1,000 tokens kept for the
  answer; map = `@Generable` extraction (recap points, decisions, action items with owner
  and due date, open questions; at most 6/8/6/5 per part); reduce = merge + final prose.
  Size chunks with `tokenCount(for:)`.
- **Long meetings (FLU-21)**: a part whose answer is cut off (`GeneratedContent.ParsingError`
  since macOS 27), overflows or is refused is halved and redone, down to three levels; a
  consolidation group that fails is merged in code; the final call is retried once on a
  trimmed input. One hard part no longer fails a whole meeting. The log names the failing
  call, its size and the error's kind — never content.
- **Retries (FLU-54, `NotesRetry`)**: a model call that times out or finds the model busy
  (rate limited, another request) is tried again, three tries in all, each with a longer
  limit (90, 135, 180 s); a busy model waits 10 s then 30 s. Notes still owed are kept on
  disk beside the meeting (`notes.job`: a count and a failure label, nothing of the
  meeting), so a quit or a crash mid-generation, a timeout or a busy model is taken up
  again about 20 s after the next launch, at most twice; waiting for Apple Intelligence
  uses no tries. A lasting failure (too short, declined, language, empty) is not retried
  but its reason is shown again after a restart.
- Output: Recap, Next steps, Decisions, full Transcript with speakers and timestamps, my
  side notes. Templates (1:1, client call, stand-up) as prompt presets.
- Search across meetings (local full-text index). Export Markdown; copy uses concealed /
  transient pasteboard types.
- Fallback when Foundation Models is unavailable: transcript only, no invented summary.

### 2.6.1 Importing past meetings (FLU-16)
- "Importer" in the meetings list, or files dropped on it, or pasted text. Formats (Clement,
  2026-10-07: "A + B"): text and Markdown (`Name: text`, `[mm:ss] Name: text`, Otter's
  `Name  0:15` header, Google Meet's time lines, `# Title`), WebVTT (Zoom `Name:` prefixes,
  Teams `<v Name>` spans) and SubRip. Audio and video files too (FLU-158, below).
- Reading rules: `FluenceMeetingCore/TranscriptImport.swift`, contract
  `Tests/FluenceMeetingCoreTests/transcript-import-vectors.json`.
- One confirmation per file: title (Markdown heading or file name), date (the file's), and
  which speaker is the user (guessed from the Mac account's name). Names from the file are
  kept as typed by the user (`nameSource = user`), one speaker per person however the file
  spells them (case and accents ignored); section headings (« Workflow: », « Agenda : »,
  « Prochaines étapes : »…) are never speakers (FLU-22); turns without a name share one
  numbered speaker; untimed text is laid out at 150 words a minute.
- Saved like any meeting (`trigger = imported`, `importedFrom` = the file name), encrypted,
  then notes are written by the same queue as for a recorded meeting. Logs carry the format
  and counts only.
- **Audio and video files (FLU-158).** m4a, mp3, wav, aiff, caf, flac, Ogg Opus (WhatsApp)
  and the sound of mp4 / mov, as AVFoundation reads them; up to 4 h (`AudioImport.longest`).
  `MeetingAudioImport` reads the file in place (security-scoped, never copied), decodes it to
  16 kHz mono 16-bit in memory (~115 MB an hour), then runs the call channel's path: Silero
  VAD, `UtteranceSegmenter` cuts, `ChannelPipeline.transcribe` per cut (hallucination guard,
  dictionary, numbers), the finalizer's voices (`MeetingFinalizer.voices`: diarizer and
  consolidation, no cap) and `SpeakerAssignment`. Engine: Cohere in Précis when on disk
  (Parakeet takes over if it fails), Parakeet otherwise — Cloud included: an imported file is
  never sent. Parakeet missing: a short line, no download. The voices reach the same draft
  as « Intervenant n » for « Qui êtes-vous » and stay unnamed in the meeting; the words keep
  their timings. No audio is kept with the meeting. Progress in the sheet, « Annuler » stops
  the work and saves nothing.
  Measured on this Mac (M-series, other builds running): 10 min of FLEURS clips in 8.4 s with
  Parakeet (68× real time, rough WER 8.4 %) and 18.7 s with Cohere (31×, 11.2 %); 57 min with
  Parakeet in 47 s (73×, peak 670 MB with the models). Diarization is ~3 s per 10 min.

### 2.7 Data protection
- Per-meeting AES-256-GCM key, wrapped by a master key in the login Keychain; deleting a
  meeting deletes its key with its files. The wrapped key is a file like the others, so on an
  SSD deletion relies on FileVault / APFS, not on the wrapping; the login keychain's
  `…ThisDeviceOnly` flag is not enforced (it follows Migration Assistant).
- Raw audio **not kept** by default: encrypted spool until the final diarization pass, then
  deleted. Keeping audio is an explicit per-meeting choice.
- Retention setting for transcripts/notes; purge on launch; data folder excluded from
  Spotlight and backups.
- No transcript text, names or e-mails in logs.
- Consent: visible recording indicator, one-click consent notice (FR/EN) to paste in the
  meeting chat, "mic only" mode. France: Code pénal art. 226-1 (recording private speech
  without consent).

---

## 3. Windows

Removed. A C# port of this pipeline (FLU-10) lived under `windows/`, never ran on Windows
hardware, and went with the Windows app on Clement's decision (FLU-75); it is kept under the
tag `windows-archive`.

---

## 4. Milestones

1. **Capture & local transcript** (macOS): detection, dual capture, AEC + dedupe, VAD +
   Parakeet per channel, live "Me / Others" transcript, encrypted store, consent.
2. **Speakers**: system-channel diarization, word→speaker, names (window, attendees,
   rename).
3. **Notes**: map-reduce summary, templates, search, Markdown export, retention.
4. **Windows port**: dropped, the Windows app was removed (FLU-75).

## 5. Evaluation

"Complete and perfect transcription" needs a number. Before milestone 2, add a meeting
benchmark to `bench/`: a handful of real recordings (FR and EN, headphones and speakers,
2–6 speakers) with reference transcripts, scored on **WER** and **cpWER / DER** (speaker
attribution). Every change to VAD, AEC, model or diarizer is judged against it.
