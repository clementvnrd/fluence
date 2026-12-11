import FluenceCore
import Foundation

/// Raw speech-to-text keeps its fillers, has little or no punctuation and still carries the
/// speaker's spoken self-corrections; this pass sits between the engine and the typing.
/// The built-in levels run inline in `DictationPipeline`; this is for the test doubles
/// injected through it.
protocol TextFormatter: Sendable {
    func format(_ raw: String) async -> String
}

/// Hands the engine's text back as it came, only trimmed: raw output to set beside a cleanup.
struct PassthroughFormatter: TextFormatter {
    func format(_ raw: String) async -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
