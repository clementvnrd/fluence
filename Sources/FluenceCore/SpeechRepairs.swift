import Foundation

/// Clement's extra rules (his `RuleBasedFormatter`, FLU-11), around FluenceCore's
/// `RuleCleanup` at level Light: spoken cancellations and self-corrections, stutters and
/// repeated words, spoken lists, and — in developer tools — spoken code symbols and no full
/// stop after a one-line command.
///
/// For English and French (and Auto, which mixes them); other languages skip them, since
/// every rule here is written for those two.
public enum SpeechRepairs {
    /// Before `RuleCleanup`: what must happen on the words as spoken.
    public static func before(_ text: String, language: DictationLanguage) -> String {
        guard applies(to: language) else { return text }
        var result = text
        result = backtrack(result, language: language)
        result = deduplicateConsecutiveWords(in: result)
        result = removeStutterPrefixes(in: result)
        result = grammaticalCorrections(result)
        return result
    }

    /// After `RuleCleanup` (or the model): layout and developer formatting.
    ///
    /// - Parameter developer: the text is going into a code editor or a terminal and the
    ///   "Formatage code & terminaux" switch is on.
    ///
    /// Code formatting (symbols, no final stop) applies only to text that looks like a command
    /// — no French function word once the spoken symbols are set aside — or that opens with
    /// the spoken prefix « code : ». French prose typed into a terminal (a prompt to Claude
    /// Code) is prose: « différent de ce qu'on attendait » is not « != » (FLU-30).
    public static func after(_ text: String, language: DictationLanguage, developer: Bool) -> String {
        guard applies(to: language) else { return text }
        if developer, let code = afterCodePrefix(text) {
            return suppressTrailingPeriod(developerSymbols(code))
        }
        let formatsCode = developer && looksLikeCommand(text)
        var result = text
        if formatsCode { result = developerSymbols(result) }
        let listed = smartLists(result)
        if listed != result {
            result = RuleCleanup.capitalizeSentences(RuleCleanup.collapseWhitespace(listed))
        }
        result = conversationalTransitions(result)
        if formatsCode { result = suppressTrailingPeriod(result) }
        return result
    }

    static func applies(to language: DictationLanguage) -> Bool {
        language == .english || language == .french || language == .auto
    }

    // MARK: - Cancellations and self-corrections

    /// "… scratch that, …" keeps only what follows, in English; "Tuesday, actually Wednesday"
    /// keeps the revised word.
    ///
    /// The French cancels are ordinary French (« supprime ça et on recommence demain », « Si le
    /// déploiement plante, annule tout. »), and deleting the dictation around them lost it
    /// (FLU-87, FLU-124). They are a command only as the whole dictation, a filler and marks
    /// aside: the dictation is dropped.
    static func backtrack(_ text: String, language: DictationLanguage) -> String {
        if text.range(
            of: #"(?i)^[\s,.;:!?…]*(?:(?:euh|heu|hum)[\s,.]+)?(?:efface tout|efface ça|annule tout|annule ça|supprime ça|scratch that|delete that)[\s.!…]*$"#,
            options: .regularExpression
        ) != nil {
            return ""
        }
        var result = text
        // « Il faut delete that file » is franglais, not a command (FLU-124).
        if language == .english, let scratch = result.range(
            of: #"(?i)\b(?:scratch that|delete that)\b"#,
            options: [.regularExpression, .backwards]
        ) {
            result = String(result[scratch.upperBound...])
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:")))
        }
        return restarts(selfCorrections(result))
    }

    /// How much a self-correction cue proves on its own.
    enum Cue {
        /// Ordinary words most of the time: « en fait », « enfin », "actually".
        case weak
        /// « ou plutôt »: as weak, but a corrected amount may go on (« quatre, ou plutôt cinq personnes »).
        case rather
        /// Said to correct: « ah non », « pardon », « non attends », « je veux dire », « , non, ».
        case strong

        init(_ cue: String) {
            switch cue {
            case "en fait", "enfin", "actually": self = .weak
            case "ou plutôt", "or actually": self = .rather
            default: self = .strong
            }
        }
    }

    private static let cues = try? NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}0-9_'’-])(?:ah non en fait|non en fait|ah non|euh non|enfin non|non pardon|non attends?|je veux dire|je voulais dire|ou plutôt|en fait|enfin|pardon|non|no wait|make that|i meant|or actually|actually)(?![\p{L}0-9_'’-])"#
    )

    /// The pause a restart leaves: a comma or an ellipsis, maybe with a filler.
    private static let pause = try? NSRegularExpression(
        pattern: #"(?i)\s*(?:,|\.\.\.|…)\s*(?:(?:euh|heu|hum)\s*,?\s*)?"#
    )

    /// « mardi, en fait mercredi » → « mercredi », « 14h ah non en fait 13h30 » → « 13h30 »,
    /// « à Thomas, euh non, à Sophie » → « à Sophie ». The cues are ordinary French and English
    /// the rest of the time (« c'était facile, en fait c'est compliqué », « enfin bref »,
    /// « pardon de te déranger »), and replacing what came before them there deleted what was
    /// said (FLU-27, FLU-124): the correction must be the same kind of word, or open with the
    /// words of what it replaces (FLU-158).
    static func selfCorrections(_ text: String) -> String {
        guard let cues else { return text }
        var result = text
        var passes = 0
        scan: while passes < 8 {
            passes += 1
            for match in cues.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                let said = result[range].lowercased()
                let cue = Cue(said)
                var head = result[..<range.lowerBound]
                while head.last?.isWhitespace == true { head = head.dropLast() }
                let commaBefore = head.last == ","
                var tail = result[range.upperBound...].drop(while: \.isWhitespace)
                let commaAfter = tail.first == ","
                if commaAfter { tail = tail.dropFirst().drop(while: \.isWhitespace) }
                // Ordinary words need the engine's pause before them, « non » one on each side.
                if cue == .weak || said == "non" || said == "pardon", !commaBefore { continue }
                if said == "non", !commaAfter { continue }
                // « pardon de te déranger », « pardon pour le retard ».
                if said == "pardon", let next = words(in: tail).first.map(key),
                   ["de", "pour", "si"].contains(next) || next.hasPrefix("d'") { continue }
                // A question asks, it does not correct: « Slack ou plutôt Teams pour le client ? »
                if tail.first(where: { ".!?\n".contains($0) }) == "?" { continue }
                if let repaired = repair(result, head: head.dropLast(commaBefore ? 1 : 0), tail: tail, cue: cue) {
                    result = repaired
                    continue scan
                }
            }
            break
        }
        return result
    }

    /// « Je vais, je vais lui écrire » → « je vais lui écrire », « J'ai parlé à, j'ai écrit à la
    /// banque » → « j'ai écrit à la banque »: a clause cut off at a pause and said again. Only
    /// its end said again, or a clause cut off on a word no clause ends on: « je viens, je
    /// vois » and an aside (« je pense à, je ne sais pas, plein de choses ») are speech.
    static func restarts(_ text: String) -> String {
        guard let pause else { return text }
        var result = text
        var passes = 0
        scan: while passes < 8 {
            passes += 1
            for match in pause.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
                guard let range = Range(match.range, in: result),
                      let repaired = repair(result, head: result[..<range.lowerBound], tail: result[range.upperBound...], cue: nil)
                else { continue }
                result = repaired
                continue scan
            }
            break
        }
        return result
    }

    /// `text` with the end of `head` replaced by `tail`, when `tail` corrects it (`cue`) or
    /// starts it again (no cue); nil when it does neither.
    private static func repair(_ text: String, head: Substring, tail: Substring, cue: Cue?) -> String? {
        let marks = ",;:.!?…\n"
        let old = words(in: head[(head.lastIndex(where: { marks.contains($0) }).map(head.index(after:)) ?? head.startIndex)...])
        let new = words(in: tail.prefix { !marks.contains($0) })
        guard let last = old.last, let first = new.first else { return nil }
        func same(_ a: Substring, _ b: Substring) -> Bool { key(a) == key(b) }
        /// From `word` on, `tail` instead; a repeated first word keeps the case of the one it replaces.
        func replaced(from word: Substring) -> String {
            var rest = String(tail)
            if same(word, first), let initial = word.first { rest = String(initial) + rest.dropFirst() }
            return String(text[..<word.startIndex]) + rest
        }

        guard let cue else {
            // The end of the clause said again: « je vais, je vais lui… », « que le, le pipeline ».
            for k in stride(from: min(4, old.count, new.count - 1), through: 1, by: -1)
            where zip(old.suffix(k), new.prefix(k)).allSatisfy({ same($0.0, $0.1) }) && (k > 1 || dangling.contains(key(last))) {
                return replaced(from: old[old.count - k])
            }
            // A clause cut off on a word no clause ends on, said again and taken further.
            if old.count <= 5, same(old[0], first), dangling.contains(key(last)), new.count >= old.count + 2 {
                return replaced(from: old[0])
            }
            return nil
        }

        // The same kind of word: « 14h ah non en fait 13h30 », « le 12, non attends, le 15 mars ».
        let opener = old.count > 1 && new.count > 1 && same(old[old.count - 2], first)
        let at = opener ? 1 : 0
        let startsSentence = !opener && (text[..<last.startIndex].last(where: { !$0.isWhitespace })
            .map { ".!?\n".contains($0) } ?? true)
        let pair = at + 1 < new.count ? "\(key(new[at]))-\(key(new[at + 1]))" : ""
        let newKind = RevisionKind.weekdays.contains(pair) ? .weekday : RevisionKind(String(new[at]), startsSentence: false)
        if let kind = RevisionKind(String(last), startsSentence: startsSentence), kind == newKind {
            // A sentence goes on from a name, and after « en fait » from anything (« Paul, en fait
            // Marie l'a vu », « trois, en fait deux sont cassés »); a correction ends there, or
            // with a unit (FLU-124).
            if kind != .name && cue != .weak || endsCorrection(text[new[at].endIndex...]) {
                return replaced(from: opener ? old[old.count - 2] : last)
            }
        }
        // An amount and its noun: « 3 bugs, en fait 4 » → « 4 bugs », « 14 h ah non 13 h 30 ».
        if old.count > 1, RevisionKind(String(old[old.count - 2]), startsSentence: false) == .number,
           RevisionKind(String(last), startsSentence: false) != .number,
           RevisionKind(String(first), startsSentence: false) == .number {
            let amount = old[old.count - 2]
            let rest = text[first.endIndex...]
            if rest.first(where: { $0 != " " }).map({ marks.contains($0) }) ?? true {
                return String(text[..<amount.startIndex]) + first + text[amount.endIndex..<last.endIndex] + rest
            }
            if units.contains(key(last)), cue != .weak || endsCorrection(rest) {
                return replaced(from: amount)
            }
        }
        // The correction opens like what it replaces: « à Thomas, non, à Sophie », « dans le
        // dossier projets, enfin dans le dossier archives », « on pourrait, non, on doit ».
        guard let index = old.lastIndex(where: { same($0, first) }) else { return nil }
        let common = zip(old[index...], new).prefix { same($0.0, $0.1) }.count
        let anchored = anchors.contains(key(first)) && old.count - index <= 6 && common >= (cue == .strong ? 1 : 2)
        let restarted = index == 0 && old.count <= 5
            && (cue == .strong || dangling.contains(key(last)) && new.count >= old.count + 2)
        return anchored || restarted ? replaced(from: old[index]) : nil
    }

    /// The words of `text`, apostrophes and hyphens inside a word kept (« l'équipe », « 13h30 »,
    /// « après-demain »).
    static func words(in text: Substring) -> [Substring] {
        var words: [Substring] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            let joins = start != nil && "'’-".contains(character) && next < text.endIndex
                && (text[next].isLetter || text[next].isNumber)
            if character.isLetter || character.isNumber || character == "_" || joins {
                if start == nil { start = index }
            } else if let begun = start {
                words.append(text[begun..<index])
                start = nil
            }
            index = next
        }
        if let begun = start { words.append(text[begun...]) }
        return words
    }

    private static func key(_ word: Substring) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    /// Words a corrected phrase opens with: prepositions and determiners.
    private static let anchors: Set<String> = [
        "à", "au", "aux", "en", "dans", "sur", "sous", "pour", "par", "avec", "chez", "vers", "de", "du",
        "des", "entre", "avant", "après", "depuis", "pendant", "le", "la", "les", "un", "une", "ce", "cet",
        "cette", "ces", "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses", "notre", "votre",
        "nos", "vos", "leur", "leurs", "to", "at", "on", "in", "for", "with", "the",
    ]

    /// French words no clause ends on: cut off there, it was started again. « nous » and
    /// « vous » are left out: « Nous, nous sommes prêts ».
    private static let dangling: Set<String> = [
        "le", "la", "les", "un", "une", "des", "du", "de", "au", "aux", "à", "en", "dans", "sur", "pour",
        "par", "avec", "chez", "vers", "que", "qui", "je", "tu", "il", "elle", "on", "ils", "elles", "ce",
        "cette", "ces", "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses", "notre", "votre",
        "nos", "vos", "et", "ou", "mais", "si", "ne",
    ]

    /// Units a corrected amount may carry: « 300 non attends 400 euros ».
    static let units: Set<String> = [
        "€", "euro", "euros", "$", "dollar", "dollars", "%", "h", "heure", "heures", "min", "minute",
        "minutes", "jour", "jours", "semaine", "semaines", "mois", "an", "ans", "km", "mètres",
        "kilos", "hours", "days", "weeks",
    ]

    /// Whether a corrected word ends the correction: the end, a mark, or a unit after it.
    private static func endsCorrection(_ rest: Substring) -> Bool {
        let rest = rest.drop(while: { $0 == " " })
        guard let first = rest.first, !",.;:!?…\n".contains(first) else { return true }
        return units.contains(rest.prefix { !$0.isWhitespace && !",.;:!?…".contains($0) }.lowercased())
    }

    /// What a word is, as far as a spoken self-correction cares.
    enum RevisionKind: Equatable {
        case number, weekday, month, name

        init?(_ word: String, startsSentence: Bool) {
            let lowered = word.lowercased()
            if Self.weekdays.contains(lowered) {
                self = .weekday
            } else if Self.months.contains(lowered) {
                self = .month
            } else if word.contains(where: \.isNumber) || Self.numberWords.contains(lowered) {
                self = .number
            } else if !startsSentence, word.first?.isUppercase == true {
                // A capital mid-sentence is a name; at a sentence start it says nothing.
                self = .name
            } else {
                return nil
            }
        }

        static let weekdays: Set<String> = [
            "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche",
            "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
            // Days said relative to today: « demain, ah non, après-demain ».
            "aujourd'hui", "demain", "après-demain", "hier", "avant-hier", "today", "tomorrow", "yesterday",
        ]
        static let months: Set<String> = [
            "janvier", "février", "fevrier", "mars", "avril", "mai", "juin", "juillet", "août",
            "aout", "septembre", "octobre", "novembre", "décembre", "decembre",
            "january", "february", "march", "april", "may", "june", "july", "august",
            "september", "october", "november", "december",
        ]
        static let numberWords: Set<String> = [
            "zéro", "zero", "un", "une", "deux", "trois", "quatre", "cinq", "six", "sept", "huit",
            "neuf", "dix", "onze", "douze", "treize", "quatorze", "quinze", "seize", "vingt",
            "trente", "quarante", "cinquante", "soixante", "cent", "mille",
            "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
            "eleven", "twelve", "fifteen", "twenty", "thirty", "forty", "fifty", "hundred",
            "thousand", "noon", "midnight", "midi", "minuit",
        ]
    }

    // MARK: - Repeated words and stutters

    /// Words that are legitimately said twice in a row.
    static let emphaticAllowed: Set<String> = [
        "très", "trop", "fort", "loin", "long", "jamais", "non", "oui", "bye", "merci",
        // « si si », « oh là là », « allez allez » (FLU-90).
        "si", "là", "vite", "allez", "bon", "bien", "encore", "vraiment",
        "very", "too", "so", "really", "no", "yes",
        // French reflexives: "nous nous sommes vus", "vous vous trompez"; « en en parlant ».
        "nous", "vous", "en",
        // « faire faire un devis », "I know that that is true", "he had had enough" (FLU-137).
        "faire", "that", "had",
    ]

    /// "c'est c'est" → "c'est", "il y a il y a" → "il y a", "the the" → "the".
    static func deduplicateConsecutiveWords(in text: String) -> String {
        var current = text
        let patterns = [
            #"(?i)(?<![\p{L}0-9_])([\p{L}]+['’]?[\p{L}]*(?:\s+[\p{L}]+['’]?[\p{L}]*){1,2})\s+\1(?![0-9\p{L}_])"#,
            #"(?i)(?<![\p{L}0-9_])([\p{L}]+['’][\p{L}]+)\s+\1(?![0-9\p{L}_])"#,
            #"(?i)(?<![\p{L}0-9_'])([\p{L}]+)\s+\1(?![0-9\p{L}_'])"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            var passes = 0
            var searchFrom = current.startIndex
            while passes < 8 {
                passes += 1
                let range = NSRange(searchFrom..<current.endIndex, in: current)
                guard let match = regex.firstMatch(in: current, range: range),
                      let whole = Range(match.range, in: current),
                      let first = Range(match.range(at: 1), in: current)
                else { break }
                let phrase = String(current[first])
                // A repeat written with its capital is a name: « Bora Bora », « Pago Pago ».
                let repeatIsName = current[first.upperBound..<whole.upperBound]
                    .first(where: { !$0.isWhitespace })?.isUppercase == true
                if repeatIsName || emphaticAllowed.contains(phrase.lowercased()) {
                    searchFrom = first.upperBound
                    continue
                }
                current.replaceSubrange(whole, with: phrase)
                searchFrom = current.startIndex
            }
        }
        return current
    }

    /// Short words that are words, not the start of a stuttered one. A real stutter is a
    /// fragment ("pro problème"); a common word before a longer one that happens to start the
    /// same way is speech ("on va valider", "celui qui quitte", "il illustre", "be better"),
    /// and removing it deleted what was said (FLU-27, measured in 8 clips out of 8).
    static let stutterStopWords: Set<String> = shortWords.union([
        // French: articles, pronouns, prepositions, conjunctions.
        "le", "la", "les", "de", "du", "des", "un", "une", "au", "aux", "ce", "ces", "cet", "ça",
        "ci", "se", "me", "te", "ne", "si", "ni", "ou", "où", "et", "en", "on", "ma", "ta", "sa",
        "mes", "tes", "ses", "nos", "vos", "mon", "ton", "son", "je", "tu", "il", "ils", "elle",
        "nous", "vous", "eux", "lui", "leur", "moi", "toi", "soi", "que", "qui", "quoi", "quel",
        "dont", "par", "sur", "sous", "pour", "dans", "avec", "sans", "chez", "vers", "entre",
        "mais", "donc", "car", "puis", "lors", "dès", "pas", "plus", "bien", "tout", "tous",
        "très", "trop", "peu", "tant", "rien", "ici", "là", "oui", "non", "bon", "beau",
        // French: short verb forms said every day.
        "ai", "as", "est", "es", "ont", "été", "va", "vas", "vais", "vont", "fait", "fais",
        "font", "dit", "dis", "suis", "sont", "sera", "peut", "peux", "veut", "veux", "doit",
        "faut", "vu", "mis", "pris", "voir", "avez", "être",
        // French: numbers and units.
        "deux", "six", "sept", "huit", "neuf", "dix", "onze", "cent", "an", "ans", "mois",
        "jour", "fois", "fin", "mal", "bas", "haut", "part", "coup", "nom", "mot",
        // English.
        "in", "to", "at", "by", "is", "it", "as", "an", "or", "so", "no", "my", "he", "we", "do",
        "go", "up", "us", "be", "am", "if", "of", "on", "me", "the", "and", "for", "are", "but",
        "not", "you", "all", "any", "can", "had", "her", "was", "one", "our", "out", "day",
        "get", "got", "has", "him", "his", "how", "man", "new", "now", "old", "see", "two",
        "way", "who", "boy", "did", "its", "let", "put", "say", "she", "too", "use", "off",
        "yes", "why", "few", "own", "set", "run", "end", "big", "top", "this", "that", "than",
        "then", "them", "they", "what", "when", "with", "will", "have", "been", "were", "from",
        "into", "just", "like", "make", "more", "most", "must", "only", "over", "said", "some",
        "such", "take", "very", "want", "well", "went", "your", "also", "back", "call", "come",
        "each", "even", "find", "give", "good", "here", "long", "look", "many", "much", "need",
        "next", "real", "same", "show", "sure", "tell", "time", "turn", "week", "year", "work",
        "know", "does", "done",
        // Tech words heard in French (FLU-90): « le mail mailing », « data dataset ».
        "mail", "data", "app", "code", "file", "test", "web", "site", "page", "link", "text",
        "team", "chat", "note", "list", "user", "base", "bug", "log", "dev", "api", "tag", "push",
        "pull",
        // FLU-124: « la branche main maintenant », « la doc Docker », « ce cas casse ».
        "main", "doc", "type", "cas", "java", "git", "mac", "node", "plan", "port", "date", "lot",
    ])

    /// Everyday nouns, adjectives and verbs of four letters or fewer that start longer words:
    /// « du sel selon le goût », « la fac facture », « un ami amical », « la mer merveilleuse »,
    /// « un gros grossiste » are speech, and the rule deleted the first word (FLU-137, A6-2).
    private static let shortWords = Set("""
        sel fac ami amie mer gros bal bar bec bel bloc bois bol bord bout bras but cap chef cher
        ciel clé col cou cour cri dur eau fer feu fil fils fixe foi fond fort fou gare gaz gel goût
        jeu joli jus lac lait lien lit loi mai mars mère mode mort mur nez noir nuit pain pair parc
        pays peau père pic pied pin plat pli pont pot prix pur rang rare rat riz roi rond rose rue
        sac sale sang sec seul soir sol sort sou sud tard taux tel thé tir toit tôt tour trou val
        vent ver vide vie vif vin vis voix vol vrai vue art arc acte âge aide air âme ange auto bus
        café camp cave dame dent dieu dire doux élu état face film four gens idée île info lune mine
        mise nord œil ours peur post rêve rôle sens
        able act add age area arm ask bag ball band bank bat bed bill bird bit blue boat body book
        box buy car card care case cat cell city club cold cost cut dark deal dog door down draw
        drop dry ear east easy eat edge eye fact fail fair fall fan far farm fast fear feel fill
        fine fire firm fish fit fix fly food foot form free full fun fund game gap gas girl goal
        gold hair half hall hand hard hat head hear heat help high hold home hope hot hour ice idea
        item job join key kid kind king land last late law lead left leg less lie life line live
        load lose love low map mark mass meet mind miss mix move name near net news nice oil once
        open pain pair pan park pass past path pay pen pet pick play poor race rain rate raw read
        red rest rich ride ring rise risk road rock role room row rule sad safe sale save sea seat
        sell send ship shop shot side sign sing sit size skin slow snow soft song soon sort spot
        star stay step stop sum sun tall task tax tea ten term thin tie tip tool town toy tree trip
        true try unit vote wait walk wall war warm wash wave wear west wide wife wild win wind wine
        wish wood word yard yet zone
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// A word cut off with a hyphen, even a real one or a single letter: "mail- mailing" →
    /// "mailing", « c- c'est » → « c'est ». Without a hyphen, only a fragment that is no
    /// everyday word: "pro problème" → "problème", "dél délétère" → "délétère".
    ///
    /// The full word is matched by lookahead, so "un pro problème" still finds "pro" after
    /// "un" has been looked at (Clement's version consumed it and missed the stutter).
    static func removeStutterPrefixes(in text: String) -> String {
        let pattern = #"(?i)(?<![\p{L}0-9_'])([\p{L}]{1,4})(-?)\s+(?=([\p{L}]+(?:['’][\p{L}]+)?)(?![0-9\p{L}_']))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var current = text
        var passes = 0
        while passes < 8 {
            passes += 1
            var removed = false
            for match in regex.matches(in: current, range: NSRange(current.startIndex..., in: current)) {
                guard let range = Range(match.range, in: current),
                      let prefixRange = Range(match.range(at: 1), in: current),
                      let wordRange = Range(match.range(at: 3), in: current) else { continue }
                let prefix = current[prefixRange].lowercased()
                let word = current[wordRange].lowercased()
                let cutOff = match.range(at: 2).length > 0
                let fragment = cutOff || (prefix.count >= 2 && !stutterStopWords.contains(prefix))
                if word.hasPrefix(prefix), word.count >= prefix.count + 2, fragment {
                    current.removeSubrange(range)
                    removed = true
                    break
                }
            }
            if !removed { break }
        }
        return current
    }

    /// Misrecognitions common enough to fix by rule, each one never correct French as heard:
    /// "les énormes œils" → "les énormes yeux"; "mis à genre" → "mis à jour" (FLU-84: Parakeet
    /// hears « jour » as « genre » after *mettre*; « genre » elsewhere is left alone).
    static func grammaticalCorrections(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?i)\b(les|des|mes|tes|ses|nos|vos|leurs|énormes|beaux|grands|petits)\s+œils\b"#,
            with: "$1 yeux",
            options: .regularExpression
        )
        .replacingOccurrences(
            of: #"(?i)(?<![\p{L}0-9_])((?:re)?(?:mett\p{L}*|mets|met|mis|mise|mises))\s+[àa]\s+genre(?![\p{L}0-9_])"#,
            with: "$1 à jour",
            options: .regularExpression
        )
        // « soit » heard as « seit » before an English word (FLU-122); « seit » is no French word.
        .replacingOccurrences(of: #"(?<![\p{L}0-9_])([sS])eit(?![\p{L}0-9_])"#, with: "$1oit", options: .regularExpression)
    }

    // MARK: - Lists

    /// Spoken bullets ("tiret", "puce", "bullet point") and ordinals ("premièrement",
    /// "secondly", "numéro deux") become list lines.
    static func smartLists(_ text: String) -> String {
        var result = text.replacingOccurrences(
            // Not the start of a longer word: « Pucerons partout » (FLU-137).
            of: #"(?i)(^|[,.;:!?\n]\s*)(?:bullet\s+points?|boulettes?\s+de\s+pot|tiret|puce)(?!\p{L})\s*,?\s*"#,
            with: "\n- ",
            options: .regularExpression
        )
        // « En premier lieu », « en deuxième position »: a set phrase, not a list item (FLU-30).
        let notSetPhrase = #"(?!\s+(?:lieu|temps|plan|ressort|rang|position|choix|niveau|ligne)\b)"#
        let ordinals: [(String, String)] = [
            ("premièrement", "1"), ("deuxièmement", "2"), ("troisièmement", "3"),
            ("quatrièmement", "4"), ("cinquièmement", "5"),
            ("firstly|first of all", "1"),
            ("secondly|second of all", "2"),
            ("thirdly", "3"),
        ]
        for (spoken, number) in ordinals {
            result = result.replacingOccurrences(
                of: "(?i)(^|[,.;:!?\\n]\\s*)(?:donc\\s+)?(?:\(spoken))\\s*,?\\s*",
                with: "\n\(number). ",
                options: .regularExpression
            )
        }
        // « en premier » opens an item only where a sentence starts: after a comma it is
        // ordinary French (« Ce qu'il faut corriger, en premier, c'est le login. », FLU-124).
        for (index, ordinal) in ["premier", "deuxième", "troisième", "quatrième", "cinquième"].enumerated() {
            result = result.replacingOccurrences(
                of: "(?i)(^|[.;:!?\\n]\\s*)(?:donc\\s+)?en \(ordinal)\(notSetPhrase)\\s*,?\\s*",
                with: "\n\(index + 1). ",
                options: .regularExpression
            )
        }
        // « Numéro 10 de l'équipe », "Number one priority": one numbered item is no list (FLU-137).
        let numbered = #"(?i)(?:^|(?<=[.!?\n]\s{0,3}))(?:number|numéro)\s+(?:\d+|one|two|three|four|five|un|deux|trois|quatre|cinq)\s+"#
        let items = (try? NSRegularExpression(pattern: numbered))?
            .numberOfMatches(in: result, range: NSRange(result.startIndex..., in: result)) ?? 0
        guard items >= 2 else { return result.trimmingCharacters(in: .whitespacesAndNewlines) }
        result = result.replacingOccurrences(
            of: #"(?i)(?:^|(?<=[.!?\n]\s{0,3}))(?:number|numéro)\s+(\d+)\s+"#,
            with: "\n$1. ",
            options: .regularExpression
        )
        let numberWords: [(String, String)] = [
            ("one", "1"), ("two", "2"), ("three", "3"), ("four", "4"), ("five", "5"),
            ("un", "1"), ("deux", "2"), ("trois", "3"), ("quatre", "4"), ("cinq", "5"),
        ]
        for (word, digit) in numberWords {
            result = result.replacingOccurrences(
                of: "(?i)(?:^|(?<=[.!?\\n]\\s{0,3}))(?:number|numéro)\\s+\(word)\\s+",
                with: "\n\(digit). ",
                options: .regularExpression
            )
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "son Ouais, …" → "son. Ouais, …": a capitalised conversational cue mid-sentence, with
    /// the engine's comma after it, starts one. Without the comma it is a name or a title
    /// (« Bon Jovi », « la série Bref », « Bon Accueil »), FLU-137.
    static func conversationalTransitions(_ text: String) -> String {
        let cues = ["Ouais", "Mec", "Alors", "Bref", "Bon", "Pourtant", "D'ailleurs", "Attends", "Regarde", "Écoute"]
        var result = text
        for cue in cues {
            result = result.replacingOccurrences(
                of: "(?<=[a-zà-ÿ]) +(\(cue)\\b)(?=,)",
                with: ". $1",
                options: .regularExpression
            )
        }
        return result
    }

    // MARK: - Developer tools

    /// The spoken symbols, as `developerSymbols` writes them.
    static let spokenSymbols: [(String, String)] = [
        ("accolade ouvrante", "{"), ("accolade fermante", "}"),
        ("crochet ouvrant", "["), ("crochet fermant", "]"),
        ("anti slash", "\\\\"), ("point barre", "/"),
        ("égal égal", "=="), ("différent de", "!="),
        ("flèche droite", "->"), ("grosse flèche", "=>"),
    ]

    /// Words that only French prose has: articles, pronouns, prepositions, conjunctions,
    /// « être » and « avoir ». A single letter is left out (« a » is also a variable).
    static let frenchFunctionWords: Set<String> = [
        "le", "la", "les", "un", "une", "des", "du", "de", "au", "aux", "ce", "cet", "cette", "ces",
        "ça", "cela", "je", "tu", "il", "elle", "on", "nous", "vous", "ils", "elles", "me", "te",
        "se", "moi", "toi", "lui", "leur", "leurs", "mon", "ma", "mes", "ton", "ta", "tes", "son",
        "sa", "ses", "notre", "votre", "nos", "vos", "que", "qui", "quoi", "dont", "où", "et", "ou",
        "mais", "donc", "car", "puis", "ne", "pas", "plus", "est", "sont", "suis", "es", "était",
        "sera", "ai", "as", "ont", "avec", "pour", "dans", "sur", "sous", "chez", "sans", "vers",
        "par", "comme", "quand", "très", "aussi", "à", "en", "si", "y",
    ]
    /// Elisions: « qu'on », « l'erreur », « c'est ».
    static let frenchElisions: Set<String> = ["qu", "l", "d", "j", "c", "n", "s", "m", "t", "jusqu", "lorsqu", "puisqu"]

    /// Whether the text reads as a command rather than French prose.
    static func looksLikeCommand(_ text: String) -> Bool {
        var rest = text.lowercased()
        for (spoken, _) in spokenSymbols {
            rest = rest.replacingOccurrences(of: "\\b\(spoken)\\b", with: " ", options: .regularExpression)
        }
        let tokens = rest.split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "’") })
        for token in tokens {
            let parts = token.split(whereSeparator: { $0 == "'" || $0 == "’" })
            if token.contains(where: { $0 == "'" || $0 == "’" }),
               let first = parts.first, frenchElisions.contains(String(first)) {
                return false
            }
            if frenchFunctionWords.contains(String(token)) { return false }
        }
        return true
    }

    /// The text after a spoken « code : » (« code deux points » when no rule made it a
    /// colon), or nil when it does not open with it.
    static func afterCodePrefix(_ text: String) -> String? {
        guard let prefix = text.range(
            of: "^\\s*code[ \u{00A0}\u{202F}]*(?::|deux points)\\s*",
            options: [.regularExpression, .caseInsensitive]
        ) else { return nil }
        let code = String(text[prefix.upperBound...])
        return code.isEmpty ? nil : code
    }

    static func developerSymbols(_ text: String) -> String {
        var result = text.replacingOccurrences(
            of: #"(?i)\b(?:double tiret|tiret tiret|dash dash)\s+([a-zA-Z0-9_\-]+)\b"#,
            with: "--$1",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"(?i)\b(?:tiret simple|single dash)\s+([a-zA-Z0-9_\-]+)\b"#,
            with: "-$1",
            options: .regularExpression
        )
        for (spoken, symbol) in spokenSymbols {
            result = result.replacingOccurrences(
                of: "(?i)\\b\(spoken)\\b",
                with: symbol,
                options: .regularExpression
            )
        }
        return result
    }

    /// `brew install ripgrep`, not `Brew install ripgrep.`: one line, one sentence, no stop.
    static func suppressTrailingPeriod(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("."), !trimmed.hasSuffix(".."),
              !trimmed.contains("\n"), !trimmed.dropLast().contains(". ")
        else { return trimmed }
        return String(trimmed.dropLast())
    }
}

// MARK: - Developer tools

/// The editors and terminals where Clement's code formatting applies (his
/// `AppContextDetector`'s developer list).
public enum DeveloperTools {
    static let bundleIDs: Set<String> = [
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf",
        "com.apple.dt.xcode",
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "com.mitchellh.ghostty",
        "io.alacritty",
        "net.kovidgoyal.kitty",
        "dev.zed.zed",
        "com.sublimetext.4",
        "com.jetbrains.intellij",
        "com.jetbrains.pycharm",
        "com.jetbrains.webstorm",
    ]

    public static func contains(bundleID: String?) -> Bool {
        guard let bundleID = bundleID?.lowercased() else { return false }
        return bundleIDs.contains(bundleID)
    }
}
