import FluenceCore
import FluenceDictionary
import AVFoundation
import Foundation
import Speech

/// Live dictation with macOS 26's `SpeechAnalyzer` and a single `SpeechTranscriber`, entirely on
/// the Mac. The app carries no model: macOS downloads and manages the assets of each locale, so
/// the first dictation in a new language can wait a moment for them.
actor AppleSpeechEngine: TranscriptionEngine {
    /// The Mac's own locale (FLU-158: there is no language setting; Apple only stands in until
    /// Parakeet is on disk).
    private let locale = Locale.current

    private var transcriber: SpeechTranscriber?
    private var analyzer: SpeechAnalyzer?
    private var audioInput: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    /// The finalized part of the transcript. Volatile text is shown after it but never kept
    /// here: its final version arrives later and is appended instead.
    private var committed = ""

    func preferredInputFormat() async -> AVAudioFormat? {
        let module = if let transcriber { transcriber } else { Self.makeTranscriber(locale: locale) }
        return await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
    }

    func start() async throws -> AsyncThrowingStream<TranscriptionChunk, Error> {
        guard SpeechTranscriber.isAvailable else {
            throw TranscriptionError.localeUnsupported(locale)
        }

        let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        if supported == nil {
            // Said once in the log rather than silently: this Mac's language has no
            // transcriber, and gets English instead.
            Log.speech.info("SpeechTranscriber has no locale for \(self.locale.identifier, privacy: .public) — using en-US")
        }
        let resolvedLocale = supported ?? Locale(identifier: "en-US")

        let sessionTranscriber = Self.makeTranscriber(locale: resolvedLocale)
        transcriber = sessionTranscriber
        try await Self.ensureModelInstalled(for: sessionTranscriber)

        let (inputSequence, audioInput) = AsyncStream<AnalyzerInput>.makeStream()
        self.audioInput = audioInput

        let analyzer = SpeechAnalyzer(modules: [sessionTranscriber])
        self.analyzer = analyzer
        // Leaning the recognizer toward the user's dictionary catches mishearings that no text
        // correction can undo ("Supabase" heard as "super base"). The pull is soft: spelling
        // stays `DictionaryCorrector`'s job. `biasLimit` keeps the list short, because a long
        // one makes the model hallucinate its terms over silence or unclear audio, which is
        // worse than a misspelling. A context only counts when it is in place before the first
        // audio, and the analyzer initializers that accept one also want the input sequence,
        // which this analyzer only gets in `start(inputSequence:)`; hence `setContext`.
        if let context = await Self.dictionaryContext() {
            try? await analyzer.setContext(context)
        }

        committed = ""

        let (output, outputContinuation) = AsyncThrowingStream<TranscriptionChunk, Error>.makeStream()

        resultsTask = Task { [weak self] in
            do {
                for try await result in sessionTranscriber.results {
                    // The engine went away: nobody is left to hand results to.
                    guard let self else { break }
                    let snapshot = await self.fold(result)
                    outputContinuation.yield(TranscriptionChunk(text: snapshot, isFinal: false))
                }
                let transcript = await self?.committed ?? ""
                outputContinuation.yield(TranscriptionChunk(text: transcript, isFinal: true))
                outputContinuation.finish()
            } catch {
                Log.speech.error("SpeechAnalyzer: results stream failed — \(error.localizedDescription)")
                Diagnostics.error("speech.apple.results", error)
                outputContinuation.finish(throwing: error)
            }
        }

        try await analyzer.start(inputSequence: inputSequence)
        Log.speech.info("SpeechAnalyzer: started for \(resolvedLocale.identifier, privacy: .public)")

        return output
    }

    func feed(_ chunk: AudioChunk) async {
        audioInput?.yield(AnalyzerInput(buffer: chunk.buffer))
    }

    func finish() async {
        audioInput?.finish()
        audioInput = nil

        // Cancelling would throw away the volatile tail; finalizing turns it into final results
        // before the results end, so the last words make it into the final chunk.
        do {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
        } catch {
            Log.speech.error("SpeechAnalyzer: finalize failed — \(error.localizedDescription)")
            Diagnostics.error("speech.apple.finalize", error)
            await analyzer?.cancelAndFinishNow()
        }

        // The results task is not cancelled: it still owes the final chunk, which the
        // controller waits for, and it ends by itself once the results do.
        analyzer = nil
        transcriber = nil
        resultsTask = nil
    }

    func cancel() async {
        audioInput?.finish()
        audioInput = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
        transcriber = nil
        resultsTask = nil
    }

    // MARK: Results

    /// The transcript once `result` is taken into account. Only a final result is kept; a
    /// volatile one is shown after the committed text until its final version replaces it.
    private func fold(_ result: SpeechTranscriber.Result) -> String {
        let text = String(result.text.characters)
        guard result.isFinal else {
            return (committed + text).trimmingCharacters(in: .whitespaces)
        }
        committed += text
        return committed.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Setup

    /// The user's dictionary phrases as recognition context; nil when there are none, so an
    /// empty context is never set.
    ///
    /// The store belongs to the main actor and this runs on the engine's, so the read hops over
    /// with `MainActor.run`. `assumeIsolated` would not check that claim and would kill the
    /// process here. What comes back is a plain array of strings, safe to carry across.
    private static func dictionaryContext() async -> AnalysisContext? {
        let phrases = await MainActor.run { DictionaryStore.shared.biasPhrases }
        guard !phrases.isEmpty else { return nil }
        let context = AnalysisContext()
        context.contextualStrings[.general] = phrases
        Log.speech.info("SpeechAnalyzer: biased toward \(phrases.count) dictionary phrase(s)")
        return context
    }

    private static func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            // Partial text while the user is still speaking: the HUD's live line.
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )
    }

    /// Makes sure the transcriber's speech model is on the Mac, downloading it if needed.
    private static func ensureModelInstalled(for transcriber: SpeechTranscriber) async throws {
        // Locales are compared by their BCP 47 strings: two `Locale` values for the same
        // language can differ in ways that don't matter here.
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        let isInstalled = transcriber.selectedLocales.allSatisfy { locale in
            installed.contains(locale.identifier(.bcp47))
        }
        if isInstalled { return }

        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                Log.speech.info("SpeechAnalyzer: downloading the speech model")
                try await request.downloadAndInstall()
                Log.speech.info("SpeechAnalyzer: speech model installed")
            }
        } catch {
            throw TranscriptionError.modelInstallFailed(error.localizedDescription)
        }
    }

    /// Checks and installs the speech model for a locale in the background, so the first
    /// hold after choosing a language doesn't wait on the asset download.
    static func prewarm(locale: Locale) async {
        guard SpeechTranscriber.isAvailable else { return }
        guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return }
        let transcriber = makeTranscriber(locale: resolved)
        do {
            try await ensureModelInstalled(for: transcriber)
            Log.speech.info("prewarm: speech model ready for \(resolved.identifier, privacy: .public)")
        } catch {
            Log.speech.error("prewarm failed for \(resolved.identifier, privacy: .public): \(error.localizedDescription)")
            Diagnostics.error("speech.apple.prewarm", error)
        }
    }
}
