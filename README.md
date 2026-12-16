# Fluence

Push-to-talk dictation for macOS. Hold a key, talk, release — cleaned-up text
lands in whatever text field has focus. The macOS app is in French, in Clement's own look:
light canvas, rounded white cards, an aqua-blue accent and the Aqua orb (see the design
system in [`AGENTS.md`](AGENTS.md)). A Wispr Flow-shaped app, built native and **on-device by
default**: speech, cleanup and storage stay on the machine unless you turn on the optional
cloud engine (ElevenLabs, with your own API key).

**Status (October 2026).** Dictation works end to end and was in daily use under the app's
previous name. The October 2026 hardening (encrypted history, no transcript text in logs,
safe clipboard, no clipped words, session races, device changes) is typechecked and unit
tested but has not yet been exercised by hand. Audit: [`docs/AUDIT-2026-10.md`](docs/AUDIT-2026-10.md).

---

## Installing a release (for someone who is not building it)

Download `Fluence-<version>.zip` from the release page, unzip it, drag **Fluence** to
Applications. It needs a Mac with Apple silicon on macOS 26 or newer. The build is signed
but **not notarized** (no Developer ID, FLU-39), so macOS blocks the first launch of a
downloaded copy until System Settings › Privacy & Security › *Open Anyway*; updates then
install without that step. The step-by-step guide, in French:
[`docs/installer-sur-un-autre-mac.md`](docs/installer-sur-un-autre-mac.md). The licences of
what Fluence is built on are in [`Resources/THIRD-PARTY-NOTICES.txt`](Resources/THIRD-PARTY-NOTICES.txt)
(`make notices` regenerates it).

## Quick start (building it yourself)

```bash
make install   # compile, bundle, sign, then quit the old copy, replace it in /Applications, launch
```

Needs **Xcode 26** (the Command Line Tools alone cannot compile SwiftUI's `@State` macro).
It needs two permissions for normal use, granted by you in a macOS prompt or System Settings:

| Permission | Granted in | Used for |
|---|---|---|
| **Accessibility** | System Settings ▸ Privacy & Security ▸ Accessibility | The AX text insert and ⌘V paste; the event tap for Esc, ⌃⌘V/⌃⌘C and modifier-only shortcuts |
| **Microphone** | The macOS prompt, the first time Fluence needs it (after a refusal: System Settings) | Recording your voice, for dictation and for the meeting notes |

On first launch a **Set up Fluence** window walks through five steps (FLU-158): *Autorisations*
(both grants on one page, moving on by itself once they land, with « Réparer » for a stuck
Accessibility grant), *Micro* (« Automatique » or a device, with a live level on the chosen
one), *Raccourcis* (both shortcuts, recorded in place and tested by holding them — the hold
starts no dictation there), *Essayer* (a real dictation typed into the page) and *Réunions*,
optional (call detection, Calendar, and an import when another app's data is found).
Parakeet's download runs on in the sidebar meanwhile. Reopen it any time from Réglages ›
À propos: *Assistant de configuration*

A shortcut with a key (the default **⌥ Espace**) is registered with Carbon and works at once,
even before Accessibility is granted (the paste then goes through System Events); the event
tap arms itself as soon as Accessibility is granted — no restart. Hold **⌥ Espace** and talk.

### Shortcuts

| Press | Does |
|---|---|
| Hold the shortcut (⌥ Espace by default) | Dictate; let go to type |
| Tap the shortcut | Hands-free: keeps recording until the next press |
| Press again (or the HUD's ✓) | End hands-free and type |
| Modifier-only shortcut (e.g. ⌃ ⌥) + Space | Hands-free, from a hold |
| Esc | Cancel the dictation in progress — nothing is typed |
| The Command Mode shortcut (⌘ ⌥ by default) | **Command Mode**: say how to change the selected text ("make it shorter", "traduis en anglais"); with nothing selected, the whole field is rewritten |
| ⌃⌘V / ⌃⌘C | Paste / copy the last transcript |

Both shortcuts are recorded in Réglages ▸ Dictée: any combination of at
least two keys (a modifier and a key, or two modifiers).

Space and Esc are only swallowed while they act on a dictation; otherwise they reach the app
as usual. Command Mode rewrites with Apple Intelligence on this Mac, never in the cloud (in
Cloud mode the spoken instruction itself is transcribed by ElevenLabs, like any dictation). It
refuses password fields, and replaces nothing if the selection changed while it worked. Its
shortcut and the ⌃⌘V / ⌃⌘C pair are in Réglages ▸ Dictée, whose « Gestes » row lists every gesture.

The bundle ID is `io.github.clementvnrd.fluence`. Settings, dictionary, history and snippets
from the app's previous identity (`ai.pivotstudio.murmur-youtube`) migrate on first launch,
**file by file** (FLU-11): `MurmurYouTube/dictionary.txt` is moved into
`Application Support/Fluence/` or merged entry by entry into the one already there;
`MurmurYouTube/runs.jsonl` is sealed into the encrypted history and the plaintext removed only
after the sealed write succeeded; `ai.pivotstudio.murmur-youtube/snippets.json` is sealed into
`snippets.sealed` the same way; Whisper models already live in `Fluence/WhisperModels/`. The
permissions have to be granted once more, because macOS keys them to the bundle ID.

### Why rebuilding keeps the permissions

macOS's privacy database (TCC) records, for every grant, the app's code-signing requirement as
well as its path. An ad-hoc signature is new at each build, so a rebuilt app no longer matches
what was stored. Misleadingly, System Settings still shows the Accessibility switch on while
macOS treats the app as untrusted, and toggling it changes nothing: the entry itself is stale.

So the Makefile signs every build with a stable identity (Developer ID or Apple Development, via
`security find-identity`, falling back to ad-hoc). With an ad-hoc signature, expect to
re-grant after rebuilds, and expect one Keychain prompt per rebuild for the encryption key
("Always Allow").

Stuck permission? Don't flip the switch: « Réparer » in the app, or reset Fluence's entry and re-grant:

```bash
tccutil reset Accessibility io.github.clementvnrd.fluence
tccutil reset Microphone   io.github.clementvnrd.fluence
```

Always give the bundle ID: `tccutil reset Accessibility` without one clears it for every app on the
machine. Then quit System Settings entirely (⌘Q) before reopening.

> **Keep the build out of iCloud.** If the repo lives under a file-provider synced folder,
> the sync engine can corrupt an `.app`'s signature. `make install` stages and signs in
> `~/Library/Caches/FluenceBuild/<checkout>/` and runs the copy in `/Applications`.

Other targets: `make app` builds and signs the bundle in `~/Library/Caches/FluenceBuild/<hash>/`
without installing; `make run` then opens that staged copy; `make check-app` adds the bundle
checks and a `--selftest` launch, as CI does (`PUBLIC=1` for a build for others); `make notices`,
`make icon`, `make release` (`docs/RELEASING.md`); `make clean` removes the scratch and staging folders.

---

## What happens to the words

Everything below runs on the Mac. Réglages ▸ Transcription (cleanup level) and
Texte; the main window's Dictionnaire and Snippets pages.

**Cleanup levels.** *None* types what the engine heard. *Light* (the default) applies
Clement's repairs — "scratch that" / "efface tout", self-corrections ("mardi, en fait
mercredi"), stutters and repeated words, spoken lists ("premièrement…", "tiret") — removes
fillers, turns spoken punctuation into marks ("new line", "open paren"; in French "à la
ligne", "virgule", "point d'interrogation", "ouvrez les guillemets"…) and fixes spacing and
capitals — deterministic, instant. *Medium*, *High* (Apple's on-device model) and the per-app
*Styles* were removed on 2026-12-10 (FLU-158); a stored Medium or High reads as Light. The old
on/off switch migrates once to None / Light. *Formatage code & terminaux* (on by default) turns spoken symbols into code ("double tiret
amend" → `--amend`, "accolade ouvrante" → `{`) and drops the final full stop of a one-line
command, in editors and terminals.

**Languages.** No language to choose (FLU-158): Parakeet and Cloud detect it among the 25
European languages, Cohere (Précis) among its 14, Apple's engine, while it stands in, listens in the Mac's language, and
cleanup detects each dictation's language. English and French have their own fillers,
spoken punctuation; French also gets its typography (non-breaking
space before `; : ! ?` and inside « »). Fillers that are also words — "ben", "genre", "du
coup", "point", "deux points" — are only removed or converted where they can't be words;
"voilà" is left alone.

**Snippets.** Say a trigger (≤ 60 characters) and get a stored text (≤ 4,000), on its own
or inside a sentence (Réglages ▸ Texte ▸ *Snippets en milieu de phrase*; off, only a trigger
said alone fires) — matched as whole words, ignoring case and accents, longest trigger
first. The text is typed exactly as stored: cleanup and the dictionary never touch it, only
`{date}` and `{heure}` are filled in (« 1er mars 2026 », « 09:05 »). Each snippet has its own
switch, and "insert / colle / insère" before a trigger still expands it. In the add sheet,
*Dire* records the trigger as the engine writes it (raw, what matching compares); *Tester* on
a card says whether what it heard fires. The capsule shows « Snippet « … » » for 1.5 s when
one fired. Sealed on disk like history.

**Dictionary helpers.** *Learn from my corrections* (off by default) re-reads the text field for
20 seconds after typing; when you correct a name Fluence wrote, the main window offers to
add it. Nothing is added without you, nothing read is kept, password fields are never read.
The *Corriger* button on a transcription opens a sheet where you
fix the text; the changed words become dictionary corrections. *Lexique Tech* seeds the
dictionary with developer vocabulary and franglais. *Apprendre les termes fréquents* and
*Scanner un projet…* were removed (FLU-158).

---

## Running beside another dictation app

- **Bundle ID** — TCC keys Accessibility and Microphone to it, so grants here never affect
  another app.
- **Executable `Fluence`** — the `Makefile` only ever `pkill -x`es that name.
- **Shortcuts are configurable.** A shortcut with a key is registered with Carbon, which
  gives it to the first app that asks: a second dictation app bound to the same combination
  will not see it. Give each dictation app its own shortcut.

---

## Data protection

| What | Where | How |
|---|---|---|
| History | `~/Library/Application Support/Fluence/history.sealed` | One AES-256-GCM sealed line per dictation; key in the login Keychain (never synced to iCloud; the login keychain itself moves with Migration Assistant and its own backups). Retention: don't keep / 1 day / **30 days (default)** / forever. If the Keychain refuses, nothing is written. |
| Dictionary | `…/Fluence/dictionary.txt` | Plain text on purpose — it is meant to be edited by hand. Backed up by Time Machine, with the `dictionary.txt.bak` kept before a save that would empty it. |
| Snippets | `…/Fluence/snippets.sealed` | Sealed like history (they hold addresses, numbers, signatures). If the Keychain refuses, nothing is written and the file is never overwritten. |
| Meetings | `…/Fluence/Meetings/` | Notes, transcripts and the recording spool sealed with the Vault, one wrapped key per meeting. Audio deleted after transcription unless kept. |
| Diagnostics | `…/Fluence/diagnostics.sealed` | Sealed. Error kinds and codes, never a message or a name; leaves the folder only by « Exporter un diagnostic ». |
| The folder | `…/Fluence/` | Owner-only (0700), never indexed by Spotlight. Time Machine backs it up but leaves out every item except the dictionary: sealed files are noise without the Keychain key. |
| Backup file | `*.fluencebackup`, where you save it | History, snippets, dictionary and meetings, sealed under your passphrase — how sealed data moves to another Mac. |
| Logs | unified log, subsystem `io.github.clementvnrd.fluence` | Counts and timings only — never transcript text. |
| Clipboard | only when AX insertion fails | Marked transient + concealed (clipboard managers skip it), kept off Universal Clipboard, previous contents restored. |
| HUD | | Excluded from screen sharing and recordings. |
| Last transcript (⌃⌘V / ⌃⌘C) | memory only | Gone at quit; never written to disk, whatever the history setting. ⌃⌘C copies to this Mac only. |

Network — every outgoing connection, and nothing else:

* **Speech models, once**, from Hugging Face: Parakeet (downloaded at launch whenever it is
  missing, FLU-158), Cohere Transcribe 2 Nano (569 MB, when « Précis » is chosen, FLU-150) and the meeting models (voice activity, speaker separation) at the first meeting. Apple's
  French speech asset is downloaded by macOS itself.
* **Updates** (every build except a test copy or `FEED_URL=`, FLU-26): the feed baked into the app (`SUFeedURL`) is read
  at launch and once a day, then the new version's archive is downloaded. No system profile is
  sent (`SUEnableSystemProfiling` off); like any HTTP request it carries a User-Agent with the
  app and Sparkle versions. Réglages › À propos turns it off. See `docs/RELEASING.md`.
* **Cloud engine, only in Cloud mode** (Réglages › Transcription › Cloud; Rapide is the
  default, FLU-113, FLU-150): each dictation's audio (Command Mode instructions included) and the
  dictionary's terms (at most 100) go to `api.elevenlabs.io` (Scribe v3) with your own key,
  kept in the Keychain. ElevenLabs may keep what it receives under its own terms: the request does
  not ask for zero retention, which ElevenLabs reserves for enterprise accounts. Cleanup stays on
  the Mac. The local engine transcribes the same audio meanwhile and its text is used when the cloud
  is slow or unreachable; a dictation over 2 minutes is not sent. Only status codes and timings are logged; no cache is kept.
  A meeting recorded in the same mode sends, once it ends, the call's audio (the other
  participants' voices; your mic stays on the Mac) there too, decrypted in memory only, with
  the dictionary's terms, to be transcribed and split by speaker (FLU-132); the notes are still
  written on the Mac. If that fails or takes too long, the meeting is transcribed on the Mac as
  before. A meeting recorded in the private mode is never sent, even if the mode changes later.
  An audio or video file imported as a meeting (FLU-158) is never sent, in any mode: it is
  transcribed on the Mac and read where it lies, never copied.

Never sent otherwise: audio, transcripts, names, history, meeting notes.

---

## Architecture

```
 shortcut ─► HotkeyMonitor ──► DictationController ◄── Settings
                                │  (one session token per dictation)
                     ┌──────────┼──────────────┐
                     ▼          ▼              ▼
               AudioCapture  HUDPanel  TranscriptionEngine (protocol)
         (from key-down, ring          ├─ AppleSpeechEngine (SpeechAnalyzer, streaming)
          buffer, 250 ms tail)         └─ ParakeetEngine (FluidAudio, CoreML)
                     │                         │
                     └──► SpeechGate ──────────┘
                                               ▼
                     DictationPipeline: snippets → detected language → cleanup level
                     (none, or the rules)
                                               ▼
                                DictionaryCorrector (FluenceDictionary)
                                               ▼  (snippet expansions restored)
                            TextInjector ─► focused app      RunLog ─► history.sealed
```

### Design decisions to know first

**The HUD never takes keyboard focus.** `HUDPanel` is a borderless `.nonactivatingPanel` whose
`canBecomeKey == false`. If the overlay took key status, the user's text field would lose
focus and there'd be nothing left to inject into.

**Key shortcuts use Carbon; everything else takes a `CGEventTap`.** Esc swallowing and modifier-only
discrimination only surface through a session event tap — which is why Accessibility is a
hard requirement.

**Capture starts on key-down, before the engine is ready.** Audio waits in memory and is fed
in order once the engine has started, so the first words are not lost; capture runs 250 ms
past release and the converter is drained, so the last word is not either. The mic is
never open while idle.

**Audio ordering is explicit, buffers are copied.** `AudioCapture` yields into an
`AsyncStream` drained by a single task, and always copies the buffer `AVAudioEngine` hands
the tap, because the engine recycles it the instant the callback returns.

**Typing comes before bookkeeping.** Text is injected first; history is written afterwards,
off the main thread.

**Two swappable seams.** `TranscriptionEngine` and `TextFormatter` are protocols.

### Layout

```
Sources/
├── Fluence/                 the app
│   ├── FluenceApp.swift     @main, AppDelegate, menu bar
│   ├── Core/                DictationController, AudioCapture, AudioDevices (mic picker),
│   │                        HotkeyMonitor + CarbonHotkey, TextInjector, CommandTarget,
│   │                        EngineComparison (dev builds), WisprTrigger
│   ├── Transcription/       TranscriptionEngine, ParakeetEngine, AppleSpeechEngine (stand-in),
│   │                        CloudEngine, WisprReader
│   ├── Formatting/          TextFormatter, FoundationModelFormatter (availability), DictationPipeline,
│   │                        CommandRewriter
│   ├── Dictionary/          DictionaryStore (file + watcher), EditWatcher (auto-learn), TechLexicon
│   ├── Snippets/            SnippetStore (sealed)
│   ├── Support/             AppPaths, Vault, HistoryFile, RunLog, Settings, Permissions, Log
│   ├── Notetaker/           meeting notes: capture, library, settings
│   └── UI/                  DesignSystem (tokens), Equipment, AquaOrbView, MainWindow,
│                            SettingsWindow (+ Text/Shortcuts sections), DictionaryPanel,
│                            SnippetPanel, CorrectionQuickSheet, ComparisonWindow, HUDPanel,
│                            HUDView, OnboardingWindow
├── FluenceCore/             pure logic, unit tested: cleanup rules (EN/FR),
│                            languages, French typography, app categories,
│                            snippet matching, edit learning, push-to-talk gestures,
│                            Command Mode checks, speech gate, downmix, sealed history, retention,
│                            Clement's speech repairs, the legacy-data merge
└── FluenceDictionary/        the correction engine, specified by its test vectors
```

---

## Speech engines

| | Parakeet Ultra (FluidAudio) | Cohere Transcribe 2 Nano (FluidAudio) | Apple SpeechTranscriber |
|---|---|---|---|
| Role | « Rapide » (default) and under « Cloud », dictation and meetings; every fallback | « Précis », dictation and meetings | stand-in until Parakeet is downloaded, and the retry when Parakeet fails |
| Dependency | SwiftPM | SwiftPM (same package) | none (macOS 26) |
| Model download | ~600 MB, once, started at launch when missing | 569 MB, when Précis is chosen | OS-managed |
| French, words wrong (FLU-24 bench, M2) | **6.7 % / 11.5 %**, ~0.1 s a dictation | **5.0 % / 9.7 %**, ~0.3 s a dictation | 7.6 % clean, 24 % tech words via webcam |
| Live text while speaking | no (on release) | no (on release) | yes |
| Languages | 25 European, auto-detected | 14, auto-detected | the Mac's language |
| Dictionary biasing | none (CTC rescoring measured worse, removed in FLU-158) | none | yes (`contextualStrings`) |

> Trois modes (FLU-150, décision de Clément du 2026-12-15) : Rapide = Parakeet, Précis = Cohere
> Transcribe 2 Nano en local, Cloud = ElevenLabs. Whisper et Apple (comme choix) restent retirés (FLU-158).

Réglages ▸ Transcription offers three modes: **Rapide** (Parakeet, the default), **Précis**
(Cohere Transcribe 2 Nano, on this Mac: fewer errors, about three times slower; Parakeet
dictates until its model is downloaded, and takes over a meeting if Cohere fails) and
**Cloud**, the opt-in cloud engine (ElevenLabs), with Parakeet as its fallback. Whisper and the
first Cohere Transcribe (MLX) were removed from the app; models of theirs left on a Mac are listed in Réglages ▸ Transcription ▸ Avancé ▸ *Modèles sur ce Mac* as unused, deleted
only on a click. `docs/SPEECH-MODELS.md` keeps the bench and the verdict on every model
measured. The microphone is chosen in Réglages ▸ Dictée (any input, without changing the
Mac's default).

**Compare mode** (developer builds only: `make install`, not `make release`) runs Apple,
Parakeet and Cohere (each once on disk) on one recording and shows them side by side — and types nothing. If Wispr Flow is
installed and its key was held for the same utterance, its result (read-only from its local
database) joins the comparison.

---

## Testing without a Mac app build

```bash
swift test --filter VectorTests        # the dictionary contract (test vectors)
swift test --filter FluenceCoreTests   # cleanup guard, speech gate, history lines…
```

CI (`.github/workflows/macos.yml`) builds the whole app with Xcode 26 and runs every test
target on each pull request.

---

## Not built yet

Tracked in Linear (team FLU):

1. **Context awareness** — reading the text around the caret to spell names right (opt-in).

Not planned: **notarization**. There is no Developer ID (decided 2026-10-08, FLU-39), so the
first copy of Fluence on another Mac opens only after System Settings › Privacy & Security ›
*Open Anyway*; the updates it then receives install without that step.

---

## Licence

**Français.** Fluence est sous licence **PolyForm Strict 1.0.0** (`LICENSE.md`) : vous pouvez lire
le code et utiliser l'application pour vous-même, sans but commercial ; vous ne pouvez ni la
redistribuer, ni la modifier, ni la vendre. Ce n'est pas une licence « open source » : le code est
visible, il n'est pas libre.

**English.** Fluence is licensed under the **PolyForm Strict License 1.0.0** (`LICENSE.md`): you may
read the code and use the software for non-commercial purposes; you may not distribute it, change
it or build on it. Source-available, not open source.

The lines still carried over from the project Fluence started from are not covered by this
licence (see `LICENSE.md`).

### Lines still identical to the starting project (macOS app)

In October 2026 every block of the macOS app still attributed to the starting project's author
(426 blocks, 1,275 lines, measured with `git blame -w -C -C` against upstream `b3b45ab`) was cut
out, described in words only, and written again by people who had never seen it (FLU-76). Only
101 lines came back different. The rest came back **identical**: declarations
(`private let hotkey = HotkeyMonitor()`), single calls into Apple's frameworks
(`try engine.start()`) and view settings dictated by the design system. Anyone writing that
behaviour writes those lines that way, so Git still attributes them to the old author. Clement
chose to keep them as they are rather than rename the app's types to lower the count (FLU-76,
answer « A »). The git history keeps the original code.
