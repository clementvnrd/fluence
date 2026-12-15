import Foundation
import Testing

@testable import FluenceCore

/// FLU-31: the models on disk, which ones are still used, what they weigh.
struct SpeechModelInventoryTests {
    private let nbsp = FrenchFormat.space

    /// Clement's Air on 2026-10-26, sizes as measured on disk (Whisper: Small + Large Turbo).
    private let clementsDisk: [SpeechModel: Int64] = [
        .parakeetUltra: 632_300_000,
        .parakeetV3: 483_300_000,
        .whisper: 3_681_600_000,
    ]

    @Test func sizesReadTheFrenchWay() {
        #expect(FrenchFormat.bytes(3_195_100_000) == "3,2\(nbsp)Go")
        #expect(FrenchFormat.bytes(632_300_000) == "632\(nbsp)Mo")
        #expect(FrenchFormat.bytes(19_600_000) == "20\(nbsp)Mo")
        #expect(FrenchFormat.bytes(999_700_000) == "1,0\(nbsp)Go")
        #expect(FrenchFormat.bytes(4_500) == "5\(nbsp)Ko")
        #expect(FrenchFormat.bytes(12) == "12\(nbsp)o")
        #expect(FrenchFormat.bytes(-5) == "0\(nbsp)o")
    }

    @Test func clementsUnusedModelsAreTheHeavyOnes() {
        let models = SpeechModelInventory.installed(sizes: clementsDisk)
        #expect(models.map(\.model) == [.parakeetUltra, .whisper, .parakeetV3])
        #expect(models.filter(\.canDelete).map(\.model) == [.whisper, .parakeetV3])
        #expect(SpeechModelInventory.reclaimableBytes(models) == 3_681_600_000 + 483_300_000)
        #expect(models[0].subtitle == "632\(nbsp)Mo · utilisé")
        #expect(models[1].subtitle == "3,7\(nbsp)Go · inutilisé")
    }

    /// Parakeet Ultra runs dictation, meetings and every fallback: never deletable. Cohere Nano
    /// only while Précis is the mode (FLU-150).
    @Test func parakeetUltraAlwaysCohereNanoInPrecise() {
        #expect(SpeechModel.allCases.filter { $0.isUsed(precise: false) } == [.parakeetUltra])
        #expect(SpeechModel.allCases.filter { $0.isUsed(precise: true) } == [.parakeetUltra, .cohereNano])
        let sizes: [SpeechModel: Int64] = [.parakeetUltra: 1, .cohereNano: 2]
        #expect(SpeechModelInventory.installed(sizes: sizes, precise: false).filter(\.canDelete).map(\.model) == [.cohereNano])
        #expect(SpeechModelInventory.installed(sizes: sizes, precise: true).allSatisfy { !$0.canDelete })
        #expect(SpeechModel.cohereNano.displayName == "Cohere Transcribe 2 Nano")
    }

    /// FLU-158: Whisper, Cohere and the vocabulary model left on disk by an older version are
    /// listed as unused, deletable on the user's click, never deleted by the app.
    @Test func removedEnginesModelsAreListedAsUnused() {
        let models = SpeechModelInventory.installed(sizes: [.whisper: 10, .cohere: 20, .parakeetVocabulary: 5, .parakeetUltra: 1])
        #expect(models.map(\.model) == [.parakeetUltra, .cohere, .whisper, .parakeetVocabulary])
        #expect(models.dropFirst().allSatisfy { $0.canDelete && $0.subtitle.hasSuffix("inutilisé") })
        #expect(SpeechModel.cohere.displayName == "Cohere Transcribe (ancien)")
        #expect(SpeechModel.whisper.displayName == "Whisper")
    }

    @Test func absentModelsAreNotListed() {
        let models = SpeechModelInventory.installed(sizes: [.parakeetUltra: 1])
        #expect(models.map(\.model) == [.parakeetUltra])
        #expect(SpeechModelInventory.installed(sizes: [:]).isEmpty)
    }

    @Test func totalCountsEverything() {
        let models = SpeechModelInventory.installed(sizes: clementsDisk)
        #expect(SpeechModelInventory.totalBytes(models) == clementsDisk.values.reduce(0, +))
    }
}
