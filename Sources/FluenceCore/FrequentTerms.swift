import Foundation

/// What is left of « Apprendre les termes fréquents » (FLU-88, removed in FLU-158): spotting the
/// dictionary terms it most likely added by mistake, so the Dictionnaire page can offer to remove them.
public enum FrequentTerms {
    /// An everyday word, or a hyphenated one built on an everyday word (« peut-être », « Est-ce »).
    static func isOrdinary(_ word: String) -> Bool {
        word.split(separator: "-").contains { EditLearner.isCommon(String($0)) }
    }

    /// A dictionary term that was most likely learned by mistake (FLU-88): it ends a sentence
    /// (« demain. »), or it is an everyday word or pronoun (« Merci », « Je », « peut-être »).
    /// Only ever shown to the user, who decides.
    public static func isSuspect(_ term: String) -> Bool {
        guard let last = term.last else { return false }
        return ".,;:!?…".contains(last) || isOrdinary(term)
    }
}
