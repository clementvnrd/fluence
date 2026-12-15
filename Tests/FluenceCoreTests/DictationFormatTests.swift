import Testing

@testable import FluenceCore

/// Léger formats what was said (FLU-158, LOT F; Clément: numbers « en toutes lettres là où c'est pas bon »,
/// « slash » typed as a word, questions without « ? »). Sentences as Parakeet writes them; the traps live in
/// `DoNoHarmTests.french` / `.english`.
struct DictationFormatTests {
    static func light(_ text: String, _ language: DictationLanguage = .french) -> String {
        DoNoHarmTests.words(DoNoHarmTests.light(text, language))
    }

    /// Numbers from 10 up as digits; 2–9 before a unit or a tech count noun, after « version », « page »,
    /// « numéro »…, and in decimals, versions, percentages, times and phone numbers.
    @Test(arguments: [
        ("J'ai ouvert trois PR ce matin.", "J'ai ouvert 3 PR ce matin."),
        ("Il reste deux bugs sur la page de login.", "Il reste 2 bugs sur la page de login."),
        ("On a cinq tests qui échouent en CI.", "On a 5 tests qui échouent en CI."),
        ("La machine a huit cœurs et seize Go de RAM.", "La machine a 8 cœurs et 16 Go de RAM."),
        ("Il y a vingt-trois issues ouvertes sur le repo.", "Il y a 23 issues ouvertes sur le repo."),
        ("Le build prend quarante-cinq secondes.", "Le build prend 45 secondes."),
        ("La requête prend deux cents ms.", "La requête prend 200 ms."),
        ("On se voit à quinze heures trente.", "On se voit à 15 h 30."),
        ("Le daily est à neuf heures.", "Le daily est à 9 heures."),
        ("La release est prévue le quinze mars.", "La release est prévue le 15 mars."),
        ("On livre le deux avril.", "On livre le 2 avril."),
        ("Le contrat a été signé en deux mille vingt-quatre.", "Le contrat a été signé en 2024."),
        ("Je reviens dans vingt minutes.", "Je reviens dans 20 minutes."),
        ("L'abonnement coûte vingt euros par mois.", "L'abonnement coûte 20 € par mois."),
        ("Le devis est de mille deux cents euros.", "Le devis est de 1 200 €."),
        ("On passe à la version zéro point quatre.", "On passe à la version 0.4."),
        ("Il faut Swift six pour compiler.", "Il faut Swift 6 pour compiler."),
        ("On reste sur Python trois point douze.", "On reste sur Python 3.12."),
        ("Fluence zéro point quatre point un est sortie.", "Fluence 0.4.1 est sortie."),
        ("Le taux d'erreur est de cinq pour cent.", "Le taux d'erreur est de 5 %."),
        ("La latence est passée à zéro virgule huit seconde.", "La latence est passée à 0,8 seconde."),
        ("C'est l'étape trois du tuto.", "C'est l'étape 3 du tuto."),
        ("Le batch traite dix mille lignes.", "Le batch traite 10 000 lignes."),
        ("Mon numéro c'est le zéro six douze trente-quatre cinquante-six soixante-dix-huit.", "Mon numéro c'est le 06 12 34 56 78."),
        // A self-correction first, then the number (FLU-158 LOT E): « 4 bugs ».
        ("On a trois bugs, en fait quatre.", "On a 4 bugs."),
        // A digit opening a sentence leaves the next word's case alone (it was « 10 Ans »).
        ("Dix ans plus tard, on a migré.", "10 ans plus tard, on a migré."),
        // « un point » is « a point », not 1.20.
        ("Il a marqué un point vingt minutes avant la fin.", "Il a marqué un point 20 minutes avant la fin."),
    ])
    func numbersAsDigits(_ said: String, _ typed: String) {
        #expect(Self.light(said) == typed)
    }

    /// Spoken symbols, only where the words around them make it a symbol.
    @Test(arguments: [
        ("Il faut séparer client slash serveur.", "Il faut séparer client/serveur."),
        ("Lance la commande slash review.", "Lance la commande /review."),
        ("Tape slash compact pour résumer.", "Tape /compact pour résumer."),
        ("slash compact", "/compact."),
        ("Le fichier est dans src slash components.", "Le fichier est dans src/components."),
        ("Coche la case et slash ou.", "Coche la case et/ou."),
        ("Ouvre docs slash archive slash deux mille vingt-cinq.", "Ouvre docs/archive/2025."),
        ("Utilise front barre oblique back.", "Utilise front/back."),
        ("La variable s'appelle user underscore id.", "La variable s'appelle user_id."),
        ("La constante max tiret du bas retries vaut trois.", "La constante max_retries vaut trois."),
        ("Crée la branche feat tiret login.", "Crée la branche feat-login."),
        ("Écris à jean arobase exemple point com.", "Écris à jean@exemple.com."),
        ("Mentionne arobase claude dans la PR.", "Mentionne @claude dans la PR."),
        ("Ouvre index point ts.", "Ouvre index.ts."),
        ("Le bug est dans main point swift.", "Le bug est dans main.swift."),
        ("Ferme l'issue dièse quarante-deux.", "Ferme l'issue #42."),
        ("Ajoute hashtag release au message.", "Ajoute #release au message."),
    ])
    func spokenSymbols(_ said: String, _ typed: String) {
        #expect(Self.light(said) == typed)
    }

    @Test func spokenSymbolsInEnglish() {
        #expect(Self.light("Rename it to user underscore id.", .english) == "Rename it to user_id.")
        #expect(Self.light("Open index dot ts in the editor.", .english) == "Open index.ts in the editor.")
    }

    /// A direct question ends with « ? »: « est-ce que », an inversion, a question word opening the sentence or
    /// closing it, a question tag; English too. Per sentence.
    @Test(arguments: [
        ("Est-ce que tu peux relire ma PR.", "Est-ce que tu peux relire ma PR ?"),
        ("Du coup est-ce que tu as testé en local.", "Du coup est-ce que tu as testé en local ?"),
        ("Peux-tu regarder les logs.", "Peux-tu regarder les logs ?"),
        ("Y a-t-il un souci avec le serveur.", "Y a-t-il un souci avec le serveur ?"),
        ("Pouvez-vous m'envoyer le devis.", "Pouvez-vous m'envoyer le devis ?"),
        ("Pourquoi le test échoue en CI.", "Pourquoi le test échoue en CI ?"),
        ("Comment tu as fait pour corriger ça.", "Comment tu as fait pour corriger ça ?"),
        ("Quand est-ce qu'on déploie.", "Quand est-ce qu'on déploie ?"),
        ("Où est le lien de la maquette.", "Où est le lien de la maquette ?"),
        ("Quel est le problème avec la PR.", "Quel est le problème avec la PR ?"),
        ("Quelle version tu utilises.", "Quelle version tu utilises ?"),
        ("Qui s'occupe de la review.", "Qui s'occupe de la review ?"),
        ("Qu'est-ce que tu en penses.", "Qu'est-ce que tu en penses ?"),
        ("À quelle heure on se voit.", "À quelle heure on se voit ?"),
        ("C'est quoi le souci.", "C'est quoi le souci ?"),
        ("Tu pars quand.", "Tu pars quand ?"),
        ("On garde cette approche, non.", "On garde cette approche, non ?"),
        ("C'est mieux comme ça, tu crois.", "C'est mieux comme ça, tu crois ?"),
        ("On fait comme ça, d'accord.", "On fait comme ça, d'accord ?"),
        ("J'ai poussé le fix. Est-ce que tu peux relancer la CI. Merci.", "J'ai poussé le fix. Est-ce que tu peux relancer la CI ? Merci."),
        ("est-ce que tu viens", "Est-ce que tu viens ?"),
    ])
    func directQuestions(_ said: String, _ typed: String) {
        #expect(Self.light(said) == typed)
    }

    @Test(arguments: [
        "Can you review my PR.",
        "Do you have five minutes.",
        "What do you think about this approach.",
        "Is it ready for production.",
        "How long does the build take.",
        "Why is the test failing.",
    ])
    func englishQuestions(_ said: String) {
        #expect(Self.light(said, .english) == String(said.dropLast()) + "?")
    }
}
