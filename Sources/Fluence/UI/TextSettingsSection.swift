import FluenceCore
import SwiftUI

/// Réglages ▸ Texte (FLU-12, mock-up 08): snippets, code formatting, and learning from your
/// corrections. The cleanup level is in Transcription (FLU-128).
struct TextSettingsSection: View {
    @State private var settings = Settings.shared
    @State private var snippets = SnippetStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        SectionCard {
            SettingsRow(
                systemImage: "text.badge.plus",
                title: "Snippets",
                subtitle: FrenchFormat.count(snippets.entries.count, "raccourci vocal", "raccourcis vocaux"),
                info: "Dites une courte phrase, Fluence écrit le texte complet : par exemple \(FrenchFormat.quoted("mon adresse")) → votre adresse."
            ) {
                HStack(spacing: DS.Space.snug) {
                    CapButton(title: "Gérer les snippets", systemImage: "chevron.right", height: 28) {
                        MainNavigation.shared.show(.snippets, openWindow: openWindow)
                    }
                    RowToggle(isOn: $settings.snippetsEnabled)
                }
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
