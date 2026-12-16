import Foundation
import UniformTypeIdentifiers

/// An audio or video file imported as a meeting (FLU-158): transcribed on the Mac, then the
/// same draft and save as a transcript (`TranscriptImport`).
public enum AudioImport {
    /// shortcut: the decoded file stays in memory (~115 MB an hour as 16-bit), so the cap
    /// keeps it under half a gigabyte; read it back from disk if longer files are asked for.
    public static let longest: TimeInterval = 4 * 3600

    /// Whether a picked or dropped file is sound or video rather than a transcript. AVFoundation
    /// reads m4a, mp3, wav, aiff, caf, flac, Ogg Opus (WhatsApp) and the sound of mp4 / mov;
    /// anything else of the family fails there with a short line.
    public static func isAudio(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .audiovisualContent) == true
    }

    /// Transcribed segments, attributed `S1…Sn` (or `Speaker.othersID` when no voice was told
    /// apart), as a transcript whose speakers read « Intervenant n » in the draft's picker.
    public static func transcript(_ segments: [TranscriptSegment]) -> ImportedTranscript {
        ImportedTranscript(format: .audio, turns: segments.map {
            .init(
                speaker: $0.speakerID == Speaker.othersID ? nil : Speaker(id: $0.speakerID).frenchDisplayName,
                start: $0.start,
                end: $0.end,
                text: $0.text,
                words: $0.words
            )
        })
    }
}
