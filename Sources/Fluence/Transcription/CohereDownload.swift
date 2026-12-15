import FluenceCore
import Foundation
import Observation

/// FLU-150: Cohere Transcribe 2 Nano's download, as `ParakeetDownload` does Parakeet's. Started
/// when Précis is chosen and at launch in Précis, never at a key-down; until it is complete on
/// disk Précis dictates with Parakeet and Réglages shows this download.
@MainActor
@Observable
final class CohereDownload {
    static let shared = CohereDownload()

    private(set) var phase: ModelDownloadPhase = .idle
    /// The model is complete on disk; read from the disk at launch, after a download, and on
    /// every `refresh()` (each key-down). Views read this, never the disk.
    private(set) var isReady: Bool

    static let totalBytes: Int64 = 569_000_000

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Tells one start from the next, so a cancelled download's late reports change nothing.
    @ObservationIgnored private var attempt = 0

    private init() {
        isReady = CohereModels.isDownloaded
    }

    var fraction: Double? {
        if case .downloading(let fraction) = phase { return fraction }
        return nil
    }

    @discardableResult
    func refresh() -> Bool {
        isReady = CohereModels.isDownloaded
        return isReady
    }

    /// Starts the download, unless the model is already there or on its way.
    func start() {
        guard task == nil, !refresh() else { return }
        phase = .downloading(0)
        attempt += 1
        let attempt = self.attempt
        Log.speech.info("Cohere: download started")
        task = Task {
            do {
                try await CohereModels.download { fraction in
                    Task { @MainActor in CohereDownload.shared.progressed(fraction, attempt: attempt) }
                }
                self.finished(nil, attempt: attempt)
            } catch {
                self.finished(error, attempt: attempt)
            }
        }
    }

    /// ✕: what already arrived stays in FluidAudio's cache and the next attempt resumes from it.
    func cancel() {
        guard let task else { return }
        task.cancel()
        self.task = nil
        phase = .idle
        Log.speech.info("Cohere: download cancelled")
    }

    private func progressed(_ fraction: Double, attempt: Int) {
        guard attempt == self.attempt, task != nil, case .downloading(let shown) = phase else { return }
        phase = .downloading(max(shown, fraction))
    }

    private func finished(_ error: Error?, attempt: Int) {
        guard attempt == self.attempt, task != nil else { return }
        task = nil
        if let error {
            Log.speech.error("Cohere: download failed — \(error.localizedDescription)")
            Diagnostics.error("speech.cohere.download", error)
            phase = .failed
            refresh()
            return
        }
        phase = .idle
        if refresh() {
            Log.speech.info("Cohere: download complete")
            // The first load compiles for ~25 s: done now, in the background, not on a key-down.
            Settings.shared.prewarmCurrentEngine()
        } else {
            Log.speech.error("Cohere: download ended but the model folder is incomplete")
            Diagnostics.error("speech.cohere.incomplete")
            phase = .failed
        }
    }
}
