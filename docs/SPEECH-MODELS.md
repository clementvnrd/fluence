# Speech models for French dictation (FLU-24)

Clement, 2026-10-08: "les modèles sont catastrophiques, la dictée ne marche pas". He dictates
mostly in French, on a MacBook Air M2 (16 GB), often through a C920 webcam a metre away. His
settings were Whisper, model Small, which the app labelled "Recommandé".

## The bench

`bench/french` runs each engine **the way the app runs it** (same models, same decoding
options, French) on four sets, and scores the share of words wrong (WER, corpus level, after
lowercasing and removing punctuation; numbers are left as written, so "30" for "trente" counts
as an error for every engine alike):

| Set | What | Size |
|---|---|---|
| `fleurs` | Real people reading French sentences (Google FLEURS `fr_fr` dev, first 100, CC-BY-4.0) | 16.8 min |
| `fleurs-webcam` | The same through a simulated distant webcam: room reflections, 150–5500 Hz band, pink noise ~19 dB below the speech | 16.8 min |
| `tech` | 16 synthetic dictations full of English tech words ("pull request sur GitHub", "Node.js", "Vercel", "la CI"), four macOS French voices, plus one 44 s dictation | 3.6 min |
| `tech-webcam` | The same through the webcam | 3.6 min |
| `franglais` | 40 synthetic dictations with English work words, many with French verb endings (« j'ai cleané la branche », « le cron »), each by the four voices: Thomas reads them as written, the others a French respelling of how a French speaker says them (FLU-122) | 160 clips |
| `franglais-webcam` | The same through the webcam | 160 clips |

No one's recordings are used. Synthetic voices are cleaner than people; they are there for the
vocabulary, the FLEURS sets for real voices.

```bash
cd bench/french
scripts/make-sets.sh        # downloads FLEURS (~140 MB), builds the four sets in /tmp/fluence-french-bench
scripts/run.sh              # every engine, one after the other, then the scores
```

## Results (MacBook Air M2, 16 GB, macOS 27, 2026-10-08)

Words wrong, lower is better. "× real time": seconds of audio per second of computing, higher
is faster. "44 s dictation": the wait after releasing the key on the long dictation.

| Engine | fleurs | fleurs-webcam | tech | tech-webcam | × real time | 44 s dictation |
|---|---:|---:|---:|---:|---:|---:|
| **Parakeet Ultra** | 6.7 % | **9.2 %** | 9.7 % | **11.5 %** | **100×** | **0.3 s** |
| Parakeet v3 (before) | **6.3 %** | 10.1 % | **9.4 %** | 14.7 % | 61× | 0.4 s |
| Apple SpeechTranscriber | 7.6 % | 12.1 % | 18.6 % | 24.1 % | 50×¹ | 0.7 s¹ |
| Whisper Small (Clement's setting) | 13.1 % | 24.2 % | 19.9 % | 45.5 % | 13× | 5.1 s |
| Whisper Large v3 Turbo² | 7.8 % | — | 9.2 % | 11.3 % | **0.6×** | **46 s** |

¹ On a file. In the app Apple streams while you talk, so the wait after release is shorter.
² Slower than real time on the M2, so only 35 of the FLEURS sentences and the tech sets were
run. On those same 35 sentences: Turbo 7.8 %, Parakeet v3 6.9 %, Ultra 9.1 %, Apple 9.3 %,
Whisper Small 13.4 %.

What goes wrong with Whisper Small, on the synthetic dictations: whole sentences invented
("Je vous remercie d'un autre compte…" for "Je veux une réunion de trente minutes…"), others
dropped entirely, tech words mangled ("le baccès dans les subscriptes" for "le back-end en
TypeScript").

## Decision

* **Parakeet uses Ultra** (`ParakeetModels.version`), for dictation and for meetings. Same
  architecture and decoding as v3, so nothing else changes; ~600 MB instead of ~470 MB, fetched
  once on first use. It is level with v3 on clean speech, better through the webcam, faster.
* **Parakeet is the engine to use in French.** Réglages › Transcription says so in one amber
  line when another engine is chosen with French or Auto; Whisper Small is no longer labelled
  "Recommandé".
* Whisper and Apple stay available: Apple for live text while talking, Whisper for its
  punctuation. Turbo matches Ultra's accuracy but is unusable for dictation on an M1/M2.
* The default engine for a new install stays Apple (nothing to download before the first
  dictation); changing that is a separate choice.
* **Parakeet vocabulary boosting is removed** (FLU-158): FluidAudio's CTC keyword spotting +
  rescoring made every set worse (meetings 22.9 → 27.9 % of words wrong, FLEURS dictation
  6.7 → 10.2 %) and ran 2.5× slower.
* **Whisper et Cohere retirés de l'app le 2026-12-10 (FLU-158), décision de Clément : Parakeet
  et Précis seulement.** Apple is no longer a choice either: it only stands in while Parakeet's
  model is not on disk, and takes the retry when Parakeet fails. Parakeet is the engine in every
  dictation language (they are its 25). The measurements on this page stay as the record;
  `bench/french` no longer runs Whisper (WhisperKit left the bench with the app). The bullets
  above that say Whisper and Apple « stay available » describe the decision of 2026-10-08.

## The models proposed (and why they are not in)

| Model | What it is | Verdict for French dictation |
|---|---|---|
| [FermionResearch/Phonon-2](https://huggingface.co/FermionResearch/Phonon-2) | Parakeet v3 retrained with ~2-bit weights, 164 MB | **English only.** FluidAudio supports it (`.phonon2`); worth it for an English-only mode, not for French. |
| [moondream/parakeet-redux](https://huggingface.co/moondream/parakeet-redux) | Parakeet v3 with ternary weights, 178 MB | Smaller but **worse in French** (FLEURS fr 7.71 vs 4.81 for v3, upstream card) and in noise. Its sibling **Parakeet Ultra**, same authors, is the one adopted. |
| [Cactus-Compute/whistle](https://huggingface.co/Cactus-Compute/whistle) | 17 MB model, 7 languages incl. French, its own engine (`.cact`) | No published French score in text, no Swift/Core ML runtime; a 17 MB model is not expected to beat a 600 M-parameter one. Not benched. |
| [nvidia/nemotron-3.5-asr-streaming-0.6b](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b) | Streaming model, 40 languages | Streams (text while talking) but **~9–11 % on FLEURS French** (upstream card; FluidAudio's Core ML build: 9.4–9.8 %), against ~5–6 % for the Parakeet family. A candidate to replace Apple's live text one day, not Parakeet. |
| Cohere Transcribe 03-2026 (in FluidAudio) | 2 B parameters, 14 languages | FluidAudio's Core ML port pads every call to a 35 s window: 1.8 s for 2 s of audio, 200 s for the first call. Its MLX 4-bit build was an option, removed in FLU-158: see below (FLU-149). |

## Beyond the model

A distant mic costs every engine (compare `fleurs` and `fleurs-webcam`): a third more
errors for Parakeet Ultra, half again for Apple and v3, nearly double for Whisper Small. A
closer mic (the MacBook's own, or a headset) is worth trying before blaming a model; the bench
cannot measure a real room, so this one is for Clement to try.

## Franglais: English work words in French dictations (FLU-122)

`scripts/franglais.py` scores **English-word recall** (the 75 English words of `franglais.ref`,
written exactly, « cleané » is not « cleaner ») and **false terms** (those words appearing in
FLEURS or tech outputs whose reference lacks them). Parakeet Ultra, then the app's chain with a
fresh install's dictionary (the tech lexicon); « + terms » adds 36 of these words to it as
terms. MacBook Air M2, 2026-10-29.

| Level | recall franglais | recall franglais-webcam | WER franglais / webcam | fleurs / fleurs-webcam | tech / tech-webcam | false terms |
|---|---:|---:|---:|---:|---:|---:|
| Parakeet raw | 50 % | 30 % | 20.7 / 33.9 % | 6.7 / 9.2 % | 9.7 / 11.5 % | 0 |
| Light, before | 50 % | 30 % | 20.7 / 33.8 % | 6.7 / 9.2 % | 9.2 / 11.3 % | 0 |
| **Light, after** | **57 %** | **35 %** | 19.2 / 33.0 % | 6.7 / 9.2 % | 8.9 / 11.0 % | 0 |
| Medium, before | 48 % | 30 % | 21.0 / 33.9 % | 6.7 / 9.2 % | 8.9–9.2 / 11.3 % | 0 |
| **Medium, after** | **57 %** | **35 %** | 19.3 / 32.8 % | 6.7 / 9.2 % | 9.2 / 11.0 % | 0 |
| Medium + terms, before | 52 % | 31 % | 20.3 / 33.7 % | 6.7 / 9.2 % | 8.9 / 11.0 % | 0 |
| **Medium + terms, after** | **59 %** | **35 %** | 18.8 / 32.9 % | 6.7 / 9.2 % | 8.6 / 11.0 % | 0 |

The fix: 17 lexicon corrections for spellings Parakeet writes that are no French word (« crône »,
« cline », « liné », « cléané », « backlow »…), « seit » → « soit » at Light, and the name fixer
no longer swapping a French verb form for the bare word (it turned « merger » into « merge »,
« updater » into « updaté », which is why Medium was below Light before). The rules were chosen
on the odd sentences only; on the even ones Light recall goes 50 → 54 % (webcam 32 → 34 %). No
FLEURS output changed, and none of the 4158 FLEURS French sentences (dev, test, train) holds a
trigger. Tech Medium moves between 8.9 and 9.2 % from one run of Apple's model to the next.

What stays wrong is out of reach of rules: look-alikes that are French words (« fixe »,
« remise » for release, « col » for call, « croc » / « crawl » for cron, « réunion » for review,
« chipé » for shippé), and through the webcam whole phrases the synthetic voices garble. Telling
« le fixe » from « le fix » takes context, i.e. another engine (Qwen3-ASR with hotwords had
+14–21 points of tech-term recall in the FLU-86 audit) or a cloud one. Synthetic voices are not
Clement's: a few of his real recordings would tell how much of this carries over.

## In the cloud: ElevenLabs Scribe v3 (FLU-113)

The opt-in « Précis » mode (Réglages › Transcription) sends each dictation to ElevenLabs Scribe
v3 with the user's own key; the local engine transcribes the same audio and its text is typed
when the cloud is late or fails. Same bench, run through the API by `cloud.py`, MacBook Air M2,
2026-11-12, 554 recordings, 52 min:

| Engine | fleurs | fleurs-webcam | tech | tech-webcam | franglais | franglais-webcam |
|---|---:|---:|---:|---:|---:|---:|
| Apple | 7.6 % | 12.1 % | 18.6 % | 24.1 % | 33.9 % | 38.9 % |
| Parakeet Ultra | 6.7 % | 9.2 % | 9.7 % | 11.5 % | 20.7 % | 33.9 % |
| Scribe v3 | 2.1 % | 3.4 % | 3.9 % | 5.2 % | 10.8 % | 20.0 % |
| **Scribe v3 + vocabulary** | **2.2 %** | **3.9 %** | **2.9 %** | **4.2 %** | **4.6 %** | **12.3 %** |

* English work words written right (`franglais.py`): Parakeet 149/300 (50 %), Scribe 186/300
  (62 %), Scribe + vocabulary 262/300 (87 %). No vocabulary word was wrongly inserted, by any engine.
* The vocabulary was the tech lexicon plus the franglais terms, 100 `keyterms`. The app sends the
  dictionary's spellings, the user's own first, then the lexicon's names, then its corrections, at
  most 100 (it sent 40 until FLU-142). Past 100, ElevenLabs bills at least 20 s per request.
* Latency from France, upload plus answer: p50 0.68 s, p90 1.18 s, 1.9 s for the 44 s
  dictation. It includes the network, so it does not compare with the compute-only times above.
  The app waits 2.5 s plus 0.1 s per second of audio, at most 8 s, and does not send a
  dictation over 2 minutes.

**Verdict:** the most accurate engine measured, 2.4 to 4.5 times fewer words wrong than
Parakeet Ultra on every set, and the only one that gets most English work words right. It
stays opt-in because the voice leaves the Mac. Synthetic and read speech only, not Clement's voice.

## Meetings: invented words on short utterances (FLU-147)

A 27-minute French Meet on 0.2.6, cloud refused, both channels on Parakeet: over 60 « Yeah »,
« Okay », « Mm-hmm », « No » on the mic while the user was silent, a dozen short call fragments
in other languages, `<unk>` left in the text. Measured with a harness that runs the meeting's
own call (`ChannelPipeline.transcribe`: Ultra, 0.5 s padding, fresh decoder state) and, for
streams, the real Silero hops and `UtteranceSegmenter`. Public audio only: synthetic noise,
ESC-50 sounds (CC BY-NC, 10 per class), FLEURS `fr_fr` dev, macOS French voices. Same arms
with `language: nil` and with `.french`.

| Input | `nil` | `.french` |
|---|---:|---:|
| Synthetic noise clips 0.3–3 s (silence, white/pink −60/−50/−40 dBFS, breath, clicks, hum, Bluetooth room tone; 288) — any text | 1.4 % (« Mm-hmm », « Yeah ») | 1.4 % |
| … of which Silero would pass (a hop ≥ 0.5) | 0 | 0 |
| ESC-50 sounds through VAD + segmenter (280 streams → 130 utterances) — any text | 42 % | 42 % |
| Short FLEURS fragments 0.3–2 s, 1–4 words (535) — an English word or other language | 4.1 % | 3.6 % |
| The same through a Bluetooth-like channel (535) | 4.9 % | 4.1 % |
| Short answers, 10 voices × 14 (« Oui. », « D'accord. »…) — an English word | 26 % | 24 % |
| Full FLEURS utterances (289, 7 021 words) — WER as `score.py` | **4.71 %** | 4.99 % |

* **The French hint does not help.** In FluidAudio it is a script filter (Latin vs Cyrillic):
  it cannot stop English, Dutch or Swedish, and on full French utterances it was worse on 18
  and better on 1. Meetings keep `language: nil`.
* **Synthetic noise is not the cause.** Silero rejects it all. What it lets through are real
  sounds (a sip, snoring, a cough, a sneeze, a clock tick, a laugh), and on those Parakeet
  writes the meeting's words: « Yeah. », « Okay. », « Mm-hmm. », « No », « Hmm ».
* **What separates them is the VAD, not the model's confidence.** Over the utterance's hops,
  real speech (135 short answers, 945 FLEURS fragments, in 2.5 s of room tone) has a peak
  ≥ 0.9 in 98 % of cases and a mean ≥ 0.5 in 95 %; the sounds a median peak of 0.91 and mean of
  0.45. Mean token confidence overlaps (correct short answers: 2nd percentile 0.62; sounds:
  median 0.62); RMS does not separate at all (a quiet FLEURS speaker is at −47 dBFS).

**The guard** (`HallucinationGuard`, both channels): a segment of one or two words is dropped
unless its VAD mean is ≥ 0.45 and its peak ≥ 0.9; longer segments are kept. Through the shipped
code: 32 of 55 sounds with text dropped (58 %; 23 of the 30 « Yeah / Okay / Mm-hmm / No »), all
4 noise-clip outputs, **0 of 55 correctly transcribed short answers** (none of « Oui », « D'accord »,
« Ouais ouais », « OK »), 14 of 1 080 real segments (1.3 %, mostly already wrong: « Sheep money. »,
« Ирун. », « Uh on. »). Adding token confidence < 0.45 dropped 3 more sounds for 33 more real
segments; it is not used. Without VAD evidence (energy fallback, a retry at a later launch)
nothing is dropped. `<unk>` is removed from meeting and dictation text.

**Wrong-language fragments** (`HallucinationGuard.isForeign`, both channels, with or without VAD
evidence): a segment of up to three words is dropped when Apple's on-device `NLLanguageRecognizer`,
constrained to French, English and the other Parakeet v3 languages it knows, puts another language
at ≥ 0.95 and French + English below 0.01. English stays (franglais), so do numbers and symbols.
Through the shipped code:

| Set | Dropped |
|---|---:|
| Hand list: short answers, jargon, names, numbers, English (« Oui », « Non », « Bah ouais », « 547 », « GitHub », « cash flow », « same problem ») | 0 / 228 |
| Harness Parakeet outputs equal to the French reference | 0 / 114 |
| Partly right French outputs | 0 / 144 |
| FLEURS fragment references (1–3 words) | 0 / 347 |
| Stress: every word of FLEURS dev + franglais + tech alone | 3 / 2 019 (« zones », « écozones ») |
| Stress: 2–3-word windows of the same | 10 / 6 605 (Spanish/Polish names, « de camping », « CI. Il ») |
| Wrong-language outputs, real words (harness + meeting: « Här. », « Waar het moet? », « Jetzt hören. ») | **24 / 46** |
| Pseudo-words (« Ooei », « Uace ») | 2 / 45 |

Single French words are the risk: « Non. » scores Italian 0.94 (French + English 0.05), hence
both thresholds. Still kept: « Sta », « Hola. », « Bueno. », « Bom », « Nie! », and English
hallucinations by design (« Love you is G. », « Well it's neuf »).

Not solved: laughs and coughs that Silero is sure of (« Ha ha ha », « Yeah. » at peak 1), and
about half of the wrong-language fragments.

## Cohere Transcribe 03-2026, MLX 4-bit (FLU-149)

Cohere's 2 B-parameter model (Apache-2.0), as superwhisper ships it: MLX on the GPU, 4-bit,
checkpoint `lyzgeorge/cohere-transcribe-03-2026-mlx-4bit` at revision
`f2f6d89b1a300c51f48ae1ecb8523dbb58636cb0` (1,5 Go; `beshkenadze/…-mlx-4bit` produced garbage).
Same bench and scoring as above, French told to the model (it does not detect the language),
MacBook Air M2, 2026-11-16. First with Python `mlx-audio`, raw; then through the app's own code
(`Sources/CohereMLX`, mlx-swift 0.33.0, the `mlx.metallib` built by the Makefile), with the
guards below:

| Engine | fleurs | fleurs-webcam | tech | tech-webcam | franglais | franglais-webcam |
|---|---:|---:|---:|---:|---:|---:|
| Parakeet Ultra | 6.7 % | 9.2 % | 9.7 % | 11.5 % | 20.7 % | 33.9 % |
| Cohere, raw (Python) | 5.6 % | 7.7 % | 7.3 % | 40.3 % | 16.0 % | 83.3 % |
| **Cohere in Fluence, with the guards** | **5.7 %** | **7.6 %** | **6.8 %** | 17.3 % | **16.2 %** | 49.3 % |

* Through the webcam it loops: a 2.8 s clip came back as the same phrase ten times. The guards
  halve the damage, and it stays far behind Parakeet there.
* On noise it writes text where Parakeet writes nothing: raw, on all 568 noise clips (288
  synthetic, 280 ESC-50 sounds: coughs, laughs, keyboards…), « Sous-titrage Société
  Radio-Canada » on 321 of them; Parakeet on 17. With the guards, 198 of 568 still give text,
  mostly « Merci. » (75), « Monsieur le Président, … chers collègues, », « Voilà. ». Silence never
  reaches it: the app's silence gate (`SpeechGate`) runs first, as for every engine.
* Latency through the app's code, warm (M2): 0.46 s for 5 s of audio, 0.59–0.72 s for 10 s,
  0.86 s for 15 s. Load 1–2 s and about 1.9 GB of memory; then one short warm-up pass (1 s),
  because MLX compiles its GPU kernels on first use (the very first call of a fresh process
took 7 s for 11 s of audio without it).
  Python's figures: 0.21 s for 2 s, 0.30 s for 5 s, 0.63 s for 10 s, 1.10 s for 20 s. About ten
  times slower than Parakeet, still well under a second for a dictation.

The guards (`CohereGuard`, FluenceCore, tested):

1. the decoder stops after 8 tokens per second of audio plus 16 (real speech peaked at 8.2 on
   the bench, a loop at 105);
2. a phrase repeated back to back (one word 5 times, 2–3 words 4 times, longer 3 times) is kept
   once;
3. near-silence is never sent, by the same `SpeechGate` as every dictation, applied again by the
   engine for compare mode and retries;
4. subtitle credits (« Sous-titrage Société Radio-Canada », « Sous-titres réalisés par… »,
   « Merci d'avoir regardé ») are dropped when they are the whole output.

**Verdict:** an option for dictation on a good microphone, where it makes 15–30 % fewer errors
than Parakeet Ultra (FLEURS, tech, franglais; FLEURS through the webcam too). Not the default:
on the synthetic dictations through a webcam mic it is much worse, and Clement often dictates
through one. Never for meetings: it writes text over
noise, which a meeting is full of. Réglages › Transcription offered it (« Cohere Transcribe »), and
its model was downloaded only on a click there. Retiré de l'app le 2026-12-10 (FLU-158), décision
de Clément : Parakeet et Précis seulement.


## Meetings: echo canceller only around far-end speech, longer utterances (FLU-151)

FLU-150 replayed the meeting pipeline on 20 of the user's own meetings (local only; Wispr Flow's
refined transcript as reference, raw WER). LocalVQE, run on the mic whenever the output was not
headphones, removed real speech: 28.3 % without it, 43.6 % with it. Two changes ship:

* **`EchoGate`**: LocalVQE keeps running on the mic, but its output is used only for the hops
  where the system channel's Silero probability reaches 0.5 between 4 hops (1 s) before and 1
  hop (256 ms) after; the raw mic is used everywhere else.
* **Segmenter defaults** (`UtteranceSegmenter.Config`, meetings and the cloud's segment cuts;
  dictation does not use it): cap 30 s (was 14.5), merge gap 2 s (0.5), VAD gate 0.25 / 0.15
  (0.5 / 0.35), padding 0.1 s unchanged. The channel's audio history now holds a whole utterance
  plus padding (30.4 s, 1.9 MB per channel).

**Replay, final code** (gated LocalVQE on the 12 meetings whose output was the speakers, new
segmenter everywhere, FLU-147 guards and echo backstop on), raw / fair WER %:

| | Vous (mic, 6 calls) | Others (system, 7 calls) | Room (mic, 13 in-person + 1 hybrid) | All |
|---|---|---|---|---|
| Before (0.2.6) | 54.2 / 51.7 | 20.2 / 18.6 | 57.8 / 57.0 | 43.6 / 42.5 |
| No LocalVQE, old segmenter | 42.9 / 40.2 | 20.2 / 18.6 | 32.8 / 31.5 | 28.3 / 26.9 |
| **FLU-151** | **39.4 / 37.5** | **18.5 / 16.8** | **30.5 / 29.2** | **26.2 / 24.8** |
| Wispr Flow live, for scale | 35.7 / 32.7 | 15.4 / 12.7 | 22.9 / 21.4 | 20.3 / 18.3 |

Every meeting improved (all channels: −1.1 to −63 pt).

**Real echo, synthetic.** Wispr's mic channel is already echo-cleaned, so the replay could not show
speaker leakage. A 10.6-minute session built from public FLEURS `fr_fr` dev clips: near end = male
voices (869 words), far end = female voices (518 words in far-only stretches), 20 near-only, 20
far-only and 16 double-talk stretches, gaps 0.2–2.5 s. Mic = near + far convolved with a delay
(20/40/60 ms) and a decaying 50 ms tail at −10/−18/−25 dB, plus a −65 dBFS floor; one
reverberant variant (300 ms tail). Each arm through the real stages (h151: Silero hops, new
segmenter, Parakeet, guards, `TranscriptMerger` against the far end's own transcript). Ranges over
the 6 conditions:

| Mic arm | Near WER | Near-only | Double talk | Near right after far | Far words in « Vous » | … after the echo backstop |
|---|---|---|---|---|---|---|
| Raw mic, new segmenter | 67–71 % | 5.3–5.9 % | 8.9–17.8 % | 3.8–4.9 % | 532–561 | 218–296 |
| Raw mic, old segmenter | 64–71 % | 5.3–5.5 % | 5.3–15.5 % | 3.3–3.8 % | 513–548 | 46–69 |
| LocalVQE always (before) | 4.0–4.5 % | 5.1–5.3 % | 2.8–3.6 % | 3.8–4.4 % | 0 | 0 |
| **LocalVQE gated (shipped, 4 / 1 hops)** | 4.4–4.6 % | 5.5 % | 3.1–3.6 % | 4.4 % | **0** | 0 |
| Gated, ±4 hops (FLU-150's estimate) | 4.4–5.0 % | 5.5 % | 3.1–4.3 % | 4.4 % | 0 | 0 |
| Gated, 1 / 1 hops | 3.9–4.3 % | 4.8 % | 2.8–3.6 % | 3.3 % | 0 | 0 |

* The gate removes the echo as well as LocalVQE always on (no far-end word in any window tried,
  down to 0 hops ahead), and double talk is unchanged (the canceller is on there in both arms).
  On this clean read speech LocalVQE barely hurts the near end; the harm it does is on real
  rooms (the replay), which the gate avoids.
* The 1 s look-back is kept although 1 hop did as well here: real rooms reverberate longer than
  the synthetic tails, and 1 s is what the replay measured.
* **The text backstop is weaker with long utterances.** On a raw mic it removed 87–91 % of the echoed
  words with the old 14.5 s / 0.5 s cuts but 45–61 % with 30 s / 2 s: a long mic segment mixes the
  user's words with the echo, and `TranscriptMerger.isEcho` judges whole segments. It only matters
  when LocalVQE cannot run on speakers (model unavailable) or the output is wrongly taken for
  headphones.

Not measured: a real Mac speaker-to-mic path, music or system sounds as far end, Bluetooth mics.

## Meetings: numbers as digits (FLU-159)

Clément hands meeting transcripts to Claude, so amounts, percentages and dates must be readable.
On the far end of the 2026-12-01 call, 0.2.7 matched 62 % of the reference's numbers against
Wispr Flow's 97 %, yet deleted only 2. Counted on 4 of his meetings (3 calls, 1 in person; 0.2.7
replay vs Wispr Flow's refined transcript, local only): of 191 numbers the reference writes in
digits, 0.2.7 missed 71. 25 of those it wrote as a single number word at the same place (« deux »
9, « zéro » 6, « trois » 5, « quatre » 2, « six » 2, « cinq » 1). The others were other digits
(10), other words (21) or deleted (15). Parakeet already writes most compound numbers, years and
percentages as digits.

`MeetingNumbers` (FluenceMeetingCore, contract `meeting-number-vectors.json`) rewrites meeting
segments' text, after the dictionary, and their words: the words of one number become one word
spanning their times. It runs on the local pass, its retries and the cloud pass. Dictation at
« Léger » uses it with a stricter small-number rule (`dictation: true`, FLU-158: 2–9 only before
a unit or a tech noun, after « version »…, never « les deux »). The rules follow the reference's own style:

* compounds (« vingt-trois », « deux mille vingt-six », 1990-reform hyphens), decimals
  (« virgule ») and percentages (« pour cent » → %; the reference wrote % 8 times, « pour cent »
  never) always convert. Numbers from 10 000 up are grouped by three, and « 2 millions » keeps its
  word;
* a lone number word converts, except « un » / « une » (an article) and « deux », « trois »,
  « neuf », « cent », « mille », which convert only before a unit (%, heure(s), h, euro(s), €). The
  reference wrote « deux » 32 times against « 2 » 9 times, and « trois » 13 against 9;
  « zéro » → 0 won 6 and lost 1;
* not converted: ordinals (17 in words, 9 in digits in the reference), « euros » → €
  (2 against 1: too few to decide), and the « heures » of a time (« 15 heures 30 »: « N heures » 9
  against « N h » 3).

Replay, B = 0.2.7, N = B + `MeetingNumbers`, raw / fair WER % and number recall
(digits and number words in the reference) / digit recall:

| | Vous (mic, 3 calls) | Others (system, 3 calls) | Room (mic, 1 in person) | All |
|---|---|---|---|---|
| B, WER | 43.54 / 42.57 | 15.63 / 13.61 | 20.59 / 19.39 | 22.90 / 21.36 |
| **N, WER** | **43.54 / 42.57** | **15.56 / 13.54** | **20.56 / 19.36** | **22.86 / 21.32** |
| B, numbers / digits | 58.2 / 54.5 % | 71.4 / 68.0 % | 67.4 / 52.0 % | 67.3 / 62.8 % |
| **N, numbers / digits** | **58.2 / 54.5 %** | **77.6 / 76.2 %** | **72.1 / 60.0 %** | **71.6 / 69.1 %** |

On the far end of the 2026-12-01 call, number recall goes from 62.1 to 86.2 % (digits 47.4 →
84.2 %). It gains 12 reference words and loses 1 (a « zéro » the reference kept as a word: +0.04
pt on that one channel, whose group still goes down). No compound number occurred in these
meetings, so the compound, decimal and percentage rules are pinned by the vectors only.

## Cohere Transcribe 2 Nano as « Précis » (FLU-150)

Clément's decision of 2026-12-15: three modes, **Rapide** (Parakeet Ultra, the default),
**Précis** (Cohere Transcribe 2 Nano, 450 M parameters, Apache-2.0, on this Mac, dictation and
meetings) and **Cloud** (ElevenLabs, the former « Précis »). Cohere 2 Nano is a different model
from the 03-2026 one above: it runs through FluidAudio's `CoherePipeline` (0.18.7, Core ML q8
build `FluidInference/cohere-transcribe-2.0-nano-coreml`, Neural Engine, 569 MB), language
detected (`language: nil`; forcing French looped once on a webcam clip). Bench of 2026-12-15
(`models-1215`, MacBook Air M2), re-run at FLU-150 through the same runtime:

| Engine | fleurs | fleurs-webcam | tech | tech-webcam | franglais | franglais-webcam |
|---|---:|---:|---:|---:|---:|---:|
| Parakeet Ultra | 6.7 % | 9.2 % | 9.7 % | 11.5 % | 20.7 % | 33.9 % |
| Cohere 2 Nano, verbatim | **5.0 %** | **7.2 %** | **7.1 %** | **9.7 %** | **17.6 %** | 29.4 % |
| Cohere 2 Nano, clean | 5.0 % | 7.2 % | 7.1 % | 9.7 % | 17.6 % | **29.2 %** |

English work words (franglais recall): 57 % / 42 % through the webcam, Parakeet 50 % / 30 %.
Non-speech: text on 3 of 42 noise clips (Parakeet 2). No repetition loop. ~0.3 s for a 5–15 s
dictation (Parakeet ~0.1 s), 1.4 s for 44 s; the first load compiles for ~25 s, once per install,
done in the background when Précis is chosen.

**Fillers: verbatim for dictation, clean for meetings.** Verbatim writes the « euh » people say.
On a meeting it is the main reason Cohere's raw WER looked worse than Parakeet's; Cohere's
`clean` mode removes them without losing content (same three meetings as `models-1215`;
reference = Wispr's refined transcript; fair = fillers removed on both sides):

| Meeting group | Parakeet raw / fair | Cohere verbatim raw / fair | **Cohere clean** raw / fair | content words lost P / Cv / Cc |
|---|---:|---:|---:|---:|
| Room (2 meetings, 13 126 words) | 22.24 / 21.11 | 23.08 / 19.48 | **20.55 / 19.47** | 23.2 / 19.7 / 19.8 % |
| Call, your mic (863 words) | 16.45 / 14.02 | 19.24 / 12.84 | **14.48 / 12.49** | 7.6 / 5.6 / 5.3 % |
| Call, the others (4 307 words) | 11.75 / 10.24 | 14.51 / 10.14 | **11.59** / 10.43 | 9.3 / 8.9 / 9.4 % |

« euh » written on the call's far end: reference 29, Parakeet 0, Cohere verbatim 128, clean 0
(in the 12-15 room: 65 / 13 / 115 / 0). On dictation the modes are equal on read speech (table above)
and on FLU-124's spontaneous set (WER against the intended text 30.4 % verbatim, 29.5 % clean,
Parakeet 32.0 %; fillers written 29 / 22 / 28; the 4 intended repetitions kept by both), and
Léger already removes « euh »: dictation stays verbatim, like Parakeet's output at « Aucun ».

**Uncertain words (FLU-151).** FluidAudio 0.18.7 reports a confidence of 0 for every Cohere word
(8 171 dictation words, 6 272 meeting words measured), so Parakeet's « < 0.40 » rule would grey
every word and no Cohere threshold can be calibrated: Cohere's words are never flagged.

A meeting recorded in Précis transcribes each cut with Cohere; Parakeet takes over the rest of
the channel when Cohere is not on disk or fails (said in the log), and retries of failed cuts
run on Parakeet. No field records which engine wrote a meeting.
