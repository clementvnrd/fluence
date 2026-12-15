import Foundation

/// French numbers in a meeting transcript written as digits (FLU-159): Parakeet writes « vingt-trois »,
/// « cinquante pour cent », « deux virgule cinq », and Clément hands meeting transcripts to Claude.
///
/// Conservative, and chosen by counting against Wispr Flow's transcripts of his meetings:
/// - compounds, decimals (« virgule ») and percentages (« pour cent » → %) always convert;
/// - a number said as one word converts, except « un » / « une » (an article) unless a decimal
///   or a percentage follows, and « deux », « trois », « neuf » (also « new »), « cent », « mille »
///   unless a unit follows (« les deux », « deux fois », « mille fois » stay);
/// - ordinals, « euros » and the « heures » of a time stay words;
/// - a hyphenated word converts whole or not at all (« deux-trois jours » stays).
/// The contract is `Tests/FluenceMeetingCoreTests/meeting-number-vectors.json`. Running it twice changes
/// nothing. Dictation (Léger, FLU-158) passes `dictation: true` for its own, stricter small-number rule.
public enum MeetingNumbers {
    /// The segment's text, numbers as digits. Returned unchanged when it holds no number to write.
    public static func text(_ text: String, dictation: Bool = false) -> String {
        let tokens = text.split(separator: " ").map(String.init)
        let pieces = convert(tokens, dictation: dictation)
        guard pieces.count != tokens.count || zip(pieces, tokens).contains(where: { $0.text != $1 }) else { return text }
        return pieces.map(\.text).joined(separator: " ")
    }

    /// The segment's words, numbers as digits: the words of one number become one word from the
    /// first one's start to the last one's end, with the lowest confidence among them.
    public static func words(_ words: [Word]) -> [Word] {
        convert(words.map(\.text)).map { piece in
            let parts = words[piece.range]
            return Word(text: piece.text, start: parts.first!.start, end: parts.last!.end,
                        confidence: parts.compactMap(\.confidence).min())
        }
    }

    /// The tokens with each number rewritten, and the input tokens each output token covers.
    static func convert(_ tokens: [String], dictation: Bool = false) -> [(text: String, range: Range<Int>)] {
        let parts = tokens.map(Token.init)
        var out: [(text: String, range: Range<Int>)] = []
        var index = 0
        while index < parts.count {
            if let number = number(parts, at: index, dictation: dictation) {
                out.append((number.text, index..<number.end))
                index = number.end
            } else {
                out.append((tokens[index], index..<index + 1))
                index += 1
            }
        }
        return out
    }

    /// A token split as « (lead)core(trail) », the core lowercased and cut at its hyphens.
    struct Token {
        let lead: String
        let trail: String
        let words: [String]
        /// « la guerre de Trente Ans »: a capital mid-sentence makes the number part of a name.
        let capitalized: Bool
        var core: String { words.joined(separator: "-") }

        init(_ raw: String) {
            let lead = raw.prefix(while: { "«(\"“[".contains($0) })
            let rest = raw.dropFirst(lead.count)
            let trail = String(rest.reversed().prefix(while: { ".,;:!?…»)\"”]".contains($0) }).reversed())
            self.lead = String(lead)
            self.trail = trail
            capitalized = rest.first?.isUppercase == true
            // NFC: an accented word from macOS can come decomposed (AGENTS.md).
            words = rest.dropLast(trail.count).precomposedStringWithCanonicalMapping.lowercased()
                .split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        }
    }

    private static let space = "\u{00A0}"
    private static let unitWords: Set<String> = ["%", "heure", "heures", "h", "euro", "euros", "€"]

    // Dictation (FLU-158): from 10 up a number is digits; 2–9, « cent » and « mille » only before a unit, a month or
    // a tech count noun (« 3 PR », « 5 Go », « le 2 avril ») or right after one of `numbered` (« version 3 »).
    private static let dictationSmall: Set<String> = ["deux", "trois", "quatre", "cinq", "six", "sept", "huit", "neuf", "cent", "cents", "mille"]
    private static let dictationUnits = unitWords.union([
        "janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre",
        "pr", "prs", "mr", "bug", "bugs", "commit", "commits", "test", "tests", "ticket", "tickets", "issue", "issues",
        "fichier", "fichiers", "branche", "branches", "build", "builds", "release", "releases", "crash", "crashs",
        "warning", "warnings", "sprint", "sprints", "serveur", "serveurs", "cœurs", "coeurs", "cores", "threads", "onglets",
        "go", "mo", "ko", "to", "gb", "mb", "ms", "km", "kg", "px", "pixels", "hz", "mhz", "ghz", "dollars", "$",
    ])
    private static let numbered: Set<String> = [
        "version", "numéro", "page", "étape", "chapitre", "ios", "macos", "swift", "python", "xcode", "node", "iphone",
        "android", "java", "php", "ubuntu", "windows", "gpt", "opus", "sonnet", "gemini",
    ]
    /// « un » is a number only after these: « version 1 », « étape 1 », not « une PR un peu longue ».
    private static let numberedOne: Set<String> = ["version", "numéro", "page", "étape", "chapitre"]
    /// « les deux branches » is « both branches »; « trente-six chandelles » an idiom.
    private static let determinersBefore: Set<String> = ["les", "ces", "mes", "tes", "ses", "nos", "vos", "leurs"]
    private static let idiomsAfter: Set<String> = ["chandelles"]

    /// The number starting at `start` and the index after its last token, or nil to leave it.
    private static func number(_ parts: [Token], at start: Int, dictation: Bool = false) -> (text: String, end: Int)? {
        if dictation, parts[start].capitalized, start > 0, !parts[start - 1].trail.contains(where: { ".!?…".contains($0) }) {
            return nil
        }
        // A phone number opens with « zéro » and a digit: « zéro six douze… » → « 06 12… ».
        if dictation, parts[start].lead.isEmpty, parts[start].trail.isEmpty, parts[start].core == "zéro",
           start + 2 < parts.count, parts[start + 1].lead.isEmpty, parts[start + 1].trail.isEmpty,
           let digit = units[parts[start + 1].core], (1...9).contains(digit),
           Self.integer(parts, at: start + 2) != nil || isDigits(parts[start + 2]) {
            return ("0\(digit)", start + 2)
        }
        let integer = Self.integer(parts, at: start)
        var text: String
        var end: Int
        var spoken: [String] = []
        if let integer {
            (text, end, spoken) = (integer.text, integer.end, integer.words)
        } else if isDigits(parts[start]) {
            (text, end) = (parts[start].core, start + 1)
        } else {
            return nil
        }
        var marked = false
        // « deux virgule cinq » → 2,5; « zéro virgule zéro cinq » → 0,05.
        if follows(parts, end, "virgule"), let fraction = fraction(parts, at: end + 1) {
            text += "," + fraction.digits
            end = fraction.end
            marked = true
        }
        // « zéro point quatre » → 0.4: a version in a dictation. « un point » is « a point ».
        while dictation, spoken != ["un"], spoken != ["une"], follows(parts, end, "point"), parts[end].trail.isEmpty,
              let fraction = fraction(parts, at: end + 1) {
            text += "." + fraction.digits
            end = fraction.end
            marked = true
        }
        // « cinquante pour cent » → 50 %.
        if follows(parts, end, "pour"), end + 1 < parts.count, parts[end + 1].lead.isEmpty, parts[end + 1].core == "cent" {
            text += space + "%"
            end += 2
            marked = true
        } else if follows(parts, end, "pourcent") {
            text += space + "%"
            end += 1
            marked = true
        }
        if !marked {
            guard !spoken.isEmpty else { return nil } // digits as written
            let previous = start > 0 && parts[start - 1].trail.isEmpty
                ? parts[start - 1].core.split(whereSeparator: { $0 == "'" || $0 == "’" }).last.map(String.init) : nil
            let next = end < parts.count && parts[end - 1].trail.isEmpty && parts[end].lead.isEmpty ? parts[end].core : nil
            // « un cent » is a coin: French says « cent » for 100.
            if dictation, (next.map(idiomsAfter.contains) == true || spoken == ["un", "cent"]) { return nil }
            if spoken.count == 1 {
                let word = spoken[0]
                let afterNumbered = dictation && next != "fois" && previous.map(numbered.contains) == true
                if word == "une" || word == "un" && !(afterNumbered && numberedOne.contains(previous!)) { return nil }
                if dictation, word == "zéro", !afterNumbered { return nil }
                if !afterNumbered, dictation ? dictationSmall.contains(word) : ["deux", "trois", "neuf", "cent", "cents", "mille"].contains(word) {
                    guard let next, (dictation ? dictationUnits : unitWords).contains(next),
                          !(dictation && previous.map(determinersBefore.contains) == true) else { return nil }
                }
            }
        }
        return (parts[start].lead + text + parts[end - 1].trail, end)
    }

    private static func isDigits(_ token: Token) -> Bool {
        !token.core.isEmpty && token.core.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Whether `parts[index]` is `word` and the token before it ends without punctuation.
    private static func follows(_ parts: [Token], _ index: Int, _ word: String) -> Bool {
        index > 0 && index < parts.count && parts[index - 1].trail.isEmpty && parts[index].lead.isEmpty
            && parts[index].core == word
    }

    /// The digits after « virgule »: leading « zéro »s, then a number in words or digits.
    private static func fraction(_ parts: [Token], at start: Int) -> (digits: String, end: Int)? {
        var digits = ""
        var index = start
        while index < parts.count, parts[index].lead.isEmpty, parts[index].core == "zéro" {
            digits += "0"
            index += 1
            if !parts[index - 1].trail.isEmpty { return (digits, index) }
        }
        if index < parts.count, parts[index].lead.isEmpty {
            if let integer = integer(parts, at: index) {
                return (digits + String(integer.value), integer.end)
            }
            if isDigits(parts[index]) {
                return (digits + parts[index].core, index + 1)
            }
        }
        return digits.isEmpty ? nil : (digits, index)
    }

    private enum Part { case start, unit, teen, tens, hundred, scale }

    /// A cardinal in words over whole tokens: its value, written form, end and number words.
    private static func integer(_ parts: [Token], at start: Int) -> (value: Int, text: String, end: Int, words: [String])? {
        // The words a number may span: it stops after a token's trailing punctuation and before
        // a later token's leading one.
        var stream: [(word: String, token: Int)] = []
        var token = start
        while token < parts.count, token - start < 16, token == start || parts[token].lead.isEmpty {
            stream += parts[token].words.map { ($0, token) }
            if !parts[token].trail.isEmpty { break }
            token += 1
        }

        var total = 0, current = 0, last = Part.start, lastScale = Int.max
        var words: [String] = []
        var scaleWord: String?
        var best: (value: Int, end: Int, words: [String], scaleWord: String?)?
        var index = 0
        parse: while index < stream.count {
            let word = stream[index].word
            let sameToken = index > 0 && stream[index - 1].token == stream[index].token
            let next = index + 1 < stream.count ? stream[index + 1].word : nil

            if word == "et" {
                // « vingt et un », « soixante et onze »: the « et » belongs to the number.
                guard last == .tens, (20...60).contains(current % 100), current % 10 == 0,
                      next == "un" || next == "une" || (next == "onze" && current % 100 == 60) else { break }
            } else if let value = Self.units[word] {
                if value == 0 {
                    guard last == .start, next == nil || stream[index + 1].token != stream[index].token else { break }
                    words.append(word)
                    index += 1
                    best = (0, stream[index - 1].token + 1, words, nil)
                    break parse
                } else if value == 1 {
                    // An article unless « et » or a hyphen ties it to the number before it.
                    let tied = (index > 0 && stream[index - 1].word == "et")
                        || (sameToken && [.tens, .hundred, .scale].contains(last))
                    guard last == .start || tied else { break }
                    current += 1
                    last = .unit
                } else if value < 10 {
                    let afterDix = last == .teen && [10, 70, 90].contains(current % 100)
                    guard [.start, .tens, .hundred, .scale].contains(last) || afterDix else { break }
                    current += value
                    last = .unit
                } else {
                    // 10–16; after 60 or 80 they complete it: « soixante-dix », « quatre-vingt-seize ».
                    let completesTens = last == .tens && (current % 100 == 60 || current % 100 == 80)
                    guard [.start, .hundred, .scale].contains(last) || completesTens else { break }
                    current += value
                    last = .teen
                }
                words.append(word)
            } else if let value = tens[word] {
                if value == 20, last == .unit, current % 100 == 4 {
                    current += 76 // quatre (4) vingt → 80
                } else {
                    guard [.start, .hundred, .scale].contains(last) else { break }
                    current += value
                }
                last = .tens
                words.append(word)
            } else if word == "cent" || word == "cents" {
                guard [.start, .unit, .scale].contains(last), current < 10 else { break }
                current = max(current, 1) * 100
                last = .hundred
                words.append(word)
            } else if let scale = scales[word] {
                // « des millions » has no number; « mille » alone is one.
                guard scale < lastScale, last != .start || scale == 1_000 else { break }
                total += max(current, 1) * scale
                current = 0
                lastScale = scale
                last = .scale
                scaleWord = word
                words.append(word)
            } else {
                break
            }
            index += 1
            // A token counts only whole: keep the state reached at the end of each one.
            if index == stream.count || stream[index].token != stream[index - 1].token, !words.isEmpty, word != "et" {
                best = (total + current, stream[index - 1].token + 1, words, current == 0 ? scaleWord : nil)
            }
        }
        // `best` holds whole tokens only: « deux-trois » cut in the middle is no number.
        guard let best else { return nil }
        return (best.value, format(best.value, scaleWord: best.scaleWord), best.end, best.words)
    }

    /// 2026, 45 000, « 2 millions ».
    private static func format(_ value: Int, scaleWord: String?) -> String {
        if let scaleWord, let scale = scales[scaleWord], scale >= 1_000_000, value % scale == 0 {
            return "\(value / scale)" + space + scaleWord
        }
        guard value >= 10_000 else { return String(value) }
        var digits = String(value)
        var groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        return ([digits] + groups).joined(separator: space)
    }

    private static let units: [String: Int] = [
        "zéro": 0, "un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6,
        "sept": 7, "huit": 8, "neuf": 9, "dix": 10, "onze": 11, "douze": 12, "treize": 13,
        "quatorze": 14, "quinze": 15, "seize": 16,
    ]

    private static let tens: [String: Int] = [
        "vingt": 20, "vingts": 20, "trente": 30, "quarante": 40, "cinquante": 50, "soixante": 60,
        "septante": 70, "huitante": 80, "octante": 80, "nonante": 90,
    ]

    private static let scales: [String: Int] = [
        "mille": 1_000, "million": 1_000_000, "millions": 1_000_000,
        "milliard": 1_000_000_000, "milliards": 1_000_000_000,
    ]
}
