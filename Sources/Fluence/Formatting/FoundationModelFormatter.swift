import Foundation
import FoundationModels

/// Whether Apple's on-device model (Foundation Models, macOS 26) can run: Command Mode and the
/// meeting notes need it. It no longer cleans dictations: Moyen and Élevé were removed (FLU-158).
enum FoundationModelFormatter {
    /// Whether Apple's on-device model can be used right now.
    static var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    /// Why the on-device model can't be used, in French for the UI. Nil when it can.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return "Ce Mac ne prend pas en charge Apple Intelligence."
            case .appleIntelligenceNotEnabled: return "Apple Intelligence est désactivé dans Réglages Système."
            case .modelNotReady: return "Le modèle local est encore en cours de téléchargement."
            @unknown default: return "Le modèle local est indisponible."
            }
        @unknown default:
            return "Le modèle local est indisponible."
        }
    }
}
