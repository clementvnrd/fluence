import Testing

@testable import FluenceCore

/// Everyday sentences that cleanup at level Light must type exactly as they were said
/// (FLU-27). Light is the default level; a rule that changes one of these deletes or rewrites
/// words the user really said, which costs more than any filler it removes.
///
/// The chain is the one `DictationPipeline` runs for Light, outside developer tools.
/// Sentences are written already capitalised and punctuated, so a correct chain returns them
/// unchanged. Every rule added to Light extends this list first.
struct DoNoHarmTests {
    static func light(_ text: String, _ language: DictationLanguage) -> String {
        SpeechRepairs.after(LightCleanup.apply(text, language: language), language: language, developer: false)
    }

    /// French typography puts a no-break space before « ? ! : ; »; it is not a change of words.
    static func words(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    static let french = [
        // « en fait », « je voulais dire », « ou plutôt » used as ordinary French (F1).
        "Je pensais que c'était facile, en fait c'est compliqué.",
        "Coucou je voulais dire que je serai en retard.",
        "C'est simple, en fait il suffit de redémarrer.",
        "Il est parti tôt, en fait il était malade.",
        "Ce que je voulais dire, c'est que le budget est serré.",
        "Je préfère le thé, ou plutôt le café le matin.",
        // A short word before a longer one that starts the same way (F2).
        "On va valider le devis demain.",
        "Celui qui quitte la réunion ferme la porte.",
        "Je jette un œil ce soir.",
        "Il illustre bien le problème.",
        "Il faut que quelque chose change.",
        "Mon monde tourne autour de ce projet.",
        "Son sondage a eu beaucoup de réponses.",
        "Je ne suis pas passé au bureau aujourd'hui.",
        "Tu tues le suspense avec ce titre.",
        // Repeats that are meant.
        "Nous nous sommes vus hier.",
        "Vous vous trompez de salle.",
        "C'est très très bien.",
        // Ordinary work sentences.
        "Le client attend une réponse avant vendredi.",
        "On se retrouve chez Paul après le travail.",
        "Merci pour ton retour sur la maquette.",
        "J'ai relu le contrat et tout me semble correct.",
        "La branche principale compile sans erreur.",
        "Le projet avance bien malgré les délais.",
        "Elle a validé la proposition ce matin.",
        "Il y a un souci avec la facture de mars.",
        "Je vais voir avec l'équipe et je reviens vers toi.",
        "Ça marche, on fait comme ça.",
        "Pas de problème, je m'en occupe.",
        "On a fini la démo, il reste les tests.",
        "Je suis en route, j'arrive dans un quart d'heure.",
        "Peux-tu m'envoyer le fichier avant midi ?",
        // Punctuation words used as nouns (FLU-30, F4): only a command at a clause end.
        "Il y a un point d'interrogation sur le budget.",
        "Gros point d'interrogation sur le budget.",
        "J'ai deux points à voir avec toi.",
        "Il reste deux points importants.",
        "Excellent point.",
        "C'est le point final du projet.",
        "Mets des points de suspension à la fin.",
        "Il manque un point-virgule à la ligne 4.",
        // An ordinal inside a set phrase is not a list (F10).
        "En premier lieu, je voudrais remercier l'équipe.",
        "En deuxième lieu, il faut revoir le budget.",
        // Emphatic repeats (F12).
        "Oui, oui, oui, oui, oui, d'accord.",
        // Cancel words inside a sentence are speech, not « scratch that » (FLU-87).
        "Si le fichier est trop vieux supprime ça et on recommence demain.",
        "Pour la réunion de jeudi annule ça s'il te plaît.",
        "Le client a dit efface ça de la présentation.",
        "Si le vol est retardé, annule tout le reste du voyage.",
        "Quand la réunion est finie, efface ça du tableau.",
        "Bonjour efface tout, salut.",
        // Emphatic doubles said every day (FLU-90).
        "Si si, c'est vrai.",
        "Oh là là, quelle journée.",
        "Vite vite, on va rater le train.",
        "Allez allez, on y va.",
        "Bon bon, on verra demain.",
        "Bien bien, merci pour tout.",
        "Encore encore, c'est trop bien.",
        // A real short word before a longer one is not a stutter (FLU-90).
        "Je relis le mail mailing avant l'envoi.",
        "Le dossier data dataset est vide.",
        // …nor at its end after a pause: an instruction, not a cancel (FLU-124).
        "Si le déploiement plante, annule tout.",
        "Ce paragraphe ne sert à rien, supprime ça.",
        "Le vieux script, efface tout et repars de zéro.",
        "Pour le compte de test, efface ça.",
        "Pour la réunion, annule ça.",
        "Le budget est validé, annule ça.",
        "Envoie-le à Paul. Efface tout.",
        // Line-break words used as nouns, or with nothing after them (FLU-124).
        "Il faut ajouter une nouvelle ligne dans le tableau des coûts.",
        "Je vais écrire un nouveau paragraphe sur la sécurité.",
        "Mets chaque item à la ligne.",
        "Chaque nouvelle ligne compte.",
        "Ajoute une nouvelle ligne.",
        // A number or a name that the sentence goes on from, and a question, are not
        // self-corrections (FLU-124).
        "J'ai vu Paul, en fait Marie l'a vu aussi.",
        "Il y en a trois, en fait deux sont cassés.",
        "On passe par Slack ou plutôt Teams pour le client ?",
        "C'était simple, en fait c'est un bug du cache.",
        // « deux points » closing a clause is a count (FLU-124).
        "Pendant la réunion on a soulevé deux points.",
        "La distance entre deux points, c'est une droite.",
        // « en premier » after a comma is not a list item (FLU-124).
        "Ce qu'il faut corriger, en premier, c'est le login.",
        // Short tech words before a longer one, and « en en » (FLU-124).
        "La branche main maintenant est à jour.",
        "La doc Docker est obsolète.",
        "Le type TypeScript de la fonction est faux.",
        "Ce cas casse tout le parsing.",
        "Je l'ai fait à la main maintenant ça passe.",
        "Il s'en est sorti en en parlant à son chef.",
        // « delete that » in French is franglais, not a command (FLU-124).
        "Il faut delete that file avant le merge.",
        // A real word before a longer one that starts with it, and doubles that are meant
        // (FLU-137, A6-2).
        "Ajoute du sel selon le goût.",
        "La fac facture les frais d'inscription.",
        "Il a un ami amical.",
        "On a vu la mer merveilleuse.",
        "C'est un gros grossiste.",
        "Je vais faire faire un devis.",
        "On part en vacances à Bora Bora.",
        // Spoken-punctuation words in ordinary sentences (FLU-137, A6-6).
        "Bref je ferme la parenthèse et on revient au budget.",
        "J'ai noté deux points le budget et le planning.",
        "Il faut aller à la ligne après chaque item.",
        "Numéro 10 de l'équipe est blessé.",
        // Names holding a cue word, abbreviations, words starting like a bullet (A6-7, A6-16).
        "J'adore la série Bref.",
        "On a dîné au restaurant Bon Accueil.",
        "Des pommes, des poires, etc. et du pain.",
        "Le Puceron mange tout. Pucerons partout.",
        // Code tokens keep their colons: a no-break space breaks them (A6-5).
        "Le serveur tourne sur localhost:3000.",
        "Utilise std::vector.",
        "Lance npm run build:prod ce soir.",
        "Ouvre main.swift:120.",
        "Le ticket JIRA:42 est fermé.",
        "Tape :wq pour sortir.",
        "Tu viens ? Super;)",
        // The self-correction cues in their ordinary use (FLU-158): « enfin », « non »,
        // « pardon », « ah non », « je veux dire » correct nothing here.
        "Enfin bref, on en reparle demain.",
        "C'est fini, enfin bref, on avance.",
        "Je sais pas, enfin, je pense que c'est trop tôt.",
        "Enfin, je pense que ça peut marcher.",
        "On a fini, enfin !",
        "Le film était bien, enfin le début.",
        "Je l'ai mis dans le tiroir, enfin je crois.",
        "C'est pour Paul, en fait pour son anniversaire.",
        "Non mais sérieux, c'est pas possible.",
        "Il a encore oublié, non mais sérieux.",
        "Je dis non, c'est trop tard.",
        "C'est non, c'est mardi.",
        "Tu viens, non ?",
        "Il fait beau, non, tu trouves pas ?",
        "Je suis d'accord, non, pas du tout.",
        "Pardon de te déranger, tu as deux minutes ?",
        "Je reviens de Paris, pardon de te déranger.",
        "Il y en a trois, pardon, je recompte.",
        "Ah non, ça c'est pas possible.",
        "On part lundi, ah non ça c'est pas possible.",
        "Je veux dire quelque chose avant la réunion.",
        "Attends, je veux dire quelque chose.",
        // Commas that are no restart: a list, an aside, an emphatic pronoun (FLU-158).
        "Je viens, je vois, je repars.",
        "Je pense à, je ne sais pas, plein de choses.",
        "Je vais voir avec, je pense, Marc.",
        "Nous, nous sommes prêts.",
        "Allez, allez, on y va.",
        // Numbers that stay words (FLU-158 LOT F): articles, idioms, « les deux », ordinals, 2–9 with no unit.
        "J'ai un bug sur la page d'accueil.",
        "Il faut le faire une fois pour toutes.",
        "Les deux options me vont.",
        "Il faut merger les deux branches avant ce soir.",
        "Mille fois merci pour ton aide.",
        "Je dois régler deux-trois trucs avant.",
        "En un mot, c'est réglé.",
        "Je te l'ai dit cent fois.",
        "On repart de zéro sur ce module.",
        "Il est arrivé premier au hackathon.",
        "C'est la deuxième fois que ça plante.",
        "Je me suis mis en quatre pour ce projet.",
        "On en parle entre quatre yeux.",
        "J'ai vu trente-six chandelles.",
        "Tu as deux minutes pour un call.",
        "On fait ça en deux temps trois mouvements.",
        "Un ordinateur neuf, c'est cher.",
        "C'est l'un des deux.",
        "Ils ont fait les cent pas devant la salle.",
        "On se voit dans huit jours.",
        "J'ai relu la PR trois fois.",
        "On a deux plus un serveur de secours.",
        "La guerre de Trente Ans a duré longtemps.",
        "On a perdu à un point, 21 à 20.",
        "Ça coûte environ un cent de dollar.",
        // Symbol words used as words.
        "Le slash est mal placé dans l'URL.",
        "Il manque un slash à la fin.",
        "J'ai fait le point avec Paul ce matin.",
        "C'est un point important pour le client.",
        "On fait un point demain.",
        "De mon point de vue, c'est bon.",
        "Mets un tiret entre les deux mots.",
        "Le tiret du bas est mal rendu.",
        "Il a mis le hashtag partout.",
        "C'est entre guillemets une erreur.",
        "L'arobase ne passe pas dans le formulaire.",
        "Le mot underscore est souvent mal prononcé.",
        "C'est mon point fort.",
        "Joue un do dièse.",
        "On a marqué un point net.",
        // Not direct questions: indirect, exclamations, a conjunction, intonation only (can't be known).
        "Tu as vu le message.",
        "Je me demande pourquoi il est parti.",
        "Dis-moi comment tu fais.",
        "Je sais pas quand.",
        "Je ne sais pas où il a mis le fichier.",
        "Qu'est-ce que c'est beau.",
        "Qu'est-ce qu'il fait chaud.",
        "Quand tu arrives, appelle-moi.",
        "Quand le build passe, on merge.",
        "Comment dire, c'est compliqué.",
        "Quelle galère.",
        "Quel dommage qu'il soit parti.",
        "Où que tu sois, ça marchera.",
        "Qui vivra verra.",
        "Quoi qu'il arrive, on livre vendredi.",
        "C'est fait, quoi.",
        "Ça marche, ok.",
        "Je m'en occupe, d'accord.",
        "Dépêchez-vous, la réunion commence.",
        "Rendez-vous demain devant la salle.",
        "Peut-être qu'il viendra demain.",
        "« C'est prêt », dit-il.",
        "Toujours est-il que le projet avance.",
        "Je ne sais pas quoi faire.",
        "C'est pas facile, tu vois.",
        "Je pense que tu as raison, non pas que ce soit simple.",
        "Des fruits, des noix, etc. qui sont offerts.",
    ]

    /// French typed into a terminal or an editor: Clement's prompts to Claude Code (FLU-30, F6).
    /// Code formatting must leave prose alone, full stop included.
    static let frenchInDeveloperTools = [
        "Le résultat est différent de ce qu'on attendait.",
        "Appuie sur la flèche droite pour avancer.",
        "Je le colle dans le terminal et je relance.",
        "Il y a un point d'interrogation sur le budget.",
    ]

    static let english = [
        "It was hard, actually it was impossible.",
        "Please make that change today.",
        "So I meant to say thanks for the help.",
        "We need to be better at testing.",
        "Let's go over the plan before the meeting.",
        "I think we can ship it on Friday.",
        "The team will review it tomorrow morning.",
        "She will see the doctor on Monday.",
        "Thanks for the quick reply.",
        "This is the best option we have.",
        "We met at the station and walked home.",
        // Doubles that are meant, and command words inside sentences (FLU-137).
        "I know that that is true.",
        "He had had enough.",
        "We launched a new line of products.",
        "Number one priority is security.",
        "Use a tool, e.g. a hammer.",
        "I love Bon Jovi.",
        // Not questions (FLU-158 LOT F).
        "Do it now.",
        "When I get home I will call you.",
        "What a mess.",
        "Tell me why it failed.",
        "Comment this line out.",
    ]

    @Test(arguments: french)
    func frenchStaysAsSaid(_ sentence: String) {
        let typed = Self.words(Self.light(sentence, .french))
        #expect(typed == sentence, "typed: \(typed)")
    }

    @Test(arguments: english)
    func englishStaysAsSaid(_ sentence: String) {
        let typed = Self.light(sentence, .english)
        #expect(typed == sentence, "typed: \(typed)")
    }

    /// The repairs Light exists for still happen.
    @Test(arguments: [
        ("rendez-vous mardi, en fait mercredi", DictationLanguage.french, "Rendez-vous mercredi."),
        ("envoie-le à Paul, en fait Marie", .french, "Envoie-le à Marie."),
        ("on se voit le 12, en fait 14", .french, "On se voit le 14."),
        // French typography writes the amount as « 400 € » (FLU-30, F13).
        ("le budget est de 300 non attends 400 euros", .french, "Le budget est de 400 €."),
        ("un pro problème", .french, "Un problème."),
        // A real word cut off with a hyphen is still a stutter (FLU-90).
        ("le mail- mailing", .french, "Le mailing."),
        ("c'est c'est bien", .french, "C'est bien."),
        // A French cancel is a command only as the whole dictation (FLU-87, FLU-124): the
        // dictation is dropped.
        ("annule ça", .french, ""),
        ("Annule tout.", .french, ""),
        ("euh, efface ça", .french, ""),
        ("Supprime ça !", .french, ""),
        ("send it to Paul scratch that send it to Marie", .english, "Send it to Marie."),
        ("meet on Tuesday, actually Wednesday", .english, "Meet on Wednesday."),
        ("let's meet at three no wait four", .english, "Let's meet at four."),
        ("send it in May, actually June", .english, "Send it in June."),
        ("le call est à 15h, en fait 16h", .french, "Le call est à 16 h."),
        ("ça coûte 20 je voulais dire 30 euros par mois", .french, "Ça coûte 30 € par mois."),
        ("scratch that", .french, ""),
        // Real stutters still go (FLU-137): a repeat, a fragment, a cut-off word.
        ("je je pense", .french, "Je pense."),
        ("le le budget", .french, "Le budget."),
        ("c- c'est prêt", .french, "C'est prêt."),
        ("dél délétère", .french, "Délétère."),
        // A list of two numbered items, and a cue opening a sentence with its comma.
        ("number one buy milk. number two call mom", .english, "1. Buy milk.\n2. Call mom."),
        ("c'est fini Bref, on verra", .french, "C'est fini. Bref, on verra."),
    ])
    func intendedRepairsStillHappen(_ said: String, _ language: DictationLanguage, _ typed: String) {
        #expect(Self.words(Self.light(said, language)) == typed)
    }

    /// Wispr-style self-corrections and restarts (FLU-158, Clement: « lundi 14 h ah non en fait
    /// 13 h 30 » must type « lundi 13 h 30 »), as Parakeet writes them, its commas included.
    @Test(arguments: [
        ("vas-y let's go lundi 14 h ah non en fait 13 h 30", "Vas-y let's go lundi 13 h 30."),
        ("on se retrouve à 14h ah non en fait 13h30 devant la salle", "On se retrouve à 13 h 30 devant la salle."),
        ("le rendez-vous est jeudi, enfin non, vendredi matin", "Le rendez-vous est vendredi matin."),
        ("il faut prévoir 50, pardon 60 personnes", "Il faut prévoir 60 personnes."),
        ("envoie le devis à Thomas, euh non, à Sophie", "Envoie le devis à Sophie."),
        ("la réunion dure une heure, non, une heure et demie", "La réunion dure une heure et demie."),
        ("on part le 12, non attends, le 15 mars", "On part le 15 mars."),
        ("réserve pour quatre, ou plutôt cinq personnes", "Réserve pour cinq personnes."),
        ("le train part à 8h, je veux dire 9h", "Le train part à 9 h."),
        ("le fichier est dans le dossier projets, enfin dans le dossier archives", "Le fichier est dans le dossier archives."),
        ("mets-le en rouge, non, en bleu", "Mets-le en bleu."),
        ("on a 3 bugs, en fait 4", "On a 4 bugs."),
        ("le budget est de 300 euros, pardon 400", "Le budget est de 400 €."),
        ("appelle-moi demain, ah non, après-demain", "Appelle-moi après-demain."),
        ("on se voit mardi, non, mercredi à 14h", "On se voit mercredi à 14 h."),
        ("envoie ça à Paul, non attends, à Marie", "Envoie ça à Marie."),
        ("le call est à 15h, enfin 16h", "Le call est à 16 h."),
        ("ça coûte 20, je voulais dire, 30 euros par mois", "Ça coûte 30 € par mois."),
        // Restarts.
        ("je vais, je vais lui écrire un mail ce soir", "Je vais lui écrire un mail ce soir."),
        ("est-ce que tu, est-ce que tu peux relire le doc ?", "Est-ce que tu peux relire le doc ?"),
        ("Est-ce que tu... est-ce que tu peux relire le doc ?", "Est-ce que tu peux relire le doc ?"),
        ("il faut, euh, il faut qu'on relance le build", "Il faut qu'on relance le build."),
        ("on a vu que le, le pipeline était cassé", "On a vu que le pipeline était cassé."),
        ("le problème c'est que, enfin le vrai problème c'est le délai", "Le vrai problème c'est le délai."),
        ("on pourrait, non, on doit absolument finir avant vendredi", "On doit absolument finir avant vendredi."),
        ("j'ai parlé à, j'ai écrit à la banque hier", "J'ai écrit à la banque hier."),
    ])
    func selfCorrectionsAndRestarts(_ said: String, _ typed: String) {
        #expect(Self.words(Self.light(said, .french)) == typed)
    }

    // MARK: - FLU-30

    static func developer(_ text: String, _ language: DictationLanguage) -> String {
        SpeechRepairs.after(LightCleanup.apply(text, language: language, developer: true), language: language, developer: true)
    }

    /// No French typography in a terminal or a code editor (FLU-90): a no-break space there
    /// breaks commands and diffs.
    @Test func noFrenchTypographyInDeveloperTools() {
        let typed = Self.developer("La réunion est à 15h30 : on valide ? Ça coûte 2500 euros !", .french)
        #expect(typed == "La réunion est à 15h30: on valide? Ça coûte 2500 euros!")
        #expect(!typed.contains("\u{00A0}"))
    }

    /// The model's fallback is Light itself (F9): the repairs included, not the rules alone.
    @Test func lightIsRepairsThenRules() {
        let said = "un pro problème, en fait c'est c'est réglé"
        #expect(LightCleanup.apply(said, language: .french)
            == RuleCleanup.apply(SpeechRepairs.before(said, language: .french), language: .french))
        #expect(LightCleanup.apply("un pro problème", language: .french) == "Un problème.")
    }

    @Test(arguments: frenchInDeveloperTools)
    func frenchProseInDeveloperToolsStaysAsSaid(_ sentence: String) {
        let typed = Self.words(Self.developer(sentence, .french))
        #expect(typed == sentence, "typed: \(typed)")
    }

    /// Commands still become marks: at a clause end, and a spoken « point » where the engine
    /// already wrote a full stop replaces it (F5: « …devis point. », 4 clips out of 4).
    @Test(arguments: [
        ("Je t'envoie le devis point.", "Je t'envoie le devis."),
        ("Je t'envoie le devis. Point.", "Je t'envoie le devis."),
        ("je t'envoie le devis point", "Je t'envoie le devis."),
        ("on se voit demain point à plus tard", "On se voit demain point à plus tard."),
        ("tu viens demain point d'interrogation", "Tu viens demain ?"),
        ("tu viens demain point d'interrogation. Je pars", "Tu viens demain ? Je pars."),
        ("trois choses deux points le pain virgule le lait", "Trois choses : le pain, le lait."),
        ("voici la liste deux points", "Voici la liste :"),
        ("c'est fini point final", "C'est fini."),
        // As the engine hands them over, without the stop: nouns, not commands (F4).
        ("excellent point", "Excellent point."),
        ("j'ai deux points à voir", "J'ai deux points à voir."),
        ("un point d'interrogation sur le budget", "Un point d'interrogation sur le budget."),
        // Line breaks still happen between two sentences (FLU-124).
        ("salut à la ligne je te renvoie le fichier corrigé", "Salut\nJe te renvoie le fichier corrigé."),
        ("je t'envoie le lien point nouvelle ligne merci", "Je t'envoie le lien.\nMerci."),
        ("merci à la ligne à demain", "Merci\nÀ demain."),
        ("intro nouveau paragraphe la suite", "Intro\n\nLa suite."),
        ("voici les étapes suivantes deux points", "Voici les étapes suivantes :"),
        ("procède comme suit deux points", "Procède comme suit :"),
    ])
    func punctuationCommandsStillWork(_ said: String, _ typed: String) {
        #expect(Self.words(Self.light(said, .french)) == typed)
    }

    /// Code formatting still happens on what looks like a command, or after « code : ».
    @Test(arguments: [
        ("git commit double tiret amend", "Git commit --amend"),
        ("if x différent de null", "If x != null"),
        ("code deux points x différent de null", "x != null"),
        ("code : la flèche droite", "la ->"),
    ])
    func codeFormattingStillWorksOnCommands(_ said: String, _ typed: String) {
        #expect(Self.words(Self.developer(said, .french)) == typed)
    }

    /// French number typography (F13), with no-break spaces.
    @Test(arguments: [
        ("La réunion est à 15h30.", "La réunion est à 15\u{00A0}h\u{00A0}30."),
        ("On se voit à 9h.", "On se voit à 9\u{00A0}h."),
        ("Le devis est de 2500 euros.", "Le devis est de 2\u{00A0}500\u{00A0}€."),
        ("Le devis est de 2500€.", "Le devis est de 2\u{00A0}500\u{00A0}€."),
        ("Ça coûte 1 euro.", "Ça coûte 1\u{00A0}€."),
        ("Ça coûte 3,50 euros.", "Ça coûte 3,50\u{00A0}€."),
        ("Il faut 120000 euros.", "Il faut 120\u{00A0}000\u{00A0}€."),
        ("La marge est de 4,2%.", "La marge est de 4,2\u{00A0}%."),
        // Years, postcodes and ratios are not amounts.
        ("C'était en 2026, à 15h30.", "C'était en 2026, à 15\u{00A0}h\u{00A0}30."),
        ("J'habite au 75011 Paris.", "J'habite au 75011 Paris."),
        ("Le support répond 24h/24.", "Le support répond 24h/24."),
        ("Il est 14:30.", "Il est 14:30."),
    ])
    func frenchNumberTypography(_ said: String, _ typed: String) {
        let once = Self.light(said, .french)
        #expect(once == typed)
        #expect(FrenchTypography.apply(to: once) == once, "idempotent")
    }

    /// A colon or semicolon glued to what follows is part of a token: no space before it, not
    /// even a no-break one (FLU-137, A6-5). Prose colons still get theirs.
    @Test(arguments: [
        ("Le serveur tourne sur localhost:3000.", "Le serveur tourne sur localhost:3000."),
        ("Utilise std::vector.", "Utilise std::vector."),
        ("Lance npm run build:prod ce soir.", "Lance npm run build:prod ce soir."),
        ("Ouvre main.swift:120.", "Ouvre main.swift:120."),
        ("Tape :wq pour sortir.", "Tape :wq pour sortir."),
        ("Super;)", "Super;)"),
        ("Voici la liste: pommes; poires.", "Voici la liste\u{00A0}: pommes\u{00A0}; poires."),
    ])
    func codeTokensKeepTheirColons(_ said: String, _ typed: String) {
        #expect(Self.light(said, .french) == typed)
    }

    /// English is left as it is: the typography is French.
    @Test func englishNumbersAreLeftAlone() {
        #expect(Self.light("It costs 2500 euros at 4.2%.", .english) == "It costs 2500 euros at 4.2%.")
    }

    /// Lists still happen when the ordinal opens an item (F10).
    @Test func spokenListsStillWork() {
        let text = SpeechRepairs.after("Les courses. En premier, du pain. En deuxième, du lait.", language: .french, developer: false)
        #expect(text == "Les courses\n1. Du pain\n2. Du lait.")
    }

    /// The loop guard (F12): emphatic repeats followed by other words are speech; a real loop
    /// is still caught.
    @Test func emphaticRepeatsPassTheLoopGuard() {
        #expect(!TranscriptHealth.isDegenerate("Oui, oui, oui, oui, oui, d'accord."))
        #expect(!TranscriptHealth.isDegenerate("Non non non non non, pas comme ça."))
        #expect(!TranscriptHealth.isDegenerate("Allez, allez, allez, allez, allez, on y va."))
        #expect(TranscriptHealth.isDegenerate("Oui, oui, oui, oui, oui, oui."))
        #expect(TranscriptHealth.isDegenerate(
            Array(repeating: "Node.js", count: 30).joined(separator: ", ") + ". Et la suite."))
    }

    // MARK: - FLU-84

    /// Parakeet hears « à jour » as « à genre » after a form of *mettre* (Clement's history,
    /// 2026-10-26). « mettre à genre » is never French, so the repair is safe.
    @Test(arguments: [
        ("j'ai mis à genre mon app et j'ai merge", "J'ai mis à jour mon app et j'ai merge."),
        ("il faut mettre à genre le dictionnaire", "Il faut mettre à jour le dictionnaire."),
        ("la mise à genre est publiée", "La mise à jour est publiée."),
        ("les mises à genre automatiques", "Les mises à jour automatiques."),
        ("je mets à genre la doc", "Je mets à jour la doc."),
        ("on met à genre les modèles", "On met à jour les modèles."),
        ("vous mettez à genre vos apps", "Vous mettez à jour vos apps."),
        ("il mettra à genre demain", "Il mettra à jour demain."),
        ("tu as remis à genre la liste", "Tu as remis à jour la liste."),
        ("Mise à genre de Fluence", "Mise à jour de Fluence."),
        ("c'est mis a genre", "C'est mis à jour."),
    ])
    func misAGenreBecomesMisAJour(_ said: String, _ typed: String) {
        #expect(LightCleanup.apply(said, language: .french) == typed)
    }

    /// « genre » keeps every meaning it has outside « mettre à genre ».
    @Test(arguments: [
        ("c'est un genre de mise à jour", "C'est un genre de mise à jour."),
        ("ce n'est pas mon genre", "Ce n'est pas mon genre."),
        ("un roman mis à l'honneur, quel genre de livre", "Un roman mis à l'honneur, quel genre de livre."),
        ("le genre musical de la mise en scène", "Le genre musical de la mise en scène."),
        ("elle a mis, genre, trois heures", "Elle a mis, 3 heures."), // a duration in digits (FLU-158 LOT F)
    ])
    func genreOutsideMettreStays(_ said: String, _ typed: String) {
        #expect(LightCleanup.apply(said, language: .french) == typed)
    }

    // MARK: - FLU-122

    /// Parakeet writes « soit » as « seit » before an English word (Clement, 2026-10-29).
    /// « seit » is no French word; « soit » and words holding « seit » stay.
    @Test(arguments: [
        ("seit on clean la base, seit on repart", "Soit on clean la base, soit on repart."),
        ("Seit le build passe", "Soit le build passe."),
        ("soit on le fait, soit non", "Soit on le fait, soit non."),
        ("le mot seitan reste", "Le mot seitan reste."),
    ])
    func seitBecomesSoit(_ said: String, _ typed: String) {
        #expect(LightCleanup.apply(said, language: .french) == typed)
    }
}
