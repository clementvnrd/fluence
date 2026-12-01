import Foundation
import Testing

@testable import FluenceNotesCore

/// FLU-158: uncertain words carry « [?] » in the export, with one legend line.
struct UncertainMarkdownTests {
    static func render(_ lines: [TranscriptLine], language: NotesLanguage = .french) -> String {
        MarkdownRenderer.render(MarkdownMeeting(
            title: "Point", startedAt: MarkdownTests.date, duration: 60, participants: [], language: language,
            notes: nil, userNotes: "", transcript: lines, timeZone: MarkdownTests.paris
        ))
    }

    static func transcript(_ markdown: String) -> String {
        String(markdown.components(separatedBy: "## Transcription\n\n").last ?? "")
    }

    @Test func markerFollowsTheWordBeforeItsPunctuation() {
        let line = TranscriptLine(start: 261, speaker: "Camille", text: "Il reste le devis de Dupont, on attend.", uncertainWords: [5])
        #expect(Self.transcript(Self.render([line])) == """
            **[04:21] Camille:** Il reste le devis de Dupont [?], on attend.

            _[?] : mot incertain, à vérifier._

            """)
    }

    @Test func markerIsAddedAfterEscaping() {
        let line = TranscriptLine(start: 0, speaker: "Vous", text: "le fichier ship_it et Kerbra", uncertainWords: [2, 4])
        #expect(Self.transcript(Self.render([line])).hasPrefix("**[00:00] Vous:** le fichier ship\\_it [?] et Kerbra [?]\n\n_[?] :"))
    }

    @Test func aWordOfPunctuationOnlyGetsTheMarkerAfterIt() {
        let line = TranscriptLine(start: 0, speaker: "Vous", text: "déjà ?", uncertainWords: [1])
        #expect(Self.transcript(Self.render([line])).hasPrefix("**[00:00] Vous:** déjà ? [?]\n"))
    }

    @Test func noLegendWithoutUncertainWords() {
        let markdown = Self.render([TranscriptLine(start: 0, speaker: "Vous", text: "Bonjour [à tous].")])
        #expect(!markdown.contains("[?]"))
        #expect(Self.transcript(markdown) == "**[00:00] Vous:** Bonjour \\[à tous\\].\n")
    }

    @Test func legendInEnglish() {
        let markdown = Self.render([TranscriptLine(start: 0, speaker: "You", text: "Hi Kerbra", uncertainWords: [1])], language: .english)
        #expect(markdown.hasSuffix("Hi Kerbra [?]\n\n_[?]: uncertain word, to check._\n"))
    }

    @Test func outOfRangeIndicesAreIgnored() {
        let line = TranscriptLine(start: 0, speaker: "Vous", text: "Bonjour", uncertainWords: [3])
        #expect(!Self.render([line]).contains("[?]"))
    }

    @Test func theNotesPromptStaysUnmarked() {
        let line = TranscriptLine(start: 0, speaker: "Vous", text: "Il reste Dupont.", uncertainWords: [2])
        #expect(line.rendered == "[00:00] Vous: Il reste Dupont.")
    }
}
