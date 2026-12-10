import Foundation

/// The speech models Fluence can find on disk, which of them the app still uses, and what
/// they weigh (FLU-31: Réglages › Transcription lists them, and offers *Supprimer* for the
/// ones nothing uses). Where each one lives is the app's business; this is the rule.
public enum SpeechModel: String, CaseIterable, Sendable, Identifiable {
    /// Dictation and meetings: the only model the app loads (FLU-158).
    case parakeetUltra
    /// The Parakeet the app used before Ultra (FLU-24). Nothing in the app loads it any more;
    /// only the French bench compares against it.
    case parakeetV3
    /// The small CTC model behind vocabulary boosting, removed from the app (FLU-158): a copy
    /// left on disk is listed as unused, so the user can delete it.
    case parakeetVocabulary
    /// Whisper's and Cohere's models, the engines removed from the app (FLU-158): listed as
    /// unused the same way, never deleted without the user's click.
    case whisper
    case cohere

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .parakeetUltra: "Parakeet Ultra"
        case .parakeetV3: "Parakeet v3"
        case .parakeetVocabulary: "Parakeet · vocabulaire"
        case .whisper: "Whisper"
        case .cohere: "Cohere Transcribe"
        }
    }

    /// Whether the app needs this model: Parakeet Ultra only, for dictation and meetings.
    public var isUsed: Bool { self == .parakeetUltra }
}

/// One model found on disk, as Réglages shows it.
public struct InstalledSpeechModel: Equatable, Sendable, Identifiable {
    public let model: SpeechModel
    public let bytes: Int64

    public var id: SpeechModel { model }

    /// Only a model nothing uses may be deleted, and only by the user's click.
    public var canDelete: Bool { !model.isUsed }

    /// "3,2 Go · inutilisé" or "632 Mo · utilisé".
    public var subtitle: String {
        FrenchFormat.bytes(bytes) + (model.isUsed ? " · utilisé" : " · inutilisé")
    }
}

public enum SpeechModelInventory {
    /// The models found on disk with their sizes: the ones in use first, then the heaviest.
    /// - Parameter sizes: bytes on disk per model present; absent models are left out.
    public static func installed(sizes: [SpeechModel: Int64]) -> [InstalledSpeechModel] {
        sizes
            .map { InstalledSpeechModel(model: $0.key, bytes: max(0, $0.value)) }
            .sorted { lhs, rhs in
                if lhs.model.isUsed != rhs.model.isUsed { return lhs.model.isUsed }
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
