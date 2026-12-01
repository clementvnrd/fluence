import CryptoKit
import FluidAudio
import Foundation
import FluenceCore
import FluenceDictionary

extension MeetingAudioSpoolReader: AudioSampleSource {}

/// The pass after a meeting ends: who said what.
///
/// 1. Diarize the **system channel only** with FluidAudio's `OfflineDiarizerManager`
///    (pyannote segmentation + WeSpeaker + VBx), reading the encrypted spool directly. The
///    mic is the user by construction, so their voice can never be split into clusters.
///    Calendar attendees give a speaker-count ceiling.
/// 1b. Consolidate the voices (`SpeakerConsolidation`, FLU-22): merge near-duplicates,
///    absorb voices heard for a few seconds, cap the count with the call's participants
///    when the window's list looks complete (FLU-33) or the calendar's.
/// 2. Attribute each system word to the voice most active over it, split segments where
///    the voice changes, relabel `S1…Sn` by first appearance (`SpeakerAssignment`).
/// 3. Merge with the mic transcript, dropping mic echoes (`TranscriptMerger`).
/// 4. Name the voices: meeting window, then voice prints (opt-in), then the calendar by
///    elimination (`SpeakerNaming`).
///
/// Without system audio (tap denied, or a mic-only call) step 1 is skipped and remote
/// speech stays "Others".
///
/// With the hidden `diarizeMicrophone` setting (FLU-33, off by default), the mic channel
/// goes through the same diarizer and consolidation: the voice that said most of the mic's
/// words (echoes of the call dropped) stays the user and the others become the people in
/// the room, `R1…Rn` (`InRoomSpeakers`). Off, or on any failure, the mic stays the user's
/// alone, as before.
///
/// For a meeting recorded in Précis (FLU-132), ElevenLabs transcribes the call's spool first
/// (`MeetingCloud`): its words replace the live system segments and its voices replace step
/// 1's diarizer; the mic keeps its live, echo-cancelled segments (the raw mic spool still
/// holds the call's echo). Steps 1b to 4 run unchanged. On any cloud failure the pass runs on
/// the Mac, as above.
enum MeetingFinalizer {
    struct Input: Sendable {
        var meeting: Meeting
        var systemSpool: URL?
        var key: SymmetricKey?
        var corrector: DictionaryCorrector
        /// What the call window showed during the meeting: a cap only when its list looks
        /// complete (FLU-22, FLU-33).
        var windowRoster = ParticipantRoster()
        /// FLU-33, hidden setting: the mic spool to diarize for the people in the room; nil
        /// keeps the mic the user's alone.
        var roomSpool: URL?
        /// FLU-132: recorded in Précis, and its key still there; nil otherwise.
        var cloud: MeetingCloud.Request?
    }

    struct Output: Sendable {
        var meeting: Meeting
        /// `S1…Sn` → voice embedding, for voice-print matching and enrolment.
        var voices: [String: [Float]]
        /// FLU-147: why a meeting recorded in Précis was transcribed on the Mac after all.
        var cloudFallback: CloudError?
    }

    /// Steps 1–3. Naming needs the voice-print store (main actor), so it is separate.
    static func attribute(_ input: Input) async -> Output {
        var meeting = input.meeting
        var mic = meeting.segments.filter { $0.source == .microphone }
        var system = meeting.segments.filter { $0.source == .system }
        var cloud: MeetingCloud.Transcript?
        var cloudFallback: CloudError?
        if let request = input.cloud, let url = input.systemSpool, let key = input.key {
            switch await MeetingCloud.transcribe(request, system: url, key: key, live: system, corrector: input.corrector) {
            case .success(let transcript): cloud = transcript
            case .failure(let error): cloudFallback = error
            }
        }
        if let cloud {
            system = cloud.system
            // The spool was transcribed whole, the spans the live pass missed included (FLU-54).
            meeting.untranscribed = meeting.untranscribed?.filter { $0.source != .system }
        }

        var roomLabels: [String] = []
        if !mic.isEmpty, let url = input.roomSpool, let key = input.key {
            // Echoes of the call first: they must not decide which voice is the user.
            let kept = TranscriptMerger.merge(microphone: mic, system: system).filter { $0.source == .microphone }
            (mic, roomLabels) = await attributeRoom(kept, spool: url, key: key, corrector: input.corrector)
        }

        var turns: [SpeakerTurn] = []
        var rawEmbeddings: [String: [Float]] = [:]
        let cap = SpeakerConsolidation.speakerCap(roster: input.windowRoster, attendees: meeting.attendees.count)
        if let cloud {
            // No embeddings from the cloud: minor voices and the cap fold by time alone.
            turns = SpeakerConsolidation.consolidate(turns: cloud.turns, embeddings: [:], cap: cap).turns
            Log.speech.info("""
                voices: \(Set(cloud.turns.map(\.speaker)).count, privacy: .public) from the cloud, \
                \(Set(turns.map(\.speaker)).count, privacy: .public) after consolidation \
                (cap \(cap.map(String.init) ?? "none", privacy: .public))
                """)
        } else if !system.isEmpty, let url = input.systemSpool, let key = input.key {
            do {
                let reader = try MeetingAudioSpoolReader(url: url, key: key)
                if reader.sampleCount >= 2 * MeetingAudioFormat.sampleRate {
                    (turns, rawEmbeddings) = try await diarize(reader, ceiling: SpeakerConsolidation.diarizerCeiling(cap: cap))
                    let consolidated = SpeakerConsolidation.consolidate(turns: turns, embeddings: rawEmbeddings, cap: cap)
                    Log.speech.info("""
                        voices: \(Set(turns.map(\.speaker)).count, privacy: .public) from the diarizer, \
                        \(Set(consolidated.turns.map(\.speaker)).count, privacy: .public) after consolidation \
                        (cap \(cap.map(String.init) ?? "none", privacy: .public), \
                        window list \(input.windowRoster.isComplete ? "complete" : "not trusted", privacy: .public))
                        """)
                    turns = consolidated.turns
                    rawEmbeddings = consolidated.embeddings
                }
            } catch {
                Log.speech.error("diarization failed, remote speech stays unattributed: \(error.localizedDescription, privacy: .public)")
                Diagnostics.error("meeting.diarization", error)
            }
        }

        let attribution = SpeakerAssignment.attribute(
            system,
            turns: turns,
            fallbackID: Speaker.othersID,
            transform: { MeetingNumbers.text(input.corrector.apply(to: $0).text) }
        )
        var segments = TranscriptMerger.merge(microphone: mic, system: attribution.segments)
        for index in segments.indices { segments[index].isFinal = true }
        meeting.segments = segments

        // Speakers: me (as it was), the room's R1…Rn, then S1…Sn, then "Others" if anything
        // stayed unattributed.
        let me = meeting.speakers.first(where: \.isMe) ?? .me()
        let labels = numbered(Array(attribution.labels.values))
        var speakers = [me] + (roomLabels + labels).map { meeting.speaker($0) ?? Speaker(id: $0) }
        if segments.contains(where: { $0.speakerID == Speaker.othersID }) {
            speakers.append(.others)
        }
        meeting.speakers = speakers

        var voices: [String: [Float]] = [:]
        for (raw, label) in attribution.labels {
            if let embedding = rawEmbeddings[raw] { voices[label] = embedding }
        }
        return Output(meeting: meeting, voices: voices, cloudFallback: cloudFallback)
    }

    /// `S2` before `S10`.
    private static func numbered(_ labels: [String]) -> [String] {
        labels.sorted { Int($0.dropFirst()) ?? 0 < Int($1.dropFirst()) ?? 0 }
    }

    /// FLU-33, hidden setting: who in the room said what on the mic. The mic's segments
    /// with the user's voice kept as `me` and the others labelled `R1…Rn`, and those labels;
    /// the segments unchanged when the mic is too short or the diarizer fails.
    private static func attributeRoom(
        _ mic: [TranscriptSegment],
        spool url: URL,
        key: SymmetricKey,
        corrector: DictionaryCorrector
    ) async -> ([TranscriptSegment], [String]) {
        do {
            let reader = try MeetingAudioSpoolReader(url: url, key: key)
            guard reader.sampleCount >= 2 * MeetingAudioFormat.sampleRate else { return (mic, []) }
            let (turns, embeddings) = try await diarize(reader, ceiling: nil)
            let consolidated = SpeakerConsolidation.consolidate(turns: turns, embeddings: embeddings, cap: nil)
            let attribution = SpeakerAssignment.attribute(
                mic,
                turns: InRoomSpeakers.relabel(consolidated.turns, words: mic.flatMap(\.words)),
                fallbackID: Speaker.meID,
                labelPrefix: InRoomSpeakers.labelPrefix,
                transform: { MeetingNumbers.text(corrector.apply(to: $0).text) }
            )
            Log.speech.info("""
                mic voices: \(Set(turns.map(\.speaker)).count, privacy: .public) from the diarizer, \
                \(Set(consolidated.turns.map(\.speaker)).count, privacy: .public) after consolidation, \
                \(attribution.labels.count, privacy: .public) in the room beside the user
                """)
            return (attribution.segments, numbered(Array(attribution.labels.values)))
        } catch {
            Log.speech.error("mic diarization failed, the mic stays the user's: \(error.localizedDescription, privacy: .public)")
            Diagnostics.error("meeting.micDiarization", error)
            return (mic, [])
        }
    }

    /// Step 4. `window`: remote display names read from the meeting window, already cleaned
    /// (`ParticipantNames.clean`), and whether its list looked complete (FLU-33).
    @MainActor
    static func name(_ output: Output, window: ParticipantRoster) -> Meeting {
        var meeting = output.meeting
        var similarity: [String: [String: Double]] = [:]
        if NotetakerSettings.shared.voicePrintsEnabled, !meeting.attendees.isEmpty {
            similarity = VoicePrintStore.shared.similarities(for: output.voices, allowedNames: meeting.attendees)
        }
        let candidates = SpeakerNaming.Candidates(
            windowParticipants: window.names,
            windowListComplete: window.isComplete,
            attendees: meeting.attendees,
            voicePrintSimilarity: similarity
        )
        meeting.speakers = SpeakerNaming.name(meeting.speakers, candidates: candidates)
        return meeting
    }

    private static func diarize(
        _ reader: MeetingAudioSpoolReader,
        ceiling: Int?
    ) async throws -> ([SpeakerTurn], [String: [Float]]) {
        var config = OfflineDiarizerConfig.default
        if let ceiling {
            // A ceiling, not an exact count: not everyone in the call speaks.
            config.clustering.maxSpeakers = ceiling
        }
        let manager = OfflineDiarizerManager(config: config)
        try await manager.prepareModels()
        let started = Date()
        let result = try await manager.process(audioSource: reader, audioLoadingSeconds: 0)
        Log.speech.info("""
            diarized \(Double(reader.sampleCount) / Double(MeetingAudioFormat.sampleRate), format: .fixed(precision: 0))s \
            in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s
            """)
        let turns = result.segments.map {
            SpeakerTurn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
        }
        return (turns, result.speakerDatabase ?? [:])
    }
}
