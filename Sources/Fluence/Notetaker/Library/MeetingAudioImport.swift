import AVFoundation
import FluidAudio
import FluenceCore
import FluenceDictionary
import Foundation

/// FLU-158: an audio or video file transcribed on this Mac the way a meeting's call channel is:
/// Silero VAD and `UtteranceSegmenter` cuts, the meeting engine per cut (`ChannelPipeline.transcribe`:
/// hallucination guard, dictionary, numbers), then the finalizer's voices (diarizer and
/// consolidation) and `SpeakerAssignment`. The file is read in place and never copied; only the
/// transcript comes out, and the log gets durations and counts, never words.
enum MeetingAudioImport {
    /// A short French line for the import sheet.
    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// 16 kHz mono kept as 16-bit samples, as a meeting's spool keeps them: half the memory of
    /// Float, ~115 MB an hour.
    struct Samples: AudioSampleSource {
        var values: [Int16] = []
        var sampleCount: Int { values.count }

        func copySamples(into destination: UnsafeMutablePointer<Float>, offset: Int, count: Int) {
            for i in 0..<count {
                let position = offset + i
                destination[i] = values.indices.contains(position) ? Float(values[position]) / Float(Int16.max) : 0
            }
        }

        /// `[start, end)` as Float, zeros past the end.
        func floats(_ start: Int, _ end: Int) -> [Float] {
            var result = [Float](repeating: 0, count: max(0, end - start))
            result.withUnsafeMutableBufferPointer { copySamples(into: $0.baseAddress!, offset: start, count: $0.count) }
            return result
        }
    }

    /// Where the bar stands once the file is read. Reading 10 min of m4a took 0.1 s, the cuts
    /// 5 s with Parakeet or 15 s with Cohere, the voices 3 s (FLU-158, docs/NOTETAKER.md).
    private static let decoded = 0.02

    static func transcribe(
        _ url: URL,
        precise: Bool,
        corrector: DictionaryCorrector,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> ImportedTranscript {
        let name = FrenchFormat.quoted(url.lastPathComponent)
        // shortcut: an imported file never goes to the cloud, Cloud mode included; ask before sending a whole recording.
        var cohere = precise && CohereModels.isDownloaded
        guard cohere || ParakeetModels.isDownloaded else {
            throw Failure("Parakeet n'est pas encore téléchargé : réessayez une fois son téléchargement terminé.")
        }
        let transcribed = cohere ? 0.8 : 0.6
        let clock = Date()
        let audio = try decode(url, name: name) { progress($0 * decoded) }
        let decodeTime = Date().timeIntervalSince(clock)

        await ParakeetModels.shared.beginUse()
        let segments: [TranscriptSegment]
        do {
            segments = try await cuts(audio, cohere: &cohere, corrector: corrector) {
                progress(decoded + $0 * (transcribed - decoded))
            }
        } catch {
            await ParakeetModels.shared.endUse()
            throw error
        }
        await ParakeetModels.shared.endUse()
        let transcribeTime = Date().timeIntervalSince(clock) - decodeTime
        guard !segments.isEmpty else { throw Failure("Aucune parole reconnue dans \(name).") }

        let turns = await MeetingFinalizer.voices(cap: nil) { audio }
        try Task.checkCancellation()
        let attribution = SpeakerAssignment.attribute(
            segments,
            turns: turns,
            fallbackID: Speaker.othersID,
            transform: { MeetingNumbers.text(corrector.apply(to: $0).text) }
        )
        progress(1)
        Log.speech.info("""
            audio import — \(Double(audio.sampleCount) / ChannelPipeline.rate, format: .fixed(precision: 0))s, \
            \(segments.count, privacy: .public) cuts, \(segments.reduce(0) { $0 + $1.words.count }, privacy: .public) words, \
            \(attribution.labels.count, privacy: .public) voices, \(cohere ? "Cohere" : "Parakeet", privacy: .public); \
            decode \(decodeTime, format: .fixed(precision: 1))s, transcription \(transcribeTime, format: .fixed(precision: 1))s, \
            total \(Date().timeIntervalSince(clock), format: .fixed(precision: 1))s
            """)
        return AudioImport.transcript(attribution.segments)
    }

    /// The whole file at 16 kHz mono; reports 0…1 of the file read.
    private static func decode(_ url: URL, name: String, progress: (Double) -> Void) throws -> Samples {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let converter = PCMConverter(from: file.processingFormat),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16)
        else { throw Failure("Aucune piste audio lisible dans \(name).") }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard duration <= AudioImport.longest else {
            throw Failure("\(name) dure plus de \(FrenchFormat.duration(AudioImport.longest)) : trop long pour être importé.")
        }
        var audio = Samples()
        audio.values.reserveCapacity(Int(duration * ChannelPipeline.rate) + MeetingAudioFormat.sampleRate)
        while file.framePosition < file.length {
            try Task.checkCancellation()
            do {
                try file.read(into: buffer)
            } catch {
                throw Failure("\(name) n'a pas pu être lu jusqu'au bout.")
            }
            guard buffer.frameLength > 0 else { break }
            audio.values += converter.convert(buffer).map { Int16(max(-1, min(1, $0)) * Float(Int16.max)) }
            progress(Double(file.framePosition) / Double(file.length))
        }
        return audio
    }

    /// VAD and cuts as `ChannelPipeline.analyse` makes them, each cut transcribed in turn so
    /// one engine works at a time. Cohere failing once hands the rest to Parakeet, as in a
    /// meeting (FLU-150).
    private static func cuts(
        _ audio: Samples,
        cohere: inout Bool,
        corrector: DictionaryCorrector,
        progress: (Double) -> Void
    ) async throws -> [TranscriptSegment] {
        let hop = ChannelPipeline.hop
        let vad = try await MeetingSpeechModels.shared.vadManager()
        var state = VadStreamState.initial()
        var segmenter = UtteranceSegmenter()
        var probabilities: [Float] = []
        var segments: [TranscriptSegment] = []
        var reported = -1

        func transcribe(_ utterances: [Utterance]) async throws {
            for utterance in utterances {
                let samples = audio.floats(utterance.startSample, min(utterance.endSample, audio.sampleCount))
                let start = Double(utterance.startSample) / ChannelPipeline.rate
                let evidence = Array(HallucinationGuard.hops(probabilities, from: utterance.startSample, to: utterance.endSample, hop: hop))
                let segment: TranscriptSegment?
                do {
                    segment = try await ChannelPipeline.transcribe(samples, start: start, source: .system, vad: evidence, corrector: corrector,
                                                                   engine: cohere ? .cohere : .parakeet(try await ParakeetModels.shared.manager()))
                } catch where cohere {
                    cohere = false
                    Log.speech.error("audio import · Cohere failed, Parakeet transcribes from here: \(error.localizedDescription, privacy: .public)")
                    Diagnostics.recovery("meeting.import.cohere.fallback", error)
                    segment = try await ChannelPipeline.transcribe(samples, start: start, source: .system, vad: evidence, corrector: corrector,
                                                                   engine: .parakeet(try await ParakeetModels.shared.manager()))
                }
                if let segment { segments.append(segment) }
            }
        }

        for position in stride(from: 0, to: audio.sampleCount, by: hop) {
            try Task.checkCancellation()
            let result = try await vad.processStreamingChunk(audio.floats(position, position + hop), state: state)
            state = result.state
            probabilities.append(result.probability)
            try await transcribe(segmenter.push(result.probability))
            let percent = (position + hop) * 100 / audio.sampleCount
            if percent != reported {
                reported = percent
                progress(Double(min(percent, 100)) / 100)
            }
        }
        try await transcribe(segmenter.finish())
        return segments
    }
}
