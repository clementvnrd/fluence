import Foundation

/// FLU-32: what to do with a meeting found interrupted at launch (its recording marker
/// still there). Every attempt is counted on disk before it starts, so a crash inside the
/// final pass counts too and cannot repeat at every launch.
public enum RecoveryPlan {
    public static let maxAttempts = 2

    public enum Decision: Equatable, Sendable {
        /// Run the final pass again; `number` is this attempt's count, to write first.
        case attempt(number: Int)
        /// Leave the files as they are. `announce` is true once, the first time.
        case giveUp(announce: Bool)
    }

    public static func decide(previousAttempts: Int) -> Decision {
        let done = max(0, previousAttempts)
        if done < maxAttempts { return .attempt(number: done + 1) }
        return .giveUp(announce: done == maxAttempts)
    }

    /// The count written after announcing, so the next launch stays quiet.
    public static let announcedCount = maxAttempts + 1
}

/// FLU-32: when to rebuild a system-audio tap that went silent while the meeting app plays.
/// The first rebuild comes as soon as five seconds of silence are seen; then the waits
/// double, 5, 10, 20, 40 s, and stay at 60 s, for as long as the silence lasts: a call can
/// last hours, and a tap that comes back late is worth more than one given up on.
///
/// FLU-153: only sound held for `sustainedSignal` seconds ends a silence (a fresh tap can give
/// a one-second blip and go quiet again), and a global tap gets `globalRebuildLimit` rebuilds
/// per silence: « something plays » then means any app holding the output open, often silent.
///
/// FLU-153 (area 2): a tap whose IOProc never runs while the app plays gets no audio at all, and
/// rebuilding the same tap changes nothing: it is widened instead (bundle IDs → processes →
/// global). A new output, rate or tap format rebuilds the tap once the route has settled.
public struct TapWatchdog: Sendable {
    /// Silence on the tap, while the app plays, before anything is done.
    public static let silenceThreshold: TimeInterval = 5
    /// Seconds of uninterrupted sound that end a silence and reset the waits.
    public static let sustainedSignal: TimeInterval = 3
    /// Rebuilds of a global tap within one silence.
    public static let globalRebuildLimit = 3
    /// Sound heard within this many seconds counts as uninterrupted (the watchdog ticks every second).
    static let soundGap: TimeInterval = 1.5
    /// Seconds without a single IO callback, while the source plays, before the tap is widened.
    public static let noIOThreshold: TimeInterval = 3
    /// Seconds the route must stay quiet before the tap is rebuilt on it (Bluetooth posts
    /// several changes while it switches profile).
    public static let routeSettle: TimeInterval = 1

    /// Shown with a button to System Settings; the full path is in the button's help.
    public static let permissionNotice = "Fluence n'entend pas l'appel."

    public enum Decision: Equatable, Sendable {
        case wait
        /// Rebuild the tap, and show `notice` if there is one.
        case rebuild(notice: String?)
        /// Sound held after a rebuild: a watchdog message can go.
        case recovered
        /// No audio reaches the tap at all: rebuild it one scope wider.
        case widen
    }

    private let isGlobal: Bool
    private var lastRebuild: TimeInterval?
    private var rebuilds = 0
    private var soundSince: TimeInterval?
    private var routeChangedAt: TimeInterval?
    /// A tap carried sound, in this meeting or ever on this Mac: the permission is granted.
    private var heardOnce: Bool
    private var warnedPermission = false

    /// - Parameters:
    ///   - global: the tap listens to every app but Fluence (no meeting app known).
    ///   - heardOnThisMac: a tap already carried sound on this Mac, so the permission was granted.
    public init(global: Bool, heardOnThisMac: Bool = false) {
        isGlobal = global
        heardOnce = heardOnThisMac
    }

    /// Fed once a second with the tap in use; `sourcePlaying` is only read during a silence.
    /// - Parameters:
    ///   - routeChanged: the default output, the aggregate's rate or the tap's format changed
    ///     since the last call.
    ///   - secondsSinceCallback: since the tap's IOProc last ran (since its start if never).
    ///   - canWiden: the tap in use is narrower than a global tap.
    public mutating func update(
        at now: TimeInterval,
        secondsSinceSignal: TimeInterval,
        everHadSignal: Bool,
        sourcePlaying: @autoclosure () -> Bool,
        routeChanged: Bool = false,
        secondsSinceCallback: TimeInterval = 0,
        canWiden: Bool = false
    ) -> Decision {
        if everHadSignal { heardOnce = true }
        soundSince = everHadSignal && secondsSinceSignal < Self.soundGap ? (soundSince ?? now) : nil

        // A route change is not a failure: one quiet rebuild once it settles, and the waits start over.
        if routeChanged { routeChangedAt = now }
        if let changed = routeChangedAt {
            guard now - changed >= Self.routeSettle else { return .wait }
            routeChangedAt = nil
            rebuilds = 0
            lastRebuild = nil
            return .rebuild(notice: nil)
        }
        if canWiden, secondsSinceCallback >= Self.noIOThreshold, sourcePlaying() { return .widen }

        guard secondsSinceSignal >= Self.silenceThreshold, sourcePlaying() else {
            guard rebuilds > 0, let soundSince, now - soundSince >= Self.sustainedSignal else { return .wait }
            rebuilds = 0
            lastRebuild = nil
            return .recovered
        }
        if isGlobal, rebuilds >= Self.globalRebuildLimit { return .wait }
        guard Self.isRebuildDue(silentFor: secondsSinceSignal, sinceLastRebuild: lastRebuild.map { now - $0 }, rebuilds: rebuilds) else {
            return .wait
        }
        lastRebuild = now
        rebuilds += 1
        // The first rebuild usually works unnoticed; say something only when it did not.
        guard rebuilds >= 2 else { return .rebuild(notice: nil) }
        // Original and rebuilt taps both silent while the source plays: most likely refused.
        // Not for a global tap, whose « source » is any app holding its output open.
        if !heardOnce, !isGlobal {
            defer { warnedPermission = true }
            return .rebuild(notice: warnedPermission ? nil : Self.permissionNotice)
        }
        return .rebuild(notice: isGlobal ? nil : Self.notice(nextTryIn: Self.delay(afterRebuilds: rebuilds)))
    }

    /// Wait after the `rebuilds`-th rebuild before the next one.
    public static func delay(afterRebuilds rebuilds: Int) -> TimeInterval {
        guard rebuilds > 0 else { return 0 }
        return min(60, 5 * pow(2, Double(min(rebuilds, 8) - 1)))
    }

    /// - Parameters:
    ///   - silentFor: seconds since the tap last carried sound.
    ///   - sinceLastRebuild: seconds since the last rebuild; `nil` if none in this silence.
    ///   - rebuilds: rebuilds already made during this silence.
    public static func isRebuildDue(silentFor: TimeInterval, sinceLastRebuild: TimeInterval?, rebuilds: Int) -> Bool {
        guard silentFor >= silenceThreshold else { return false }
        guard let sinceLastRebuild else { return true }
        return sinceLastRebuild >= delay(afterRebuilds: rebuilds)
    }

    /// The message while the call's sound is missing, after a rebuild did not bring it back.
    public static func notice(nextTryIn seconds: TimeInterval) -> String {
        "Le son de l'appel est coupé. Fluence réessaie dans \(Int(seconds.rounded()))\u{00A0}s ; votre micro continue d'être enregistré."
    }
}

/// FLU-32: a meeting's audio blocks wait in a bounded queue for transcription. When the
/// queue is full the oldest blocks are dropped; that is said, never hidden.
public enum DroppedAudio {
    public static func notice(blocks: Int) -> String? {
        guard blocks > 0 else { return nil }
        return "La transcription prend du retard : une partie de l'audio n'a pas pu être gardée."
    }
}
