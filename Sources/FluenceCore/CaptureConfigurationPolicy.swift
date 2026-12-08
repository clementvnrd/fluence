import Foundation

/// When a configuration-change notification from the audio engine is a real problem (FLU-62).
///
/// Choosing a microphone makes the engine post this notification while it is already running
/// on the format the tap was installed with. Treating every one as a failure rebuilt the engine,
/// which chose the microphone again, which posted it again, until the capture gave up with « le
/// micro changeait sans cesse » and delivered no audio at all.
public enum CaptureConfigurationPolicy {
    public struct Format: Equatable, Sendable {
        public let sampleRate: Double
        public let channelCount: Int

        public init(sampleRate: Double, channelCount: Int) {
            self.sampleRate = sampleRate
            self.channelCount = channelCount
        }
    }

    /// - Parameters:
    ///   - isRunning: the engine is still running after the notification.
    ///   - installed: the format the tap was installed with.
    ///   - current: the input's real format now.
    /// - Returns: true when capture has to be started again: the engine stopped, or the device
    ///   changed rate or channel count under the tap (a Bluetooth headset switching profile).
    public static func needsRecovery(isRunning: Bool, installed: Format?, current: Format) -> Bool {
        guard isRunning, let installed else { return true }
        return installed != current
    }

    /// How long the input's format must hold still before the tap goes back on. Measured on
    /// AirPods Max (2026-12-08 13:44): a headset changes profile 0.4–0.6 s after its mic opens
    /// or closes, so a restart sooner reads the rate mid-switch, and its own stop sets off the
    /// next switch (FLU-153).
    public static let settle: TimeInterval = 0.5

    /// Restarts in a row with no audio between them before the device counts as flapping.
    public static let maximumSilentRestarts = 3

    /// One capture's recoveries: when the input has settled, and whether it is flapping.
    public struct Recovery: Sendable {
        private var silentRestarts = 0
        private var format: Format?
        private var changedAt: TimeInterval = 0

        public init() {}

        /// A restart is due. `heard`: audio arrived since the last one, which resets the count.
        /// - Returns: false once restarts kept getting no audio: the device is flapping.
        public mutating func restart(heard: Bool) -> Bool {
            silentRestarts = heard ? 1 : silentRestarts + 1
            return silentRestarts <= CaptureConfigurationPolicy.maximumSilentRestarts
        }

        /// The engine posted a change at `now`: the wait for a stable input starts over.
        public mutating func changed(at now: TimeInterval) {
            changedAt = now
        }

        /// The input read `current` at `now`.
        /// - Returns: nil when it has held for `settle` (install with it now), else how long to
        ///   wait before reading it again.
        public mutating func wait(_ current: Format, at now: TimeInterval) -> TimeInterval? {
            if current != format {
                format = current
                changedAt = now
            }
            let remaining = CaptureConfigurationPolicy.settle - (now - changedAt)
            return remaining > 0.001 ? remaining : nil
        }
    }
}
