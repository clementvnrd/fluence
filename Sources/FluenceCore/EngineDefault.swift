import Foundation

/// Which speech engine a dictation runs on (FLU-29, FLU-158, FLU-150).
///
/// Parakeet Ultra in Rapide and under Cloud, Cohere Transcribe 2 Nano in Précis; the engine once
/// stored in the settings is not read any more. Nothing waits behind a download: Précis dictates
/// with Parakeet until Cohere is complete on disk, and Apple, which ships with macOS, stands in
/// while Parakeet is not.
public enum EngineDefault {
    /// The engine that runs at key-down.
    public static func active(mode: TranscriptionMode, parakeetReady: Bool, cohereReady: Bool) -> ComparedEngine {
        if mode == .precis, cohereReady { return .cohere }
        return parakeetReady ? .parakeet : .apple
    }
}

/// FLU-150: the three cards of Réglages › Transcription, one stored value.
public enum TranscriptionMode: String, CaseIterable, Sendable {
    /// Parakeet, on this Mac (the default; « Privé » before FLU-150).
    case rapide
    /// Cohere Transcribe 2 Nano, on this Mac: fewer errors, about three times slower.
    case precis
    /// ElevenLabs with the user's key, Parakeet as the fallback (« Précis » before FLU-150).
    case cloud

    /// The stored mode; before FLU-150 only a cloud provider was stored, which meant Cloud.
    public static func stored(_ raw: String?, cloudProvider: String?) -> TranscriptionMode {
        raw.flatMap(TranscriptionMode.init) ?? (cloudProvider.flatMap(CloudProvider.init) == nil ? .rapide : .cloud)
    }
}

/// Whether a downloaded Core ML model folder is complete enough to load (FLU-29).
///
/// FluidAudio writes each file through a `.partial` staging file and moves it in place once
/// whole, one file at a time; a download cancelled between two files leaves a bundle with its
/// `coremldata.bin` but no weights, which the old « Encoder.mlmodelc exists » test took for a
/// finished download — and the next dictation then waited on the rest of it.
public enum ModelFolderCheck {
    /// The files every compiled bundle of the Parakeet family carries (checked on the Ultra
    /// layout FluidAudio 0.17 downloads).
    public static let bundleFiles = ["coremldata.bin", "weights/weight.bin"]

    /// - Parameters:
    ///   - files: every regular file under the model folder, as paths relative to it.
    ///   - bundles: the `.mlmodelc` bundles the model needs.
    ///   - otherFiles: plain files it needs too (the vocabulary).
    public static func isComplete(files: Set<String>, bundles: Set<String>, otherFiles: Set<String>) -> Bool {
        guard !files.contains(where: { $0.hasSuffix(".partial") }) else { return false }
        for bundle in bundles {
            for part in bundleFiles where !files.contains(bundle + "/" + part) { return false }
        }
        return otherFiles.isSubset(of: files)
    }

    /// Every regular file under `folder`, as paths relative to it; empty when it is missing.
    public static func files(under folder: URL) -> Set<String> {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        let prefix = folder.standardizedFileURL.path + "/"
        var files = Set<String>()
        for case let item as URL in enumerator where !item.hasDirectoryPath {
            let path = item.standardizedFileURL.path
            if path.hasPrefix(prefix) { files.insert(String(path.dropFirst(prefix.count))) }
        }
        return files
    }
}

/// A model download's progress as the UI shows it: « 42 % », « 252 Mo sur 600 Mo ».
public enum DownloadProgressText {
    /// FluidAudio's repo download reports bytes on the first half of its scale and keeps the
    /// second half for a Core ML compile that a download-only call never runs: the bytes'
    /// share is the reported value over that half, clamped to 0…1.
    public static func byteFraction(reported: Double, downloadPhaseWeight: Double = 0.5) -> Double {
        guard reported.isFinite, downloadPhaseWeight > 0 else { return 0 }
        return min(1, max(0, reported / downloadPhaseWeight))
    }

    /// « 252 Mo sur 600 Mo »: both in megabytes, whole, the done part rounded down.
    public static func amount(fraction: Double, totalBytes: Int64) -> String {
        let clamped = fraction.isFinite ? min(1, max(0, fraction)) : 0
        let total = Double(max(0, totalBytes)) / 1e6
        let done = Int((total * clamped).rounded(.down))
        return "\(done)" + FrenchFormat.space + "Mo sur " + "\(Int(total.rounded()))" + FrenchFormat.space + "Mo"
    }
}

extension FrenchFormat {
    /// « 42 % », with the non-breaking space French puts before the sign. Rounded down, so a
    /// download never reads « 100 % » before it is over.
    public static func percent(_ fraction: Double) -> String {
        let clamped = fraction.isFinite ? min(1, max(0, fraction)) : 0
        return "\(Int((clamped * 100).rounded(.down)))" + space + "%"
    }
}
