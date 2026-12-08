import AVFoundation
import CoreAudio
import Foundation

/// The system side of a meeting: everyone else, as the meeting app plays them.
///
/// A Core Audio **process tap** (macOS 14.2+, `bundleIDs` since macOS 26) feeding a
/// private aggregate device, read by an IOProc. Permission is the "System Audio Recording
/// Only" TCC service (`NSAudioCaptureUsageDescription`), much lighter than Screen
/// Recording. Reference: insidegui/AudioCap.
///
/// - **Scope.** For a known app, the tap names the app's bundle IDs — every process of the
///   family seen in the process list at start (browsers play audio from helper processes,
///   Safari from `com.apple.WebKit.GPU`), plus the main bundle ID — with process restore
///   on, so a helper that restarts is picked up again. If that tap cannot be created the
///   same processes are tapped by object ID; failing that (or with no app: a manual
///   recording), a global tap of everything except Fluence.
/// - **Host.** The aggregate device is clocked by the built-in output, which survives
///   Bluetooth headphones switching profile or disconnecting mid-call.
/// - **Silence.** Permission denied is not an error: the tap delivers zeros. The
///   controller's watchdog compares `secondsSinceSignal` with whether the app is actually
///   playing, and rebuilds the tap or tells the user. A tap whose IOProc never runs while
///   the app plays gets no audio at all (a Safari call, 2026-12-08): it is rebuilt one
///   scope wider (`init(app:from:)`).
/// - **Route.** A new default output, aggregate rate or tap format is flagged
///   (`takeRouteChange()`); the watchdog rebuilds the tap once the route has settled.
final class SystemAudioTap: @unchecked Sendable {
    enum Failure: LocalizedError {
        case tap(OSStatus)
        case format
        case aggregate(OSStatus)
        case ioProc(OSStatus)

        var errorDescription: String? {
            switch self {
            case .tap(let status): "Impossible de capter l'audio de la réunion (\(status))."
            case .format: "Le format audio de la réunion n'est pas pris en charge."
            case .aggregate(let status): "Impossible de créer le périphérique de capture (\(status))."
            case .ioProc(let status): "Impossible de démarrer le périphérique de capture (\(status))."
            }
        }
    }

    /// What was actually tapped, for the log and the UI.
    enum Scope: String {
        case bundleIDs, processes, global

        var wider: Scope { self == .bundleIDs ? .processes : .global }
    }

    /// The UID prefix of the aggregate devices Fluence creates (the detector skips them).
    static let aggregateUIDPrefix = "io.github.clementvnrd.fluence.meeting."
    /// Set once a tap carried sound on this Mac: System Audio Recording is then granted.
    static let heardSoundKey = "systemAudioTap.heardSound"

    private let app: MeetingApp?
    private let queue = DispatchQueue(label: "fluence.meeting.tap", qos: .userInitiated)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private(set) var scope: Scope = .global
    /// The narrowest scope to try.
    private let firstScope: Scope
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    private let lock = NSLock()
    private var startedAt: UInt64 = 0
    private var lastSignal: UInt64 = 0
    private var hasEverHadSignal = false
    private var lastCallback: UInt64 = 0
    private var routeChanged = false

    init(app: MeetingApp?, from firstScope: Scope = .bundleIDs) {
        self.app = app
        self.firstScope = firstScope
    }

    /// The bundle IDs of the processes that make up the app right now.
    static func processes(of app: MeetingApp) -> [CoreAudioObjects.Process] {
        CoreAudioObjects.processes().filter { app.matches($0.bundleID) }
    }

    /// Whether the meeting app (or, for a global tap, anything but Fluence) is playing
    /// audio right now.
    func isSourcePlaying() -> Bool {
        let own = ProcessInfo.processInfo.processIdentifier
        return CoreAudioObjects.processes().contains { process in
            guard process.isRunningOutput, process.pid != own else { return false }
            return app.map { $0.matches(process.bundleID) } ?? true
        }
    }

    /// Seconds since the last non-silent block (or since start when there was none), and
    /// whether any signal has been seen since start.
    func signalStatus() -> (secondsSinceSignal: TimeInterval, everHadSignal: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let reference = hasEverHadSignal ? lastSignal : startedAt
        guard reference > 0 else { return (0, false) }
        return (MeetingAudioFormat.seconds(from: reference, to: MeetingAudioFormat.now), hasEverHadSignal)
    }

    /// Seconds since the IOProc last ran (since start when it never did).
    func secondsSinceCallback() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        let reference = lastCallback > 0 ? lastCallback : startedAt
        guard reference > 0 else { return 0 }
        return MeetingAudioFormat.seconds(from: reference, to: MeetingAudioFormat.now)
    }

    /// Whether the default output, the aggregate's rate or the tap's format changed since the last call.
    func takeRouteChange() -> Bool {
        lock.lock()
        defer { routeChanged = false; lock.unlock() }
        return routeChanged
    }

    // MARK: - Lifecycle

    func start(onAudio: @escaping @Sendable (CapturedAudio) -> Void) throws {
        try createTap()
        let format: AVAudioFormat
        do {
            try createAggregate()
            // The IOProc gets the aggregate's input stream, on the aggregate's clock; the tap's
            // own format can name another rate (Bluetooth), which would garble the call.
            format = try aggregateFormat() ?? tapFormat()
            try startIO(format: format, onAudio: onAudio)
        } catch {
            stop()
            throw error
        }
        lock.lock()
        startedAt = MeetingAudioFormat.now
        lastSignal = 0
        hasEverHadSignal = false
        lastCallback = 0
        routeChanged = false
        lock.unlock()
        listen()
        // macOS has now asked for System Audio Recording, if it ever will (FLU-45).
        AppPaths.defaults.set(true, forKey: MeetingPreparation.systemAudioAskedKey)
        // Both rates, so a mismatch (garbled remote audio) shows in the log.
        let deviceRate = CoreAudioObjects.value(aggregateID, kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) ?? 0
        Log.audio.info("system tap started (\(self.scope.rawValue, privacy: .public)) — read at \(format.sampleRate)Hz × \(format.channelCount), device \(deviceRate)Hz")
    }

    func stop() {
        // Our listeners go before the objects they listen on.
        for (object, address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
        }
        listeners = []
        lock.lock()
        let heard = hasEverHadSignal
        lock.unlock()
        if heard { AppPaths.defaults.set(true, forKey: Self.heardSoundKey) }
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Steps

    private func createTap() throws {
        let own = CoreAudioObjects.ownProcessObject
        var attempts: [(Scope, CATapDescription)] = []

        if let app, firstScope != .global {
            let processes = Self.processes(of: app)
            if firstScope == .bundleIDs {
                var bundleIDs = Set(processes.map(\.bundleID).filter { !$0.isEmpty })
                bundleIDs.insert(app.mainBundleID)

                let byBundle = CATapDescription()
                byBundle.bundleIDs = Array(bundleIDs).sorted()
                byBundle.isProcessRestoreEnabled = true
                byBundle.isMono = true
                byBundle.isMixdown = true
                byBundle.isExclusive = false
                attempts.append((.bundleIDs, byBundle))
            }

            let objects = processes.map(\.objectID)
            if !objects.isEmpty {
                attempts.append((.processes, CATapDescription(monoMixdownOfProcesses: objects)))
            }
        }
        attempts.append((.global, CATapDescription(monoGlobalTapButExcludeProcesses: own.map { [$0] } ?? [])))

        var lastStatus: OSStatus = noErr
        for (scope, description) in attempts {
            description.name = "Fluence meeting"
            description.uuid = UUID()
            description.isPrivate = true
            description.muteBehavior = .unmuted
            var id = AudioObjectID(kAudioObjectUnknown)
            lastStatus = AudioHardwareCreateProcessTap(description, &id)
            if lastStatus == noErr, id != kAudioObjectUnknown {
                tapID = id
                self.scope = scope
                return
            }
            Log.audio.error("process tap (\(scope.rawValue, privacy: .public)) failed: \(lastStatus)")
            Diagnostics.error("meeting.systemTap", code: Int(lastStatus))
        }
        throw Failure.tap(lastStatus)
    }

    private func tapFormat() throws -> AVAudioFormat {
        guard var description = CoreAudioObjects.value(tapID, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription()),
              description.mSampleRate > 0,
              let format = AVAudioFormat(streamDescription: &description)
        else { throw Failure.format }
        return format
    }

    /// The format of the aggregate's input stream (the tap's, after the sub-devices'), which is
    /// what the IOProc gets.
    private func aggregateFormat() -> AVAudioFormat? {
        let streams = CoreAudioObjects.array(aggregateID, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput,
                                             of: AudioObjectID.self, zero: 0)
        guard let stream = streams.last,
              var description = CoreAudioObjects.value(stream, kAudioStreamPropertyVirtualFormat, initial: AudioStreamBasicDescription()),
              description.mSampleRate > 0
        else { return nil }
        return AVAudioFormat(streamDescription: &description)
    }

    /// A new default output, a rate change on the aggregate or a new tap format flag the tap
    /// for a rebuild; the watchdog waits for the route to settle before doing it. Only a real
    /// change counts: the HAL also posts these when nothing moved (FLU-62), and a rebuild on
    /// those would loop.
    private func listen() {
        let (aggregate, tap) = (aggregateID, tapID)
        let baseline = Self.route(aggregate: aggregate, tap: tap)
        let mark: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, Self.route(aggregate: aggregate, tap: tap) != baseline else { return }
            self.lock.lock()
            self.routeChanged = true
            self.lock.unlock()
            Log.audio.info("system tap route changed")
        }
        let targets: [(AudioObjectID, AudioObjectPropertySelector)] = [
            (AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice),
            (aggregateID, kAudioDevicePropertyNominalSampleRate),
            (tapID, kAudioTapPropertyFormat),
        ]
        for (object, selector) in targets {
            var address = CoreAudioObjects.address(selector)
            if AudioObjectAddPropertyListenerBlock(object, &address, queue, mark) == noErr {
                listeners.append((object, address, mark))
            }
        }
    }

    /// Default output, aggregate rate and tap rate: what a rebuild would pick up anew.
    private static func route(aggregate: AudioObjectID, tap: AudioObjectID) -> [Float64] {
        [
            Float64(CoreAudioObjects.defaultOutputDevice ?? 0),
            CoreAudioObjects.value(aggregate, kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) ?? 0,
            CoreAudioObjects.value(tap, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())?.mSampleRate ?? 0,
        ]
    }

    private func createAggregate() throws {
        guard let tapUID = CoreAudioObjects.string(tapID, kAudioTapPropertyUID) else { throw Failure.format }
        let host = CoreAudioObjects.builtInOutputDevice ?? CoreAudioObjects.defaultOutputDevice
        let hostUID = host.flatMap(CoreAudioObjects.uid)

        var description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Fluence meeting capture",
            kAudioAggregateDeviceUIDKey: Self.aggregateUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: tapUID],
            ],
        ]
        if let hostUID {
            description[kAudioAggregateDeviceMainSubDeviceKey] = hostUID
            description[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: hostUID]]
        }

        var id = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &id)
        guard status == noErr, id != kAudioObjectUnknown else { throw Failure.aggregate(status) }
        aggregateID = id
    }

    private func startIO(format: AVAudioFormat, onAudio: @escaping @Sendable (CapturedAudio) -> Void) throws {
        guard let converter = PCMConverter(from: format) else { throw Failure.format }
        let signal = SignalMeter(owner: self)

        var procID: AudioDeviceIOProcID?
        var status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, inputData, inputTime, _, _ in
            signal.noteCallback()
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: inputData, deallocator: nil),
                  buffer.frameLength > 0
            else { return }
            let samples = converter.convert(buffer)
            guard !samples.isEmpty else { return }

            let time = inputTime.pointee
            let hostTime = time.mFlags.contains(.hostTimeValid)
                ? time.mHostTime
                : MeetingAudioFormat.hostTime(MeetingAudioFormat.now, minus: Double(buffer.frameLength) / format.sampleRate)
            signal.observe(samples, at: hostTime)
            onAudio(CapturedAudio(samples: samples, hostTime: hostTime, source: .system))
        }
        guard status == noErr, let procID else { throw Failure.ioProc(status) }
        self.procID = procID

        status = AudioDeviceStart(aggregateID, procID)
        guard status == noErr else { throw Failure.ioProc(status) }
    }

    fileprivate func noteCallback() {
        lock.lock()
        lastCallback = MeetingAudioFormat.now
        lock.unlock()
    }

    fileprivate func noteSignal(at hostTime: UInt64) {
        lock.lock()
        lastSignal = hostTime
        hasEverHadSignal = true
        lock.unlock()
    }

    /// Records when the tap last carried anything above the noise floor of a muted stream.
    private final class SignalMeter: @unchecked Sendable {
        weak var owner: SystemAudioTap?
        init(owner: SystemAudioTap) { self.owner = owner }

        func noteCallback() { owner?.noteCallback() }

        func observe(_ samples: [Float], at hostTime: UInt64) {
            var peak: Float = 0
            for sample in samples { peak = max(peak, abs(sample)) }
            if peak > 1e-5 { owner?.noteSignal(at: hostTime) }
        }
    }
}
