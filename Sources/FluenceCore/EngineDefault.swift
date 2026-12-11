import Foundation

/// Which speech engine a dictation runs on (FLU-29, FLU-158).
///
/// Parakeet Ultra, in every dictation language (they are its 25). It is the only local engine
/// the user sees since FLU-158: Whisper and Cohere were removed and Apple is no longer a choice,
/// so the engine once stored in the settings is not read any more. Apple, which ships with
/// macOS, only stands in while Parakeet's model is not complete on disk: no dictation ever waits
/// behind a 600 MB download.
public enum EngineDefault {
    /// The engine that runs at key-down.
    public static func active(parakeetReady: Bool) -> ComparedEngine {
        parakeetReady ? .parakeet : .apple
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
