/// Which microphone records when the choice is left on « Automatique » (FLU-153, Clément's
/// decision 1). A microphone chosen by name always wins while it is plugged in.
///
/// Dictation never pushes a Bluetooth headset that plays music into its call profile when a
/// good microphone is at hand: opening a headset's mic muffles the music and changes the rate
/// under the capture. A meeting records the mic the call app uses, so « Vous » hears what the
/// call hears. Inputs are as Core Audio lists them; device names never reach this rule.
public enum MicrophoneRouting {
    public struct Input: Equatable, Sendable {
        public let uid: String
        /// `kAudioDevicePropertyTransportType`.
        public let transport: UInt32
        /// Some process records from it now (`kAudioDevicePropertyDeviceIsRunningSomewhere`):
        /// a headset is then already in its call profile.
        public let inUseElsewhere: Bool

        public init(uid: String, transport: UInt32, inUseElsewhere: Bool = false) {
            self.uid = uid
            self.transport = transport
            self.inUseElsewhere = inUseElsewhere
        }
    }

    /// Why a device was picked, for the log (never a device name).
    public enum Reason: String, Sendable {
        /// Picked by name in Réglages or a menu.
        case chosen
        /// The Mac's own input, which is not a headset.
        case system
        /// A headset another app already holds in its call profile.
        case headsetInCall
        /// A USB, Thunderbolt… microphone or webcam.
        case wired
        /// The Mac's microphone, its lid open.
        case builtIn
        /// Nothing better: the system input, even a headset.
        case fallback
        /// The microphone the call app records from.
        case callApp
        /// No input at all.
        case none
    }

    public struct Route: Equatable, Sendable {
        public let uid: String?
        public let reason: Reason

        public init(uid: String?, reason: Reason) {
            self.uid = uid
            self.reason = reason
        }
    }

    /// Dictation: the system input unless it is a headset (or the Mac's mic, lid closed); then
    /// (a) a headset already in a call, (b) a wired microphone, (c) the Mac's microphone with
    /// its lid open, (d) the system input — or, when that is the muted Mac mic, a headset.
    /// Virtual, aggregate and phone inputs are used only as the system input.
    public static func dictation(selectedUID: String, inputs: [Input], systemDefaultUID: String?, lidClosed: Bool) -> Route {
        if let chosen = chosen(selectedUID, inputs) { return chosen }
        let system = inputs.first { $0.uid == systemDefaultUID }
        let muted = system.map { $0.transport == builtIn && lidClosed } ?? false
        if let system, !bluetooth.contains(system.transport), !muted { return Route(uid: system.uid, reason: .system) }

        let headsets = inputs.filter { bluetooth.contains($0.transport) }
        if let inCall = headsets.first(where: \.inUseElsewhere) { return Route(uid: inCall.uid, reason: .headsetInCall) }
        if let mic = inputs.first(where: { wired.contains($0.transport) }) { return Route(uid: mic.uid, reason: .wired) }
        if !lidClosed, let mac = inputs.first(where: { $0.transport == builtIn }) { return Route(uid: mac.uid, reason: .builtIn) }
        if muted, let headset = headsets.first { return Route(uid: headset.uid, reason: .fallback) }
        return Route(uid: systemDefaultUID, reason: systemDefaultUID == nil ? .none : .fallback)
    }

    /// A meeting: the first input the call app's processes record from (`callAppUIDs`, from
    /// Core Audio's process objects), else the system input.
    public static func meeting(selectedUID: String, inputs: [Input], systemDefaultUID: String?, callAppUIDs: [String]) -> Route {
        if let chosen = chosen(selectedUID, inputs) { return chosen }
        if let uid = callAppUIDs.first(where: { uid in inputs.contains { $0.uid == uid } }) {
            return Route(uid: uid, reason: .callApp)
        }
        return Route(uid: systemDefaultUID, reason: systemDefaultUID == nil ? .none : .system)
    }

    private static func chosen(_ selectedUID: String, _ inputs: [Input]) -> Route? {
        MicrophoneAvailability.state(selectedUID: selectedUID, availableUIDs: inputs.map(\.uid)) == .present
            ? Route(uid: selectedUID, reason: .chosen) : nil
    }

    // `kAudioDeviceTransportType…` codes: FluenceCore does not import Core Audio.
    private static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static let builtIn = code("bltn")
    private static let bluetooth: Set<UInt32> = [code("blue"), code("blea")]
    /// USB, FireWire, PCI, Thunderbolt, HDMI, DisplayPort, AVB.
    private static let wired: Set<UInt32> = Set(["usb ", "1394", "pci ", "thun", "hdmi", "dprt", "eavb"].map(code))
}
