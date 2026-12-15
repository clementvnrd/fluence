import FluenceMeetingCore
import Foundation

/// What Léger writes for what was said (FLU-158): numbers as digits, spoken symbols as symbols, « ? » on a
/// direct question. Deterministic and precision first: a word left as said costs a keystroke, a wrong rewrite
/// changes what the user meant. Measured on traps (`DoNoHarmTests`) before any rule went in.
enum DictationFormat {
    // MARK: - Numbers (French)

    /// `MeetingNumbers`' parser with the dictation rule (from 10 up digits; 2–9 before a unit or a tech noun,
    /// after « version », in decimals, versions and percentages), and « 15 heures 30 » as the time « 15h30 ».
    static func numbers(_ text: String) -> String {
        let digits = MeetingNumbers.text(text, dictation: true)
        guard digits != text else { return text }
        return RuleCleanup.replace(digits, "(?<![\\p{L}\\p{N}])(\\d{1,2}) heures? ([0-5]\\d)(?![\\p{L}\\p{N}])", with: "$1h$2")
    }

    // MARK: - Spoken symbols

    private enum Join { case slash, underscore, dash, dot, at, hash }

    private static let phrases: [(words: [String], join: Join)] = [
        (["slash"], .slash), (["barre", "oblique"], .slash), (["bar", "oblique"], .slash),
        (["underscore"], .underscore), (["tiret", "du", "bas"], .underscore), (["tiret", "bas"], .underscore),
        (["tiret"], .dash), (["point"], .dot), (["dot"], .dot),
        (["arobase"], .at), (["arrobase"], .at), (["arobas"], .at), (["arrobas"], .at), (["hashtag"], .hash), (["dièse"], .hash),
    ]
    /// What may follow a spoken « point » in a file name, a domain or an e-mail.
    private static let extensions: Set<String> = [
        "com", "fr", "io", "dev", "org", "app", "eu", "ch",
        "ts", "tsx", "js", "jsx", "mjs", "json", "swift", "py", "md", "txt", "yml", "yaml", "toml", "html", "css",
        "sh", "env", "plist", "rs", "kt", "rb", "php", "sql", "csv", "pdf", "png", "jpg", "svg", "zip", "xml", "log", "lock",
    ]
    /// Words after which « slash » opens a command: « tape slash compact », « la commande slash review ».
    private static let commandWords: Set<String> = [
        "commande", "commandes", "tape", "tapez", "taper", "lance", "lancez", "lancer", "fais", "faites", "faire",
        "utilise", "utilisez", "utiliser", "exécute", "exécutez", "run", "type", "use",
    ]
    private static let notes: Set<String> = ["do", "ré", "re", "mi", "fa", "sol", "la", "si"]

    /// « client slash serveur » → client/serveur, « slash review » → /review, « user underscore id » → user_id,
    /// « feat tiret login » → feat-login, « index point ts » → index.ts, « jean arobase exemple point com » →
    /// jean@exemple.com, « arobase claude » → @claude, « dièse 42 » → #42. Never after a determiner (« le slash »,
    /// « un point »), and only next to a word: a symbol word at a clause end is the word.
    static func symbols(_ text: String) -> String {
        var tokens = text.components(separatedBy: " ")
        // Dots first so an e-mail's domain is one token, again after « @ » for « prénom point nom@… ».
        for joins in [[Join.dot], [.slash, .underscore, .dash, .at, .hash], [.dot]] {
            var index = 0
            while index < tokens.count {
                guard let (length, join) = phrase(in: tokens, at: index), joins.contains(join),
                      let merged = merge(tokens, at: index, length: length, join: join) else {
                    index += 1
                    continue
                }
                tokens.replaceSubrange(merged.range, with: [merged.token])
                index = merged.range.lowerBound
            }
        }
        return tokens.joined(separator: " ")
    }

    private static func phrase(in tokens: [String], at index: Int) -> (Int, Join)? {
        for (words, join) in phrases where index + words.count <= tokens.count {
            if zip(words, tokens[index...]).allSatisfy({ $0 == $1.lowercased() }) { return (words.count, join) }
        }
        return nil
    }

    private static func merge(_ tokens: [String], at index: Int, length: Int, join: Join) -> (range: Range<Int>, token: String)? {
        // The neighbours, only when nothing but a space separates them from the symbol word.
        let left = index > 0 && tokens[index - 1].last.map { $0.isLetter || $0.isNumber } == true ? tokens[index - 1] : nil
        let after = index + length
        guard after < tokens.count, let first = tokens[after].first, first.isLetter || first.isNumber else { return nil }
        let right = tokens[after]
        let rightWord = right.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?…»)"))
        let leftWord = left.map { word -> String in
            let lower = word.lowercased()
            return lower.split(whereSeparator: { $0 == "'" || $0 == "’" }).last.map(String.init) ?? lower
        }
        if let leftWord, FrenchRules.nounBefore.contains(leftWord) { return nil } // « le slash », « un point »
        let prose = SpeechRepairs.frenchFunctionWords
        let between = left != nil && !prose.contains(leftWord!) && !prose.contains(rightWord)
        func infix(_ symbol: String) -> (Range<Int>, String) { (index - 1..<after + 1, left! + symbol + right) }
        func prefix(_ symbol: String) -> (Range<Int>, String) { (index..<after + 1, symbol + right) }

        // Developer tools' own phrases: « anti slash », « double tiret amend », « tiret simple » (FLU-30).
        if ["anti", "back", "double", "tiret"].contains(leftWord ?? "") || ["simple", "tiret"].contains(rightWord) { return nil }
        switch join {
        case .slash:
            if left == nil || commandWords.contains(leftWord!), !prose.contains(rightWord) { return prefix("/") }
            if between || (leftWord == "et" && rightWord == "ou") { return infix("/") }
        case .underscore:
            if between { return infix("_") }
        case .dash:
            // Inside an identifier only: « feat tiret login », not a dash in a French sentence.
            let ascii = { (word: String) in word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
            if between, ascii(left!), ascii(rightWord) { return infix("-") }
        case .dot:
            if left != nil, !prose.contains(leftWord!), extensions.contains(rightWord) || right.contains("@") { return infix(".") }
        case .at:
            if between, right.contains(".") { return infix("@") }
            return prefix("@")
        case .hash:
            if let leftWord, notes.contains(leftWord) { return nil }
            if !prose.contains(rightWord) { return prefix("#") }
        }
        return nil
    }

    // MARK: - Questions

    /// Each sentence that ends with « . » and is a direct question ends with « ? » instead.
    static func questions(_ text: String, french: Bool) -> String {
        var characters = Array(text)
        var start = 0
        for index in characters.indices {
            let character = characters[index]
            let atEnd = index + 1 == characters.count || characters[index + 1].isWhitespace
            if character == "\n" || ("!?…".contains(character) && atEnd) {
                start = index + 1
            } else if character == ".", atEnd {
                // « ... » and an abbreviation's dot (« etc. qui… ») end nothing here.
                let word = String(characters[start..<index].reversed().prefix { !$0.isWhitespace }.reversed()).lowercased() + "."
                if RuleCleanup.abbreviations.contains(word) { continue }
                if index > start, characters[index - 1] != ".", isQuestion(String(characters[start..<index]), french: french) {
                    characters[index] = "?"
                }
                start = index + 1
            }
        }
        return String(characters)
    }

    static func isQuestion(_ sentence: String, french: Bool) -> Bool {
        var s = sentence.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \u{00A0}«\"“"))
        s = RuleCleanup.replace(s, "^(?:(?:et|mais|alors|bon|donc|du coup|au fait|sinon|and|but|so)[ ,]+)+", with: "")
        let patterns = french ? english + Self.french : english
        return patterns.contains { s.range(of: $0, options: .regularExpression) != nil }
    }

    private static let english = [
        "^(?:can|could|would|will|should|is|are|was|were|does|did|has|isn't|aren't|wasn't|doesn't|didn't|can't|won't|wouldn't|shouldn't|couldn't|hasn't) (?:you|we|i|it|he|she|they|this|that|there|anyone|someone|somebody|anybody|everyone|the|my|your|our)\\b",
        "^(?:do|have|don't|haven't|shall|may) (?:you|we|they|i|he|she)\\b",
        "^(?:what(?! an? )|why|who|which|whose)\\b[^,]*$",
        "^(?:when|where) (?:do|does|did|is|are|was|were|will|can|could|should|would|has|have)\\b",
        "^how (?:do|does|did|is|are|was|were|can|could|would|should|will|about|much|many|long|often|come|far|old)\\b",
        ", (?:right|isn't it|don't you think)$",
    ]

    /// « Qu'est-ce que c'est beau » is an exclamation.
    private static let degree = "(?:beau|belle|bon|bien|long|longue|lent|chiant|drôle|cher|chaud|froid|nul|compliqué|difficile|bête|gentil|marrant|mignon|fort|grand|petit|loin|calme|triste|joli|génial|dur|simple)"
    /// « Quelle galère », « Quel dommage qu'il… » are exclamations.
    private static let exclaimed = "(?:dommage|chance|bonheur|plaisir|horreur|galère|journée|bazar|honte|idée|joie|surprise|beauté|bordel|merde|soulagement|cauchemar|talent|génie|blague|histoire|angoisse)"
    private static let pronouns = "(?:tu|vous|il|elle|on|ils|elles|je|nous|t'|j')"

    private static let french = [
        "^est-ce qu",
        "^qu'est-ce (?:qui|qu)(?!(?:e |')(?:c'est|il est|elle est|il fait|on est|t'es|tu es|vous êtes|ils sont|elles sont|j'ai|on a|ça) \(degree)\\b)",
        // An inversion: « peux-tu », « y a-t-il »; with « -vous » / « -nous » only the verbs that ask (« Dépêchez-vous » orders).
        "^\\p{L}+-(?:t-)?(?:tu|il|elle|on|ils|elles|je)(?![\\p{L}-])",
        "^(?:pouvez|voulez|avez|êtes|savez|pourriez|voudriez|auriez|seriez|connaissez|comptez|devez|pensez|croyez|allez|avons|pouvons|sommes|devons|allons)-(?:vous|nous)(?![\\p{L}-])",
        "^y a-t-il",
        // A question word opening a sentence with no comma: « Quand tu arrives, appelle-moi » is no question.
        "^(?:pourquoi|comment|combien|où(?! que)|quoi(?! qu)|lequel|laquelle|lesquels|lesquelles|depuis quand|jusqu'à quand|d'où|par où|c'est (?:quoi|qui|où|quand|combien|comment)|(?:à|de|avec|pour|par|depuis|dans|sur|en|chez|vers) (?:qui|quoi|quel|quelle|quels|quelles|combien|où))\\b[^,]*$",
        "^quand (?:est-ce|\\p{L}+-(?:t-)?(?:tu|il|elle|on|ils|elles|vous|nous)\\b)",
        "^qui (?:est|sont|a|va|veut|peut|sait|fait|vient|connaît|était|sera|doit|gère|prend|aurait|pourrait|voudrait|s'|se |t'|m'|me |te |l'|le |la |les )",
        "^(?:quel|quelle|quels|quelles) (?!\(exclaimed)\\b)(?=.*\\b(?:est|sont|était|sera|serait)\\b|.*\\b\(pronouns)|.*-(?:t-)?(?:tu|il|elle|on|ils|elles|vous|nous)\\b)",
        // A question word closing it: « Tu pars quand », not « Je sais pas quand » nor « C'est fait, quoi ».
        "^(?:tu|vous|on|ça|il|elle|ils|elles|c'est|t')\\b(?!.*\\b(?:sais|sait|savez|savais|demande|demandes|idée|dis|dit|dire|oublié|comprends|vois|voir|verra|verrai|verras|verrons|savoir|rappelle|souviens)\\b)[^,]* (?:quoi|qui|où|quand|combien|comment)$",
        // A question tag after a comma.
        ", (?:non|hein|tu crois|vous croyez|tu penses|vous pensez|tu trouves pas|vous trouvez pas|pas vrai|n'est-ce pas|t'es d'accord|tu es d'accord|vous êtes d'accord)$",
        "^(?!(?:ça marche|parfait|très bien|super|merci|oui|ok|d'accord|entendu|c'est noté|génial|top|nickel)\\b).*\\b(?:on|tu|vous)\\b.*, (?:ok|okay|d'accord)$",
    ]
}
