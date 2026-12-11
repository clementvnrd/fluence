import Foundation
import Testing

@testable import FluenceCore

/// FLU-88: « Apprendre les termes fréquents » (removed, FLU-158) filled the dictionary with
/// « prêt. », « Je », « peut-être »…; the Dictionnaire page still offers to remove them.
struct FrequentTermsTests {
    @Test func suspectEntries() {
        for junk in ["prêt.", "demain.", "Vas-y.", "aujourd'hui.", "plus.", "Je", "On", "Merci", "peut-être", "Est-ce"] {
            #expect(FrequentTerms.isSuspect(junk), "\(junk) looks learned by mistake")
        }
        for real in ["Claude", "SwiftUI", "Next.js", "CI/CD", "Jean-Luc", "API", "C#", "Wi-Fi"] {
            #expect(!FrequentTerms.isSuspect(real), "\(real) is a real term")
        }
    }
}
