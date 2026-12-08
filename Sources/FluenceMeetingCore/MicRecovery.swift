import Foundation

/// FLU-153: when the meeting mic restarts after a device change.
///
/// A Bluetooth headset switches profile in about half a second, and a restart sooner reads
/// the rate mid-switch; each restart also releases the mic, which can set off the next switch.
/// So the first restart waits for the device to settle, and restarts that keep coming get
/// longer waits until the device stays put for `window` seconds. A mic that cannot start
/// is said lost after `lostAfter` failures in a row, and is still retried: the meeting goes on
/// with the call alone and takes the mic back as soon as one starts.
public struct MicRecovery: Sendable {
    /// Restarts within this many seconds count towards the next wait.
    public static let window: TimeInterval = 30
    static let delays: [TimeInterval] = [0.5, 0.5, 1, 2, 4, 8]
    /// Failed starts in a row (about 8 s) before the mic is said lost.
    public static let lostAfter = 5

    private var recent: [TimeInterval] = []
    private var failures = 0

    public init() {}

    public var isLost: Bool { failures >= Self.lostAfter }

    /// The wait before a restart asked for at `now` (seconds, any monotonic clock).
    public mutating func delay(at now: TimeInterval) -> TimeInterval {
        recent = recent.filter { now - $0 < Self.window } + [now]
        return Self.delays[min(recent.count, Self.delays.count) - 1]
    }

    public mutating func started() { failures = 0 }
    public mutating func failed() { failures += 1 }
}

/// FLU-153: the meeting panel has one notice line. A notice gives way only to one at least
/// as important, so the model download or a passing call silence never hides a lost channel.
public enum MeetingNotice {
    public static let micOnly = "Seul votre micro est enregistré : Fluence n'a pas pu capter l'audio de l'appel."
    public static let micLost = "Micro perdu : seul l'appel est enregistré."

    /// Your voice missing first, then a whole channel or audio lost, then the call falling
    /// silent; anything else (the model download) is information.
    static func rank(_ message: String) -> Int {
        if message == micLost { return 3 }
        if [micOnly, TapWatchdog.permissionNotice, DroppedAudio.notice(blocks: 1)].contains(message) { return 2 }
        if message == TapWatchdog.callLostNotice { return 1 }
        return 0
    }

    public static func replaces(_ current: String?, with new: String) -> Bool {
        current.map { rank(new) >= rank($0) } ?? true
    }
}
