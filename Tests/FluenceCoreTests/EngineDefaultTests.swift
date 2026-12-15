import Foundation
import Testing

@testable import FluenceCore

/// FLU-29 / FLU-158: Parakeet Ultra in every language, Apple only until it is on disk. The
/// engine once stored (apple, whisper, cohere, parakeet) is not read any more, so every stored
/// value lands on this rule: Parakeet once downloaded. FLU-150: Précis runs Cohere once on disk.
struct EngineDefaultTests {
    @Test func parakeetOnceReadyAppleUntilThen() {
        #expect(EngineDefault.active(mode: .rapide, parakeetReady: true, cohereReady: true) == .parakeet)
        #expect(EngineDefault.active(mode: .rapide, parakeetReady: false, cohereReady: false) == .apple)
    }

    /// FLU-150: Précis is Cohere, local; Parakeet (then Apple) dictates until Cohere is on disk.
    @Test func preciseRunsCohereOnceOnDisk() {
        #expect(EngineDefault.active(mode: .precis, parakeetReady: true, cohereReady: true) == .cohere)
        #expect(EngineDefault.active(mode: .precis, parakeetReady: true, cohereReady: false) == .parakeet)
        #expect(EngineDefault.active(mode: .precis, parakeetReady: false, cohereReady: false) == .apple)
    }

    /// Cloud keeps Parakeet under `CloudEngine`, as the old « Précis » did.
    @Test func cloudWrapsParakeet() {
        #expect(EngineDefault.active(mode: .cloud, parakeetReady: true, cohereReady: true) == .parakeet)
        #expect(EngineDefault.active(mode: .cloud, parakeetReady: false, cohereReady: true) == .apple)
    }

    /// Whisper is gone; Cohere is back as Précis' engine (FLU-150).
    @Test func parakeetItsStandInAndCohere() {
        #expect(ComparedEngine.allCases == [.apple, .parakeet, .cohere])
        #expect(ComparedEngine.cohere.displayName == "Cohere")
        #expect(ComparedEngine(rawValue: "whisper") == nil)
    }

    /// FLU-150: one stored mode. Before it, a stored cloud provider meant the cloud mode.
    @Test func storedModeOrMigratedFromTheCloudProvider() {
        #expect(TranscriptionMode.stored(nil, cloudProvider: nil) == .rapide)
        #expect(TranscriptionMode.stored(nil, cloudProvider: "elevenlabs") == .cloud)
        #expect(TranscriptionMode.stored(nil, cloudProvider: "mistral") == .rapide)
        #expect(TranscriptionMode.stored("precis", cloudProvider: "elevenlabs") == .precis)
        #expect(TranscriptionMode.stored("rapide", cloudProvider: "elevenlabs") == .rapide)
        #expect(TranscriptionMode.stored("cloud", cloudProvider: nil) == .cloud)
        #expect(TranscriptionMode.stored("garbage", cloudProvider: nil) == .rapide)
    }
}

/// FLU-29: a cancelled download is not a downloaded model.
struct ModelFolderCheckTests {
    private let bundles: Set<String> = ["Encoder.mlmodelc", "Decoder.mlmodelc"]
    private let vocabulary: Set<String> = ["parakeet_vocab.json"]

    private var complete: Set<String> {
        ["Encoder.mlmodelc/coremldata.bin", "Encoder.mlmodelc/model.mil", "Encoder.mlmodelc/weights/weight.bin",
         "Decoder.mlmodelc/coremldata.bin", "Decoder.mlmodelc/weights/weight.bin", "parakeet_vocab.json", "config.json"]
    }

    @Test func aCompleteFolderPasses() {
        #expect(ModelFolderCheck.isComplete(files: complete, bundles: bundles, otherFiles: vocabulary))
    }

    @Test func aBundleWithoutItsWeightsFails() {
        var files = complete
        files.remove("Encoder.mlmodelc/weights/weight.bin")
        #expect(!ModelFolderCheck.isComplete(files: files, bundles: bundles, otherFiles: vocabulary))
    }

    @Test func aStagingFileFails() {
        var files = complete
        files.insert("Decoder.mlmodelc/weights/weight.bin.partial")
        #expect(!ModelFolderCheck.isComplete(files: files, bundles: bundles, otherFiles: vocabulary))
    }

    /// Audit 3 A7-3: the files are read from disk, relative to the model folder, so a model
    /// cut mid-download (a bundle without its weights) is not taken for a model.
    @Test func filesAreListedRelativeToTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fluence-modelcheck-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for path in ["AudioEncoder.mlmodelc/coremldata.bin", "AudioEncoder.mlmodelc/weights/weight.bin", "TextDecoder.mlmodelc/coremldata.bin", "config.json"] {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        let files = ModelFolderCheck.files(under: folder)
        #expect(files == ["AudioEncoder.mlmodelc/coremldata.bin", "AudioEncoder.mlmodelc/weights/weight.bin", "TextDecoder.mlmodelc/coremldata.bin", "config.json"])
        #expect(!ModelFolderCheck.isComplete(files: files, bundles: ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc"], otherFiles: []))
        #expect(ModelFolderCheck.isComplete(files: files, bundles: ["AudioEncoder.mlmodelc"], otherFiles: []))
        #expect(ModelFolderCheck.files(under: folder.appendingPathComponent("absent")).isEmpty)
    }

    @Test func aMissingVocabularyOrBundleFails() {
        var files = complete
        files.remove("parakeet_vocab.json")
        #expect(!ModelFolderCheck.isComplete(files: files, bundles: bundles, otherFiles: vocabulary))
        #expect(!ModelFolderCheck.isComplete(files: [], bundles: bundles, otherFiles: vocabulary))
    }
}

/// FLU-29: « 42 % », « 252 Mo sur 600 Mo ».
struct DownloadProgressTextTests {
    @Test func percentWithANoBreakSpace() {
        #expect(FrenchFormat.percent(0.42) == "42\u{00A0}%")
        #expect(FrenchFormat.percent(0) == "0\u{00A0}%")
        #expect(FrenchFormat.percent(0.999) == "99\u{00A0}%")
        #expect(FrenchFormat.percent(1) == "100\u{00A0}%")
        #expect(FrenchFormat.percent(1.4) == "100\u{00A0}%")
        #expect(FrenchFormat.percent(-1) == "0\u{00A0}%")
        #expect(FrenchFormat.percent(.nan) == "0\u{00A0}%")
    }

    @Test func amountOfTheTotal() {
        #expect(DownloadProgressText.amount(fraction: 0.42, totalBytes: 600_000_000) == "252\u{00A0}Mo sur 600\u{00A0}Mo")
        #expect(DownloadProgressText.amount(fraction: 0, totalBytes: 600_000_000) == "0\u{00A0}Mo sur 600\u{00A0}Mo")
        #expect(DownloadProgressText.amount(fraction: 1, totalBytes: 600_000_000) == "600\u{00A0}Mo sur 600\u{00A0}Mo")
    }

    @Test func bytesAreTheFirstHalfOfFluidAudiosScale() {
        #expect(DownloadProgressText.byteFraction(reported: 0.21) == 0.42)
        #expect(DownloadProgressText.byteFraction(reported: 0.5) == 1)
        #expect(DownloadProgressText.byteFraction(reported: 0.9) == 1)
        #expect(DownloadProgressText.byteFraction(reported: -0.1) == 0)
        #expect(DownloadProgressText.byteFraction(reported: .infinity) == 0)
    }
}
