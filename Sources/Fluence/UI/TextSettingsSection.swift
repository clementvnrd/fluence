import FluenceCore
import SwiftUI

/// Réglages ▸ Texte (FLU-12, mock-up 08): snippets, code formatting, and learning from your
/// corrections. The cleanup level is in Transcription (FLU-128).
struct TextSettingsSection: View {
    @State private var settings = Settings.shared

    var body: some View {
        SectionCard {
            // FLU-158: the trigger rule; each snippet has its own switch on the Snippets page.
            SettingsRow(
                systemImage: "text.badge.plus",
                title: "Snippets en milieu de phrase",
                info: "Activé : un déclencheur marche aussi dans une phrase (\(FrenchFormat.quoted("je t'envoie mon calendly"))). "
                    + "Désactivé : seulement dit seul, ou après \(FrenchFormat.quoted("colle"))."
            ) {
                RowToggle(isOn: $settings.snippetsInSentence)
            }
            RowDivider()
            SettingsRow(
                systemImage: "chevron.left.forwardslash.chevron.right",
                title: "Formatage code & terminaux",
                info: "Dans les éditeurs et les terminaux : symboles dictés, options de commande, pas de point final."
            ) {
                RowToggle(isOn: $settings.appAwareStylesEnabled)
            }
            RowDivider()
            SettingsRow(
                systemImage: "brain",
                title: "Apprentissage automatique",
                info: "Quand vous corrigez un nom juste après une dictée (par ex. \(FrenchFormat.quoted("Cubernetes")) → \(FrenchFormat.quoted("Kubernetes"))), Fluence vous propose de l'ajouter au dictionnaire. Vous acceptez ou ignorez, au cas par cas. Pendant 20 secondes, Fluence relit le champ ; rien de ce qui est lu n'est gardé, et les champs de mot de passe ne sont jamais lus."
            ) {
                RowToggle(isOn: $settings.learnFromEdits)
            }
        }
    }
}

extension CleanupLevel {
    var title: String {
        switch self {
        case .none: "Aucun"
        case .light: "Léger"
        }
    }

    var explanation: String {
        switch self {
        case .none: "Ce que le moteur a entendu, tel quel."
        case .light: "Retire les hésitations, bégaiements et répétitions, transforme la ponctuation dictée, "
            + "corrige espaces et majuscules. Instantané."
        }
    }
}
