import Foundation

/// FLU-152: says when the meeting's microphone channel is dead.
///
/// A muted input, or the built-in mic of a MacBook with its lid closed, delivers digital
/// zeros: the meeting then records nothing of « Vous » and nobody notices before the end.
/// FLU-153: a headset mic with noise suppression sends near-silence whenever its user only
/// listens, so quiet alone is not dead. The watch warns when the device has not been heard
/// once since it opened (wrong, muted or lid-closed mic), or sends exact zeros (muted,
/// stopped engine) — 20 s either way.
/// Fed once a second with the loudest sample since the last call.
public struct SilentMicWatch: Sendable {
    /// -60 dBFS, as a sample peak: what proves a freshly opened mic is live. A live mic's own
    /// noise peaks well above it even in a quiet room (around -50 dBFS, `AudioLevel.floor`).
    public static let threshold: Float = 0.001
    /// Seconds of silence before saying so: longer than a pause in a call.
    public static let delay: TimeInterval = 20

    /// The pill's tooltip; the panel's mic row already names the device and says « Aucun son ».
    public static func notice(device: String?) -> String {
        "Aucun son \(device.map { "de « \($0) »" } ?? "du micro") : choisissez un autre micro."
    }

    private var openedAt: TimeInterval
    private var heardSinceOpen = false
    /// Last time anything but exact zeros arrived.
    private var lastSignal: TimeInterval
    public private(set) var isSilent = false

    /// - Parameter start: meeting time the capture started.
    public init(start: TimeInterval = 0) {
        openedAt = start
        lastSignal = start
    }

    /// The mic now records from another device: it has to be heard again.
    public mutating func deviceOpened(at now: TimeInterval) {
        self = Self(start: now)
    }

    /// - Parameters:
    ///   - peak: the loudest absolute sample on the mic since the last call, 0 if none arrived.
    ///   - now: meeting time.
    public mutating func update(peak: Float, at now: TimeInterval) {
        if peak >= Self.threshold { heardSinceOpen = true }
        if peak > 0 { lastSignal = now }
        isSilent = (!heardSinceOpen && now - openedAt >= Self.delay) || now - lastSignal >= Self.delay
    }
}
