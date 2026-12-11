import Foundation
import NaturalLanguage

/// The language a dictation is spoken in, detected per dictation (FLU-158: there is no
/// language setting; Parakeet and the cloud detect it themselves).
///
/// The list is Parakeet v3's: the 25 European languages it transcribes. Cleanup has rules for English and French; every other language gets the language-neutral
/// rules (spacing, capitals, final full stop) and a model prompt told to keep the language.
public enum DictationLanguage: String, CaseIterable, Sendable, Codable {
    case auto
    case english = "en"
    case french = "fr"
    case german = "de"
    case spanish = "es"
    case italian = "it"
    case portuguese = "pt"
    case dutch = "nl"
    case polish = "pl"
    case swedish = "sv"
    case danish = "da"
    case finnish = "fi"
    case czech = "cs"
    case slovak = "sk"
    case slovenian = "sl"
    case croatian = "hr"
    case hungarian = "hu"
    case romanian = "ro"
    case bulgarian = "bg"
    case greek = "el"
    case estonian = "et"
    case latvian = "lv"
    case lithuanian = "lt"
    case maltese = "mt"
    case russian = "ru"
    case ukrainian = "uk"

    /// Every concrete language, without `.auto`.
    public static var spoken: [DictationLanguage] { allCases.filter { $0 != .auto } }

    /// The language a locale speaks, if it is one of ours.
    public init?(locale: Locale) {
        guard let code = locale.language.languageCode?.identifier,
              let language = DictationLanguage(rawValue: code), language != .auto else { return nil }
        self = language
    }
}

// MARK: - Detection

public extension DictationLanguage {
    /// The language of one transcript.
    ///
    /// A language the user picked is taken at their word. In Auto, English and French — the
    /// two this app is used in — are told apart by function words, which works on a single
    /// short sentence where statistical recognisers guess; anything else goes to
    /// `NLLanguageRecognizer`, limited to the languages above. When neither is confident the
    /// answer is `fallback` (the system language, in practice).
    static func detect(
        _ text: String,
        selected: DictationLanguage,
        fallback: DictationLanguage
    ) -> DictationLanguage {
        guard selected == .auto else { return selected }

        var french = 0
        var english = 0
        for word in markerWords(text) {
            if frenchMarkers.contains(word) { french += 1 }
            if englishMarkers.contains(word) { english += 1 }
        }
        // Decisive only with two hits and a clear lead: "le" alone, or "on" in either
        // language, proves nothing.
        if french >= 2, french >= english * 2 { return .french }
        if english >= 2, english >= french * 2 { return .english }

        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = spoken.map { NLLanguage($0.rawValue) }
        recognizer.processString(text)
        if let (language, probability) = recognizer.languageHypotheses(withMaximum: 1).first,
           probability >= 0.6,
           let match = DictationLanguage(rawValue: language.rawValue) {
            return match
        }
        return fallback == .auto ? .english : fallback
    }

    private static func markerWords(_ text: String) -> [Substring] {
        text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && $0 != "'" }
    }

    // Function words frequent in one language and rare in the other. Shared spellings ("on",
    // "a", "en", "plus") are left out on purpose.
    private static let frenchMarkers: Set<Substring> = [
        "le", "la", "les", "des", "est", "et", "je", "vous", "nous", "que", "qui", "pas",
        "une", "du", "c'est", "ça", "dans", "avec", "sur", "mais", "il", "elle", "cette",
        "oui", "alors", "donc", "aussi", "très", "bien", "faire", "j'ai", "pour", "euh",
        "suis", "sont", "au", "aux", "ce", "mon", "ma", "mes", "ton", "tu", "moi", "demain",
    ]
    private static let englishMarkers: Set<Substring> = [
        "the", "is", "and", "i", "you", "we", "that", "it", "to", "of", "for", "with",
        "but", "this", "yes", "so", "are", "have", "be", "not", "what", "it's", "i'm",
        "will", "can", "they", "do", "just", "my", "your", "tomorrow", "um", "uh",
    ]
}
