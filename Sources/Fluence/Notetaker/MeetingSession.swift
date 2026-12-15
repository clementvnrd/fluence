import CryptoKit
import FluenceCore
import Foundation
import FluenceDictionary
import Synchronization

/// One recording in progress: the two captures, their pipelines and spools, the live
/// segments, and the system-audio watchdog. Owned by `MeetingController`.
@MainActor
final class MeetingSession {
    let meetingID: UUID
    let app: MeetingApp?
    let directory: URL
    let key: SymmetricKey
    let speechClock = SpeechClock()
    /// The loudest buffer heard on either channel since the meters last looked (FLU-23).
    let inputLevel = InputLevelBox()
    /// FLU-152: the same measure on the mic channel alone, for the panel's mic row.
    let micLevel = InputLevelBox()
    /// FLU-152: the loudest mic sample since the ticker last looked, and what it means.
    private let micPeak = InputLevelBox()
    private var silentMic = SilentMicWatch()
    /// The microphone choice last read from Réglages, to follow a new one.
    private var micChoice: String
    /// The device the mic records from and why (FLU-153), for the panel's mic row.
    private(set) var micRoute = MicrophoneRouting.Route(uid: nil, reason: .none)
    /// On « Automatique », the call app may open its mic after the recording starts: its
    /// device is looked for again during these first seconds.
    private static let callAppSearch: TimeInterval = 10
    /// The device `silentMic` is watching; another one has to be heard again (FLU-153).
    private var watchedDevice: UInt32 = 0
    /// The mic cannot start: only the call is recorded until it comes back (FLU-153).
    private(set) var isMicLost = false
    /// Meeting time the app was last seen on the mic (call-ended rule).
    var appLastOnMic: TimeInterval = 0
    /// Remote display names read from the meeting window so far, cleaned, and whether its
    /// list looks complete (FLU-33).
    private(set) var roster = ParticipantRoster()
    var participants: [String] { roster.names }
    /// A participant walk is running: the next one is skipped rather than queued.
    private var walkingParticipants = false

    private let appPID: pid_t?
    private let userNames: [String]
    private let startHost: UInt64
    private let mic = MicCapture()
    private var tap: SystemAudioTap?
    private let micPipeline: ChannelPipeline
    private let systemPipeline: ChannelPipeline?
    private let micContinuation: AsyncStream<CapturedAudio>.Continuation
    private let systemContinuation: AsyncStream<CapturedAudio>.Continuation
    private var consumers: [Task<Void, Never>] = []

    private var micSegments: [TranscriptSegment] = []
    private var systemSegments: [TranscriptSegment] = []
    private var hiddenEchoes: Set<UUID> = []

    private var watchdog: TapWatchdog
    /// Audio blocks the bounded queues had to drop since the ticker last asked.
    private let dropped: DroppedBlocks
    /// Utterances the engine failed on (FLU-54), saved with the meeting.
    private let failedUtterances = UntranscribedLog()

    var hasSystemAudio: Bool { tap != nil }
    /// Speech not transcribed so far; after `finish()`, what the retry at the end could not
    /// recover either (FLU-54).
    var untranscribed: [UntranscribedSpan] { failedUtterances.all }
    var systemSpoolURL: URL? { systemPipeline == nil ? nil : MeetingAudioSpool.url(in: directory, source: .system) }
    var elapsed: TimeInterval { MeetingAudioFormat.seconds(from: startHost, to: MeetingAudioFormat.now) }

    static func markerURL(in directory: URL) -> URL {
        directory.appendingPathComponent("recording.marker")
    }

    /// How many times recovery has tried this meeting (FLU-32), beside the marker.
    static func recoveryAttemptsURL(in directory: URL) -> URL {
        directory.appendingPathComponent("recovery.attempts")
    }

    init(
        meeting: Meeting,
        app: MeetingApp?,
        appPID: pid_t?,
        userNames: [String],
        corrector: DictionaryCorrector,
        onSegment: @escaping @MainActor @Sendable (TranscriptSegment) -> Void,
        onFailure: @escaping @MainActor @Sendable (StopReason) -> Void
    ) throws {
        meetingID = meeting.id
        self.app = app
        // With no meeting app, « something plays » means any app: see `TapWatchdog`.
        watchdog = TapWatchdog(global: app == nil, heardOnThisMac: AppPaths.defaults.bool(forKey: SystemAudioTap.heardSoundKey))
        self.appPID = appPID
        self.userNames = userNames
        key = try MeetingStore.shared.meetingKey(for: meeting.id, create: true)
        directory = MeetingStore.shared.directory(for: meeting.id)
        // Marks the meeting as in progress until the final pass completes (crash recovery).
        FileManager.default.createFile(atPath: Self.markerURL(in: directory).path, contents: nil)

        let micSpool = try MeetingAudioSpool(url: MeetingAudioSpool.url(in: directory, source: .microphone), key: key)
        let (micStream, micContinuation) = AsyncStream.makeStream(of: CapturedAudio.self, bufferingPolicy: .bufferingNewest(10_000))
        let (systemStream, systemContinuation) = AsyncStream.makeStream(of: CapturedAudio.self, bufferingPolicy: .bufferingNewest(10_000))
        self.micContinuation = micContinuation
        self.systemContinuation = systemContinuation

        startHost = MeetingAudioFormat.now
        micChoice = Settings.shared.selectedMicrophoneUID

        // The system side first: whether it exists decides the mic's echo stage.
        let dropped = DroppedBlocks()
        self.dropped = dropped
        let tap = SystemAudioTap(app: app)
        do {
            try tap.start { dropped.note(systemContinuation.yield($0)) }
            self.tap = tap
        } catch {
            Log.audio.error("system audio unavailable: \(error.localizedDescription, privacy: .public)")
            Diagnostics.error("meeting.systemAudio.unavailable", error)
            self.tap = nil
        }

        let clock = speechClock
        let failedUtterances = failedUtterances
        // FLU-150: recorded in Précis, transcribed by Cohere (Parakeet when it cannot).
        let precise = Settings.shared.transcriptionMode == .precis
        let callbacks = ChannelPipeline.Callbacks(
            segment: { segment in Task { @MainActor in onSegment(segment) } },
            speech: { _, time in clock.heard(at: time) },
            untranscribed: { span in failedUtterances.add(span) }
        )
        let reference = self.tap == nil ? nil : ReferenceBuffer()
        if self.tap != nil {
            let systemSpool = try MeetingAudioSpool(url: MeetingAudioSpool.url(in: directory, source: .system), key: key)
            systemPipeline = ChannelPipeline(
                source: .system, meetingStart: startHost, spool: systemSpool, reference: reference,
                hasSystemChannel: true, precise: precise, corrector: corrector, callbacks: callbacks
            )
        } else {
            systemPipeline = nil
        }
        micPipeline = ChannelPipeline(
            source: .microphone, meetingStart: startHost, spool: micSpool, reference: reference,
            hasSystemChannel: self.tap != nil, precise: precise, corrector: corrector, callbacks: callbacks
        )

        // The level is measured here rather than in the capture callbacks: the tap's runs on the
        // real-time audio thread, where a lock has no place. The mic's peak is the exception,
        // taken where it arrives (FLU-153): a stalled consumer is not a silent mic.
        let micPipeline = micPipeline
        let levels = inputLevel
        let micLevel = micLevel
        let micPeak = micPeak
        consumers.append(Task.detached(priority: .userInitiated) {
            for await audio in micStream {
                let level = AudioLevel.level(audio.samples)
                levels.record(level)
                micLevel.record(level)
                await micPipeline.consume(audio)
            }
        })
        if let systemPipeline {
            consumers.append(Task.detached(priority: .userInitiated) {
                for await audio in systemStream {
                    levels.record(AudioLevel.level(audio.samples))
                    await systemPipeline.consume(audio)
                }
            })
        }

        do {
            try mic.start(
                deviceUID: routeMicrophone(),
                onAudio: { audio in
                    // AVAudioEngine's tap thread, not the real-time one.
                    micPeak.record(audio.samples.lazy.map(abs).max() ?? 0)
                    dropped.note(micContinuation.yield(audio))
                },
                onLost: { [weak self] lost in
                    Task { @MainActor in
                        guard let self else { return }
                        // With no call side either, nothing is left to record.
                        if lost, !self.hasSystemAudio { onFailure(.captureFailed) }
                        self.isMicLost = lost
                    }
                }
            )
        } catch {
            self.tap?.stop()
            micContinuation.finish()
            systemContinuation.finish()
            try? FileManager.default.removeItem(at: Self.markerURL(in: directory))
            throw error
        }
    }

    // MARK: - Live transcript

    func add(_ segment: TranscriptSegment) {
        switch segment.source {
        case .microphone:
            micSegments.append(segment)
            if TranscriptMerger.isEcho(segment, system: systemSegments(near: segment)) {
                hiddenEchoes.insert(segment.id)
            }
        case .system:
            systemSegments.append(segment)
            // A remote segment can arrive after the mic's echo of it.
            for mic in micSegments where !hiddenEchoes.contains(mic.id)
                && abs(mic.start - segment.start) < 30
                && TranscriptMerger.isEcho(mic, system: systemSegments(near: mic)) {
                hiddenEchoes.insert(mic.id)
            }
        }
    }

    private func systemSegments(near segment: TranscriptSegment) -> [TranscriptSegment] {
        systemSegments.filter { $0.end >= segment.start - 30 && $0.start <= segment.end + 30 }
    }

    /// Both channels, time-ordered, echoes included (the final pass decides).
    var allSegments: [TranscriptSegment] {
        TranscriptMerger.sorted(micSegments + systemSegments)
    }

    /// What the live window shows: echoes of the remote side hidden.
    var visibleSegments: [TranscriptSegment] {
        TranscriptMerger.sorted(micSegments.filter { !hiddenEchoes.contains($0.id) } + systemSegments)
    }

    // MARK: - Watchdog

    enum WatchdogReport: Equatable {
        case quiet
        /// Something to tell the user.
        case warn(String)
        /// The call's sound is back: a watchdog message can go.
        case recovered
    }

    /// Called once a second. Rebuilds a tap that went silent while the app is playing (a
    /// sample-rate change or AirPods sleeping can do that), when `TapWatchdog` says so.
    func checkSystemAudio() -> WatchdogReport {
        guard let tap else { return .quiet }
        let status = tap.signalStatus()
        switch watchdog.update(
            at: elapsed,
            secondsSinceSignal: status.secondsSinceSignal,
            everHadSignal: status.everHadSignal,
            sourcePlaying: tap.isSourcePlaying(),
            routeChanged: tap.takeRouteChange(),
            secondsSinceCallback: tap.secondsSinceCallback(),
            canWiden: tap.scope != .global
        ) {
        case .wait:
            return .quiet
        case .recovered:
            Log.audio.info("system tap carries sound again")
            return .recovered
        case .rebuild(let notice):
            rebuildTap(from: tap.scope)
            return notice.map(WatchdogReport.warn) ?? .quiet
        case .widen:
            // No audio reaches this tap at all: the same tap again would not hear more.
            Log.audio.info("system tap got no audio from \(tap.scope.rawValue, privacy: .public), widening")
            rebuildTap(from: tap.scope.wider)
            return .quiet
        }
    }

    /// Called once a second: true while the mic is dead (FLU-152: a muted input, a closed
    /// MacBook's built-in mic; FLU-153: not a quiet headset).
    func isMicSilent() -> Bool {
        let device = mic.openedDevice.load(ordering: .relaxed)
        if device != watchedDevice {
            watchedDevice = device
            silentMic.deviceOpened(at: elapsed)
        }
        silentMic.update(peak: micPeak.take(), at: elapsed)
        return silentMic.isSilent
    }

    /// Called once a second: a microphone chosen in Réglages during the meeting is used from now on.
    func followMicrophoneChoice() {
        let choice = Settings.shared.selectedMicrophoneUID
        guard choice != micChoice || (isAutomatic(choice) && elapsed < Self.callAppSearch) else { return }
        micChoice = choice
        let previous = micRoute
        let uid = routeMicrophone()
        if micRoute != previous { mic.use(deviceUID: uid) }
    }

    private func isAutomatic(_ choice: String) -> Bool {
        MicrophoneAvailability.state(selectedUID: choice, availableUIDs: []) == .system
    }

    /// Sets `micRoute` for `micChoice` and returns what the mic capture is given. A choice
    /// made by name goes as is: unplugged, the capture takes the system input and comes back
    /// to it on its next rebuild (FLU-152).
    private func routeMicrophone() -> String? {
        let devices = AudioDevices.availableInputDevices()
        let automatic = isAutomatic(micChoice)
        let callApp = automatic ? app.map { app in CoreAudioObjects.inputDeviceUIDs(ofProcesses: app.matches) } ?? [] : []
        let route = MicrophoneRouting.meeting(
            selectedUID: micChoice,
            inputs: devices.map(\.routingInput),
            systemDefaultUID: devices.first(where: \.isDefault)?.id,
            callAppUIDs: callApp
        )
        if route != micRoute { Log.audio.info("meeting mic: \(route.reason.rawValue, privacy: .public)") }
        micRoute = route
        return automatic ? AudioDevices.captureUID(route, devices: devices) : micChoice
    }

    /// Audio blocks dropped since the last call (never their content).
    func takeDroppedBlocks() -> Int {
        dropped.take()
    }

    private func rebuildTap(from scope: SystemAudioTap.Scope) {
        tap?.stop()
        let replacement = SystemAudioTap(app: app, from: scope)
        let continuation = systemContinuation
        let dropped = dropped
        do {
            try replacement.start { dropped.note(continuation.yield($0)) }
            tap = replacement
            Log.audio.info("system tap rebuilt")
        } catch {
            Log.audio.error("system tap rebuild failed: \(error.localizedDescription, privacy: .public)")
            Diagnostics.error("meeting.systemTap.rebuild", error)
        }
    }

    // MARK: - Participants

    /// Reads the call window's participant list off the main thread (FLU-33); skipped while
    /// the previous walk is still running.
    func readParticipants() {
        guard !walkingParticipants, let pid = appPID ?? app.flatMap(MeetingWindowReader.mainPID) else { return }
        walkingParticipants = true
        let userNames = userNames
        Task { [weak self] in
            let started = Date()
            let read = await MeetingWindowReader.participants(pid: pid, excluding: userNames)
            guard let self else { return }
            self.walkingParticipants = false
            self.roster.record(read)
            Log.app.info("""
                participant walk: \(read.names.count, privacy: .public) names, \
                \(read.complete ? "complete" : "partial", privacy: .public), \
                \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms
                """)
        }
    }

    // MARK: - End

    /// Stops both captures and drains the pipelines: every utterance is transcribed (or
    /// tried twice and listed in `untranscribed`, FLU-54) and the spools are closed when
    /// this returns.
    func finish() async {
        mic.stop()
        tap?.stop()
        micContinuation.finish()
        systemContinuation.finish()
        for consumer in consumers { await consumer.value }
        let micOutcome = await micPipeline.finish()
        micSegments = micOutcome.segments
        var missing = micOutcome.untranscribed
        if let systemPipeline {
            let systemOutcome = await systemPipeline.finish()
            systemSegments = systemOutcome.segments
            missing += systemOutcome.untranscribed
        }
        failedUtterances.replace(with: missing)
    }
}

/// Utterances the engine failed on, written from the pipelines' executors and read on the
/// main actor by the autosave (FLU-54). Times only, never audio or text.
final class UntranscribedLog: @unchecked Sendable {
    private let lock = NSLock()
    private var spans: [UntranscribedSpan] = []

    var all: [UntranscribedSpan] {
        lock.lock()
        defer { lock.unlock() }
        return spans
    }

    func add(_ span: UntranscribedSpan) {
        lock.lock()
        spans.append(span)
        lock.unlock()
    }

    func replace(with spans: [UntranscribedSpan]) {
        lock.lock()
        self.spans = spans
        lock.unlock()
    }
}

/// Counts audio blocks a full queue dropped. Written from the capture callbacks, so it is
/// a lock-free atomic rather than a lock.
final class DroppedBlocks: Sendable {
    private let count = Atomic<Int>(0)

    func note(_ result: AsyncStream<CapturedAudio>.Continuation.YieldResult) {
        if case .dropped = result { count.add(1, ordering: .relaxed) }
    }

    func take() -> Int {
        count.exchange(0, ordering: .relaxed)
    }
}
