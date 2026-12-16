import Foundation
import Testing

@testable import FluenceMeetingCore

/// FLU-158: an audio file imported as a meeting.
struct AudioImportTests {
    @Test("audio and video files go to transcription, transcripts are read as text")
    func audioFiles() {
        for name in ["memo.m4a", "a.mp3", "a.wav", "a.aiff", "a.caf", "a.flac", "whatsapp.opus", "a.ogg", "call.mp4", "call.mov"] {
            #expect(AudioImport.isAudio(URL(fileURLWithPath: "/tmp/" + name)), "\(name)")
        }
        for name in ["notes.txt", "zoom.vtt", "a.srt", "a.md", "no-extension"] {
            #expect(!AudioImport.isAudio(URL(fileURLWithPath: "/tmp/" + name)), "\(name)")
        }
    }

    @Test("files up to 4 hours are taken")
    func longest() {
        #expect(AudioImport.longest == 4 * 3600)
    }

    @Test("diarized voices become « Intervenant n » for the picker; the meeting keeps them unnamed, and the words")
    func voices() {
        let word = Word(text: "Bonjour", start: 1, end: 1.4, confidence: 0.3)
        let segments = [
            TranscriptSegment(source: .system, speakerID: "S1", start: 1, end: 2, text: "Bonjour.", words: [word]),
            TranscriptSegment(source: .system, speakerID: "S2", start: 3, end: 4, text: "Salut."),
            TranscriptSegment(source: .system, speakerID: Speaker.othersID, start: 5, end: 6, text: "Oui."),
        ]
        let transcript = AudioImport.transcript(segments)

        #expect(transcript.format == .audio)
        #expect(transcript.isTimed)
        #expect(transcript.speakers == ["Intervenant 1", "Intervenant 2"])
        #expect(transcript.turns.map(\.speaker) == ["Intervenant 1", "Intervenant 2", nil])

        let meeting = TranscriptImport.meeting(from: transcript, title: "T", startedAt: Date(), me: "Intervenant 2")
        #expect(meeting.speakers.map(\.id) == [Speaker.meID, "S1", "S2"])
        #expect(meeting.speakers.dropFirst().allSatisfy { $0.isUnnamed })
        #expect(meeting.speakers.first?.name == nil)
        #expect(meeting.segments.map(\.speakerID) == ["S1", Speaker.meID, "S2"])
        #expect(meeting.segments.map(\.source) == [.system, .microphone, .system])
        #expect(meeting.segments.first?.words == [word])
        #expect(meeting.segments.map(\.end) == [2, 4, 6])
    }
}
