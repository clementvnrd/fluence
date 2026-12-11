import FluenceCore
import Foundation
import FluenceDictionary

/// Moteur d'auto-apprentissage de Murmur / Fluence.
/// Analyse les corrections apportées par l'utilisateur pour enrichir automatiquement
/// le dictionnaire personnel et apprendre le vocabulaire de ses projets.
///
/// FLU-11, against main's protections: everything here stays in memory and nothing it reads
/// is logged. « Apprendre les termes fréquents » was removed (FLU-158).
@MainActor
public final class AutoLearningEngine {
    public static let shared = AutoLearningEngine()

    /// Dernier texte dicté et injecté, conservé pour détecter une correction immédiate.
    public private(set) var lastInjectedText: String = ""
    public private(set) var lastInjectedDate: Date?


    /// Enregistre une dictée terminée pour le suivi d'apprentissage.
    public func recordInjectedText(_ text: String) {
        self.lastInjectedText = text
        self.lastInjectedDate = Date()
    }
}
