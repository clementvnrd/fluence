import Foundation
import Testing

@testable import FluenceCore

private let nbsp = "\u{00A0}"

struct CleanupLevelTests {
    @Test func oldSwitchMapsToTheBehaviourItHad() {
        #expect(CleanupLevel.migrated(cleanupEnabled: nil) == .light)
        #expect(CleanupLevel.migrated(cleanupEnabled: true) == .light)
        #expect(CleanupLevel.migrated(cleanupEnabled: false) == .none)
    }

    /// FLU-158: Moyen and Élevé are gone; a stored one reads as Léger, never as nothing.
    @Test func removedLevelsReadAsLight() {
        #expect(CleanupLevel.allCases == [.none, .light])
        #expect(CleanupLevel.stored("medium") == .light)
        #expect(CleanupLevel.stored("high") == .light)
        #expect(CleanupLevel.stored("light") == .light)
        #expect(CleanupLevel.stored("none") == CleanupLevel.none)
        #expect(CleanupLevel.stored("") == nil)
        #expect(CleanupLevel.stored(nil) == nil)
    }
}

struct LanguageTests {
    @Test func aChosenLanguageIsTakenAtItsWord() {
        #expect(DictationLanguage.detect("the meeting is tomorrow", selected: .french, fallback: .english) == .french)
    }

    @Test func frenchAndEnglishAreToldApartOnOneSentence() {
        #expect(DictationLanguage.detect("je pense que c'est bien pour demain", selected: .auto, fallback: .english) == .french)
        #expect(DictationLanguage.detect("I think that it is fine for tomorrow", selected: .auto, fallback: .french) == .english)
    }

    @Test func otherLanguagesGoToTheRecognizer() {
        let german = "Ich glaube, dass wir das Treffen morgen früh im Büro machen sollten, weil alle dort sind."
        #expect(DictationLanguage.detect(german, selected: .auto, fallback: .english) == .german)
    }

    @Test func tooLittleToGoOnFallsBack() {
        #expect(DictationLanguage.detect("OK", selected: .auto, fallback: .french) == .french)
        #expect(DictationLanguage.detect("OK", selected: .auto, fallback: .auto) == .english)
    }

    @Test func appleLocalePrefersTheUsersRegion() {
        let belgian = Locale(identifier: "fr_BE")
        #expect(DictationLanguage.french.appleLocaleIdentifier(current: belgian) == "fr_BE")
        #expect(DictationLanguage.english.appleLocaleIdentifier(current: belgian) == "en-US")
        #expect(DictationLanguage.auto.appleLocaleIdentifier(current: belgian) == "fr_BE")
        #expect(DictationLanguage(locale: belgian) == .french)
    }

    @Test func everyParakeetLanguageIsListed() {
        #expect(DictationLanguage.spoken.count == 25)
    }
}

struct EnglishRuleTests {
    private func clean(_ text: String) -> String { RuleCleanup.apply(text, language: .english) }

    @Test func fillersSpacingCapitalsAndFullStop() {
        #expect(clean("um so I think, uh, we should go") == "So I think, we should go.")
    }

    @Test func spokenLineBreaksLeaveNoStraySpaces() {
        #expect(clean("first point new line second point") == "First point\nSecond point.")
        #expect(clean("hello new paragraph next topic") == "Hello\n\nNext topic.")
    }

    @Test func parenthesesHugTheirContents() {
        #expect(clean("the budget open paren draft close paren is ready") == "The budget (draft) is ready.")
    }

    @Test func frenchFillersAreNotEnglishOnes() {
        // "ben" in English text is a name and stays.
        #expect(clean("ask ben about it") == "Ask ben about it.")
    }
}

struct FrenchRuleTests {
    private func clean(_ text: String) -> String { RuleCleanup.apply(text, language: .french) }

    @Test func hesitationsGo() {
        #expect(clean("euh je pense que, euh, c'est bon") == "Je pense que, c'est bon.")
        #expect(clean("bah oui on peut") == "Oui on peut.")
        #expect(clean("ben, je sais pas") == "Je sais pas.")
    }

    @Test func benTheNameStays() {
        #expect(clean("Ben, tu viens demain") == "Ben, tu viens demain.")
        #expect(clean("j'ai vu Ben hier") == "J'ai vu Ben hier.")
    }

    @Test func genreOnlyWhenItIsAFiller() {
        #expect(clean("c'est, genre, super loin") == "C'est, super loin.")
        #expect(clean("c'est un genre de musique") == "C'est un genre de musique.")
    }

    @Test func duCoupOnlyWhenItIsAFiller() {
        #expect(clean("on part, du coup, à huit heures") == "On part, à huit heures.")
        #expect(clean("on y va du coup") == "On y va.")
        #expect(clean("du coup on y va") == "Du coup on y va.")
    }

    @Test func voilaIsLeftAlone() {
        #expect(clean("voilà le dossier") == "Voilà le dossier.")
    }

    @Test func spokenPunctuation() {
        #expect(clean("tu viens demain point d'interrogation") == "Tu viens demain\(nbsp)?")
        #expect(clean("bonjour virgule ça va") == "Bonjour, ça va.")
        #expect(clean("trois choses deux points le pain virgule le lait") == "Trois choses\(nbsp): le pain, le lait.")
        #expect(clean("c'est fini point") == "C'est fini.")
        #expect(clean("première ligne à la ligne deuxième ligne") == "Première ligne\nDeuxième ligne.")
        #expect(clean("intro nouveau paragraphe suite") == "Intro\n\nSuite.")
        #expect(clean("le budget ouvrez la parenthèse provisoire fermez la parenthèse est prêt")
            == "Le budget (provisoire) est prêt.")
        #expect(clean("il a dit ouvrez les guillemets oui fermez les guillemets")
            == "Il a dit «\(nbsp)oui\(nbsp)».")
    }

    @Test func wordsThatOnlySoundLikeCommands() {
        // A noun, a score, a decimal comma, a line in a document.
        #expect(clean("c'est le point important") == "C'est le point important.")
        #expect(clean("à ce point") == "À ce point.")
        #expect(clean("on a marqué deux points") == "On a marqué deux points.")
        #expect(clean("il mesure 3 virgule 5 mètres") == "Il mesure 3,5 mètres.")
        #expect(clean("regarde la virgule") == "Regarde la virgule.")
        #expect(clean("l'erreur est à la ligne 12") == "L'erreur est à la ligne 12.")
    }
}

struct FrenchTypographyTests {
    @Test func spacesBeforeHighPunctuation() {
        #expect(FrenchTypography.apply(to: "Bonjour ! Ça va? Oui : très bien; merci.")
            == "Bonjour\(nbsp)! Ça va\(nbsp)? Oui\(nbsp): très bien\(nbsp); merci.")
    }

    @Test func guillemets() {
        #expect(FrenchTypography.apply(to: "Il a dit «oui» puis « non »") == "Il a dit «\(nbsp)oui\(nbsp)» puis «\(nbsp)non\(nbsp)»")
    }

    @Test func isIdempotent() {
        let once = FrenchTypography.apply(to: "Quoi ?! « Vraiment » : oui !")
        #expect(FrenchTypography.apply(to: once) == once)
        #expect(once == "Quoi\(nbsp)?! «\(nbsp)Vraiment\(nbsp)»\(nbsp): oui\(nbsp)!")
    }

    @Test func leavesTimesAddressesAndSmileysAlone() {
        #expect(FrenchTypography.apply(to: "Rendez-vous à 14:30") == "Rendez-vous à 14:30")
        #expect(FrenchTypography.apply(to: "Voir https://exemple.fr/page?id=2") == "Voir https://exemple.fr/page?id=2")
        #expect(FrenchTypography.apply(to: "Écris à jean@exemple.fr") == "Écris à jean@exemple.fr")
        #expect(FrenchTypography.apply(to: "Super :)") == "Super :)")
    }
}
