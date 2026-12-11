import Foundation

/// How much the cleanup pass may change what was said. Moyen and Élevé (Apple's on-device
/// model) were removed on Clément's decision (FLU-158): only Aucun and Léger remain.
public enum CleanupLevel: String, CaseIterable, Sendable, Codable {
    /// The engine's words as heard. Only the dictionary runs.
    case none
    /// Deterministic rules: fillers, spoken punctuation, spacing, capitals, final full stop.
    case light

    /// The level stored under `cleanupLevel`, nil when nothing usable is stored. The removed
    /// « medium » and « high » both started with Light, so they read as Light (FLU-158).
    public static func stored(_ raw: String?) -> CleanupLevel? {
        raw == "medium" || raw == "high" ? .light : raw.flatMap(CleanupLevel.init(rawValue:))
    }

    /// Where the level comes from when nothing is stored under the level's own key.
    ///
    /// Before levels existed there was the `cleanupEnabled` switch (default on): off → None,
    /// on → Light. Its companion `smartCleanup` led to Medium, which is gone (FLU-158).
    public static func migrated(cleanupEnabled: Bool?) -> CleanupLevel {
        cleanupEnabled ?? true ? .light : .none
    }
}
