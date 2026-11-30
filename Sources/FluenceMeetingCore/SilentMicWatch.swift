import Foundation

/// FLU-152: says when the meeting's microphone channel carries only near-silence.
///
/// A muted input, or the built-in mic of a MacBook with its lid closed, delivers digital
/// zeros: the meeting then records nothing of « Vous » and nobody notices before the end.
/// Fed once a second with the loudest sample since the last call.
public struct SilentMicWatch: Sendable {
    /// -60 dBFS, as a sample peak. A live mic's own noise peaks well above it even in a quiet
    /// room (around -50 dBFS, `AudioLevel.floor`); a muted one sits far below.
    public static let threshold: Float = 0.001
    /// Seconds of near-silence before saying so: longer than a pause in a call.
    public static let delay: TimeInterval = 20
    public static let notice = "Aucun son du micro : vérifiez le micro choisi dans Réglages."

    private var lastSound: TimeInterval
    public private(set) var isSilent = false

    /// - Parameter start: meeting time the capture started.
    public init(start: TimeInterval = 0) {
        lastSound = start
    }

    /// - Parameters:
    ///   - peak: the loudest absolute sample on the mic since the last call, 0 if none arrived.
    ///   - now: meeting time.
    public mutating func update(peak: Float, at now: TimeInterval) {
        if peak >= Self.threshold { lastSound = now }
        isSilent = now - lastSound >= Self.delay
    }
}
