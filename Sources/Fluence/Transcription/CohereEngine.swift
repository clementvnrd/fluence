import AVFoundation
import FluenceCore
import FluidAudio
import Foundation

/// FLU-150: Cohere Transcribe 2 Nano through FluidAudio's `CoherePipeline` (Core ML, Neural
/// Engine), the engine of « Précis ». Built like `ParakeetEngine`: the audio piles up while the
/// key is held and is transcribed in one pass on release, ~0.3 s for 5–15 s of speech (about
/// three times Parakeet), with 13–27 % fewer errors on the French bench (docs/SPEECH-MODELS.md).
actor CohereEngine: TranscriptionEngine {
    /// Everything heard since `start()`, at 16 kHz mono.
    private var samples: [Float] = []
    private var continuation: AsyncThrowingStream<TranscriptionChunk, Error>.Continuation?
    private let converter = AudioConverter()

    func preferredInputFormat() async -> AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)
    }

    func start() async throws -> AsyncThrowingStream<TranscriptionChunk, Error> {
        samples.removeAll(keepingCapacity: true)
        let (stream, streamContinuation) = AsyncThrowingStream<TranscriptionChunk, Error>.makeStream()
        continuation = streamContinuation
        // Loaded here, while the user talks; never downloaded here (`CohereDownload` does that,
        // and `Settings.activeEngine` picks Cohere only once it is on disk).
        _ = try await CohereModels.shared.models()
        return stream
    }

    func feed(_ chunk: AudioChunk) async {
        let buffer = chunk.buffer
        guard buffer.frameLength > 0 else { return }
        // Same reason as Parakeet: the pipeline takes [Float] at face value, at 16 kHz.
        do {
            samples.append(contentsOf: try converter.resampleBuffer(buffer))
        } catch {
            Log.speech.error("Cohere: audio conversion failed — \(error.localizedDescription)")
            Diagnostics.error("speech.cohere.convert", error)
        }
    }

    func finish() async {
        defer {
            continuation?.finish()
            continuation = nil
            samples.removeAll(keepingCapacity: true)
        }
        guard samples.count >= 1_600 else {
            Log.speech.info("Cohere: skipped — only \(self.samples.count) samples captured (< 0.1s)")
            return
        }
        do {
            let started = Date()
            let result = try await CohereModels.shared.transcribe(samples, mode: CohereModels.dictationMode)
            let elapsed = Date().timeIntervalSince(started)
            let audioSeconds = Double(samples.count) / 16_000
            Log.speech.info("""
                Cohere: \(audioSeconds, format: .fixed(precision: 1))s audio in \
                \(elapsed, format: .fixed(precision: 2))s \
                (\(audioSeconds / max(elapsed, 0.001), format: .fixed(precision: 0))× realtime)
                """)
            continuation?.yield(TranscriptionChunk(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines), isFinal: true))
        } catch {
            Log.speech.error("Cohere failed: \(error.localizedDescription)")
            Diagnostics.error("speech.cohere.failed", error)
            continuation?.finish(throwing: error)
            continuation = nil
        }
    }

    func cancel() async {
        samples.removeAll(keepingCapacity: false)
        continuation?.finish()
        continuation = nil
    }
}

/// FLU-150: Cohere Transcribe 2 Nano's models, one loaded copy for the whole process, shared by
/// dictation and meetings. The first load compiles them for the Neural Engine (~25 s, once per
/// install), later loads take under a second: `Settings.prewarmCurrentEngine` loads them in the
/// background when Précis is chosen and at launch in Précis.
///
/// shortcut: once loaded they stay for the life of the process (~0.4–0.6 GB), unlike Parakeet's
/// idle unload (FLU-31); add `ModelResidency` here if memory complaints come from Précis users.
actor CohereModels {
    static let shared = CohereModels()

    /// FluidAudio's q8 Core ML build (encoder v3, decoder v4, word-timestamp heads): 569 MB.
    nonisolated static let repo: Repo = .cohereTranscribe2NanoCoreml
    nonisolated static var folder: URL { MLModelConfigurationUtils.defaultModelsDirectory(for: repo) }

    /// Measured (docs/SPEECH-MODELS.md, FLU-150): on dictation clean = verbatim within 0.2 pt and
    /// verbatim writes as few « euh » as Parakeet, which Léger removes; on meetings verbatim wrote
    /// 128 « euh » on a call's far end (reference 29) and clean none, with the same content kept.
    static let dictationMode: CohereAsrConfig.TranscriptMode = .verbatim
    static let meetingMode: CohereAsrConfig.TranscriptMode = .clean

    /// The files `ModelHub.download` fetches for this repo, all on disk and none half-written.
    nonisolated static var isDownloaded: Bool {
        typealias Names = ModelNames.CohereTranscribe
        return ModelFolderCheck.isComplete(
            files: ModelFolderCheck.files(under: folder),
            bundles: [Names.encoderV3CompiledFile, Names.decoderCacheExternalV4CompiledFile, Names.alignmentHeadCompiledFile],
            otherFiles: [Names.vocab, Names.alignmentTokenizer]
        )
    }

    /// Fetches the files only, reporting 0…1 of the bytes. Only `CohereDownload` calls it.
    nonisolated static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await ModelHub.download(repo, to: MLModelConfigurationUtils.defaultModelsDirectory(), progressHandler: { report in
            if case .downloading = report.phase {
                progress(DownloadProgressText.byteFraction(reported: report.fractionCompleted))
            }
        })
        try Task.checkCancellation()
        progress(1)
    }

    private let pipeline = CoherePipeline()
    private var loaded: CoherePipeline.LoadedModels?
    private var loading: Task<CoherePipeline.LoadedModels, Error>?

    /// The loaded models; callers arriving during the load wait on the same task. Never
    /// downloads: a missing model throws, and the caller falls back to Parakeet.
    func models() async throws -> CoherePipeline.LoadedModels {
        if let loaded { return loaded }
        if let loading { return try await loading.value }
        let task = Task<CoherePipeline.LoadedModels, Error> {
            guard Self.isDownloaded else { throw CohereAsrError.modelNotFound(Self.repo.folderName) }
            Log.speech.info("Cohere: loading models from disk")
            let started = Date()
            let folder = Self.folder
            let models = try await CoherePipeline.loadModels(encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano)
            Log.speech.info("Cohere: models ready in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s")
            return models
        }
        loading = task
        // A failure is not remembered: the next use tries again.
        do {
            let models = try await task.value
            loaded = models
            loading = nil
            return models
        } catch {
            loading = nil
            throw error
        }
    }

    /// One pass over 16 kHz mono audio. Language detected (`nil`): forcing French made the
    /// decoder loop once on a webcam clip in the bench, detection never did.
    func transcribe(_ samples: [Float], mode: CohereAsrConfig.TranscriptMode) async throws -> CoherePipeline.TranscriptionResult {
        let models = try await models()
        return try await pipeline.transcribeLong(audio: samples, models: models, language: nil, transcriptMode: mode)
    }
}
