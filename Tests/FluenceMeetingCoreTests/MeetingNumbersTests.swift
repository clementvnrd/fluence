import Foundation
import Testing

@testable import FluenceMeetingCore

/// Runs the contract in `meeting-number-vectors.json`, beside this file (FLU-159).
struct MeetingNumbersTests {
    struct Vectors: Decodable {
        let version: Int
        let text: [TextCase]
        let words: [WordsCase]
    }

    struct TextCase: Decodable {
        let name: String
        let input: String
        let output: String
    }

    struct VectorWord: Decodable {
        let text: String
        let start: Double
        let end: Double
        var word: Word { Word(text: text, start: start, end: end) }
    }

    struct WordsCase: Decodable {
        let name: String
        let input: [VectorWord]
        let output: [VectorWord]
    }

    static func load() throws -> Vectors {
        let url = try #require(Bundle.module.url(forResource: "meeting-number-vectors", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    @Test("segment text gets its numbers as digits, as contracted")
    func text() throws {
        let vectors = try Self.load()
        #expect(vectors.version == 1)
        #expect(vectors.text.count >= 30)
        for testCase in vectors.text {
            let once = MeetingNumbers.text(testCase.input)
            #expect(once == testCase.output, "\(testCase.name)")
            #expect(MeetingNumbers.text(once) == once, "\(testCase.name): twice")
        }
    }

    @Test("words merge into one number word spanning their times")
    func words() throws {
        for testCase in try Self.load().words {
            let actual = MeetingNumbers.words(testCase.input.map(\.word))
            #expect(actual == testCase.output.map(\.word), "\(testCase.name)")
            // The words and the text they make agree.
            #expect(actual.map(\.text).joined(separator: " ")
                == MeetingNumbers.text(testCase.input.map(\.text).joined(separator: " ")), "\(testCase.name): text")
        }
    }

    @Test("a merged word keeps the lowest confidence")
    func confidence() {
        let words = [Word(text: "deux", start: 0, end: 0.2, confidence: 0.9), Word(text: "mille", start: 0.2, end: 0.4, confidence: 0.5)]
        #expect(MeetingNumbers.words(words) == [Word(text: "2000", start: 0, end: 0.4, confidence: 0.5)])
    }
}
