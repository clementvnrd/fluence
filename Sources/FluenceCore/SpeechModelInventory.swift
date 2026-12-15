import Foundation

/// The speech models Fluence can find on disk, which of them the app still uses, and what
/// they weigh (FLU-31: Réglages › Transcription lists them, and offers *Supprimer* for the
/// ones nothing uses). Where each one lives is the app's business; this is the rule.
public enum SpeechModel: String, CaseIterable, Sendable, Identifiable {
    /// Dictation and meetings in Rapide and Cloud, and every fallback (FLU-158).
    case parakeetUltra
    /// Précis' engine, dictation and meetings (FLU-150), through FluidAudio.
    case cohereNano
    /// The Parakeet the app used before Ultra (FLU-24). Nothing in the app loads it any more;
    /// only the French bench compares against it.
    case parakeetV3
    /// The small CTC model behind vocabulary boosting, removed from the app (FLU-158): a copy
    /// left on disk is listed as unused, so the user can delete it.
    case parakeetVocabulary
    /// Whisper's and the first Cohere's (MLX) models, the engines removed from the app
    /// (FLU-158): listed as unused the same way, never deleted without the user's click.
    case whisper
    case cohere

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .parakeetUltra: "Parakeet Ultra"
        case .cohereNano: "Cohere Transcribe 2 Nano"
        case .parakeetV3: "Parakeet v3"
        case .parakeetVocabulary: "Parakeet · vocabulaire"
        case .whisper: "Whisper"
        case .cohere: "Cohere Transcribe (ancien)"
        }
    }

    /// Whether the app needs this model: Parakeet Ultra always, Cohere Nano in Précis.
    public func isUsed(precise: Bool) -> Bool { self == .parakeetUltra || (precise && self == .cohereNano) }
}

/// One model found on disk, as Réglages shows it.
public struct InstalledSpeechModel: Equatable, Sendable, Identifiable {
    public let model: SpeechModel
    public let bytes: Int64
    public let isUsed: Bool

    public var id: SpeechModel { model }

    /// Only a model nothing uses may be deleted, and only by the user's click.
    public var canDelete: Bool { !isUsed }

    /// "3,2 Go · inutilisé" or "632 Mo · utilisé".
    public var subtitle: String {
        FrenchFormat.bytes(bytes) + (isUsed ? " · utilisé" : " · inutilisé")
    }
}

public enum SpeechModelInventory {
    /// The models found on disk with their sizes: the ones in use first, then the heaviest.
    /// - Parameters:
    ///   - sizes: bytes on disk per model present; absent models are left out.
    ///   - precise: Précis is the mode, so Cohere Nano is in use.
    public static func installed(sizes: [SpeechModel: Int64], precise: Bool = false) -> [InstalledSpeechModel] {
        sizes
            .map { InstalledSpeechModel(model: $0.key, bytes: max(0, $0.value), isUsed: $0.key.isUsed(precise: precise)) }
            .sorted { lhs, rhs in
                if lhs.isUsed != rhs.isUsed { return lhs.isUsed }
                if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
                return lhs.model.rawValue < rhs.model.rawValue
            }
    }

    /// What the models nothing uses take on disk.
    public static func reclaimableBytes(_ models: [InstalledSpeechModel]) -> Int64 {
        models.filter(\.canDelete).reduce(0) { $0 + $1.bytes }
    }

    public static func totalBytes(_ models: [InstalledSpeechModel]) -> Int64 {
        models.reduce(0) { $0 + $1.bytes }
    }
}
