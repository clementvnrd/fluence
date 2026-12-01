import Foundation

/// Words the recogniser was unsure of, greyed in the transcript and marked « [?] » in the
/// export (FLU-158).
///
/// Measured on 4 real meetings (25 080 words) with the lowest token confidence, which is what
/// `WordBuilder` stores in `Word.confidence`: below 0.40 flags 2.5 % of the words and 84 % of
/// those are really wrong (95 % on names). The flags still miss most errors, so an unflagged
/// word is not a checked one.
public enum UncertainWords {
    public static let threshold: Float = 0.40

    /// A word with no confidence (imported meetings, cloud words) is never uncertain.
    public static func isUncertain(_ word: Word) -> Bool {
        guard let confidence = word.confidence else { return false }
        return confidence < threshold
    }

    /// One flag per word of the segment's text split at spaces, or nil when no word is uncertain
    /// or when its words no longer spell its text (a dictionary fix or an edit changed it): such a
    /// line is shown and exported plain.
    public static func flags(in segment: TranscriptSegment) -> [Bool]? {
        guard segment.words.map(\.text).joined(separator: " ") == segment.text else { return nil }
        let flags = segment.words.map(isUncertain)
        return flags.contains(true) ? flags : nil
    }

    public static func count(in segments: [TranscriptSegment]) -> Int {
        segments.reduce(0) { $0 + (flags(in: $1)?.filter { $0 }.count ?? 0) }
    }
}
