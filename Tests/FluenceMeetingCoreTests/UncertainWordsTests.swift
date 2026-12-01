import Foundation
import Testing

@testable import FluenceMeetingCore

/// FLU-158: the rule that greys a word, measured on 4 meetings (25 080 words): below 0.40 it
/// flagged 2.5 % of the words, 84 % of them really wrong.
struct UncertainWordsTests {
    static func segment(_ words: [Word], text: String? = nil) -> TranscriptSegment {
        TranscriptSegment(source: .system, speakerID: "S1", start: 0, end: 1,
                          text: text ?? words.map(\.text).joined(separator: " "), words: words)
    }

    static func word(_ text: String, _ confidence: Float?) -> Word {
        Word(text: text, start: 0, end: 0.1, confidence: confidence)
    }

    @Test func thresholdIsTheMeasuredOne() {
        #expect(UncertainWords.threshold == 0.40)
        #expect(UncertainWords.isUncertain(Self.word("Kerbra", 0.39)))
        #expect(!UncertainWords.isUncertain(Self.word("Kerbra", 0.40)))
        #expect(!UncertainWords.isUncertain(Self.word("Kerbra", 0.9)))
    }

    @Test func wordsWithoutConfidenceAreNeverFlagged() {
        // Imported meetings and cloud words carry none.
        #expect(!UncertainWords.isUncertain(Self.word("Kerbra", nil)))
        #expect(!UncertainWords.isUncertain(Self.word("Kerbra", .nan)))
        #expect(UncertainWords.flags(in: Self.segment([Self.word("Kerbra", nil)])) == nil)
    }

    @Test func flagsOneEntryPerWord() {
        let segment = Self.segment([Self.word("devis", 0.9), Self.word("de", 0.95), Self.word("Dupont,", 0.2), Self.word("on", 0.8)])
        #expect(UncertainWords.flags(in: segment) == [false, false, true, false])
        #expect(UncertainWords.count(in: [segment, segment]) == 2)
    }

    @Test func noFlagWhenTheWordsNoLongerSpellTheText() {
        // A dictionary fix or a hand edit changed the text after the words were built.
        let words = [Self.word("Kerbra", 0.2), Self.word("valide", 0.9)]
        #expect(UncertainWords.flags(in: Self.segment(words, text: "Kerbrat valide")) == nil)
        #expect(UncertainWords.flags(in: Self.segment([], text: "Bonjour")) == nil)
        #expect(UncertainWords.count(in: [Self.segment(words, text: "Kerbrat valide")]) == 0)
    }

    @Test func noFlagsWhenEveryWordIsSure() {
        #expect(UncertainWords.flags(in: Self.segment([Self.word("Bonjour", 0.9)])) == nil)
    }

    @Test func aMergedNumberKeepsItsLowestConfidence() {
        // FLU-159 merges « vingt et un » into one word: it must stay flaggable.
        let merged = MeetingNumbers.words([Self.word("vingt", 0.9), Self.word("et", 0.3), Self.word("un", 0.9), Self.word("jours", 0.9)])
        #expect(merged.first?.text == "21")
        #expect(merged.first.map(UncertainWords.isUncertain) == true)
    }
}
