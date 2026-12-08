import AVFoundation
import FluenceCore
import Foundation
import Synchronization

/// The microphone side of a meeting: "me".
///
/// Its own `AVAudioEngine`, independent of the dictation `AudioCapture`, so holding the
/// dictation key during a call neither stops nor reconfigures the meeting recording.
///
/// - It records from the microphone chosen in Réglages, like dictation (FLU-152), and from
///   the system input when that one is gone.
/// - Every block is stamped with the host time of its first sample (from the tap's
///   `AVAudioTime`), so the channel can be placed on the meeting clock.
/// - A device change (AirPods connecting, a USB mic unplugged) posts
///   `AVAudioEngineConfigurationChange`; the engine is rebuilt on the chosen device again,
///   or the system input. The gap is filled with silence downstream by the timeline aligner.
/// - A 0 Hz input format (no device, or the mic permission denied) is never installed —
///   AVAudioEngine would crash on it — and the rebuild is retried, with `MicRecovery`'s waits
///   (FLU-153); after a few failures the mic is reported lost, and still retried.
final class MicCapture: @unchecked Sendable {
    enum Failure: LocalizedError {
        case noInput
        case permissionDenied

        var errorDescription: String? {
            switch self {
            case .noInput: "Aucun micro n'est disponible."
            case .permissionDenied: "Fluence n'est pas autorisé à utiliser le micro."
            }
        }
    }

    private let queue = DispatchQueue(label: "fluence.meeting.mic")
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var onAudio: (@Sendable (CapturedAudio) -> Void)?
    /// True when the mic is lost, false when it is back (FLU-153).
    private var onLost: (@Sendable (Bool) -> Void)?
    private var isRunning = false
    private var recovery = MicRecovery()
    /// Bumped by every restart and stop; a delayed rebuild from an older one does nothing.
    /// Bluetooth headsets post the configuration change twice in a row, and two rebuilds
    /// would leave a second engine running with its tap (FLU-15).
    private var generation = 0
    /// The microphone chosen in Réglages (a Core Audio UID, or "default").
    private var deviceUID: String?
    /// What the tap was installed with, to tell a harmless configuration change from a real one.
    private var installedFormat: CaptureConfigurationPolicy.Format?

    /// The device the engine last started on (0 before), for the silent-mic watch.
    let openedDevice = Atomic<UInt32>(0)

    /// Starts capturing. `onAudio` is called on the audio thread.
    func start(
        deviceUID: String?,
        onAudio: @escaping @Sendable (CapturedAudio) -> Void,
        onLost: @escaping @Sendable (Bool) -> Void
    ) throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw Failure.permissionDenied }
        try queue.sync {
            guard !isRunning else { return }
            self.deviceUID = deviceUID
            self.onAudio = onAudio
            self.onLost = onLost
            try startEngine()
            isRunning = true
        }
    }

    /// The microphone chosen in Réglages changed during the meeting: rebuild once on it.
    func use(deviceUID: String?) {
        queue.async { [weak self] in
            guard let self, self.isRunning, deviceUID != self.deviceUID else { return }
            self.deviceUID = deviceUID
            Log.audio.info("meeting mic follows the microphone chosen in Réglages")
            self.restart()
        }
    }

    func stop() {
        queue.sync {
            isRunning = false
            generation += 1
            tearDown()
            onAudio = nil
            onLost = nil
        }
    }

    // MARK: - Engine (on `queue`)

    private func startEngine() throws {
        tearDown()  // never two engines: a rebuild replaces whatever is still there
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = AudioDevices.select(deviceUID, on: input)
        guard format.sampleRate > 0, format.channelCount > 0, let converter = PCMConverter(from: format) else {
            throw Failure.noInput
        }

        let deliver = onAudio
        input.installTap(onBus: 0, bufferSize: 4_096, format: format) { buffer, when in
            let samples = converter.convert(buffer)
            guard !samples.isEmpty else { return }
            let duration = Double(buffer.frameLength) / format.sampleRate
            let hostTime = when.isHostTimeValid
                ? when.hostTime
                : MeetingAudioFormat.hostTime(MeetingAudioFormat.now, minus: duration)
            deliver?(CapturedAudio(samples: samples, hostTime: hostTime, source: .microphone))
        }
        installedFormat = .init(format)

        let id = ObjectIdentifier(engine)
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async { [weak self] in self?.configurationChanged(id) }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            throw error
        }
        self.engine = engine
        // shortcut: the chosen device, else the system input; an engine following the default
        // input elsewhere would need its real device read here.
        let uid = deviceUID.flatMap { $0 == MicrophoneAvailability.systemUID || $0.isEmpty ? nil : $0 }
        openedDevice.store(uid.flatMap(AudioDevices.deviceID(for:)) ?? AudioDevices.defaultInputDeviceID() ?? 0, ordering: .relaxed)
        if recovery.isLost { onLost?(false) }
        recovery.started()
        Log.audio.info("meeting mic started — \(format.sampleRate)Hz × \(format.channelCount)")
    }

    private func tearDown() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// Choosing the microphone posts the change too, with the engine still running on the
    /// tap's format: not a device change, and rebuilding would choose it again, in a loop (FLU-62).
    private func configurationChanged(_ changed: ObjectIdentifier) {
        guard isRunning, let engine, ObjectIdentifier(engine) == changed else { return }
        let current = CaptureConfigurationPolicy.Format(engine.inputNode.inputFormat(forBus: 0))
        guard CaptureConfigurationPolicy.needsRecovery(isRunning: engine.isRunning, installed: installedFormat, current: current) else {
            return
        }
        restart()
    }

    /// After a route change: wait for the new device to settle, then rebuild, with longer
    /// waits while it keeps changing. A mic that cannot start (a USB mic unplugged with no
    /// fallback device) is reported lost after a few tries, and still retried.
    private func restart() {
        guard isRunning else { return }
        generation += 1
        let current = generation
        tearDown()
        let delay = recovery.delay(at: ProcessInfo.processInfo.systemUptime)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isRunning, self.generation == current else { return }
            do {
                try self.startEngine()
                Log.audio.info("meeting mic rebuilt after a device change (waited \(delay, privacy: .public) s)")
            } catch {
                let wasLost = self.recovery.isLost
                self.recovery.failed()
                if self.recovery.isLost, !wasLost {
                    Log.audio.error("meeting mic lost, still retrying: \(error.localizedDescription, privacy: .public)")
                    Diagnostics.error("meeting.mic.restart", error)
                    self.onLost?(true)
                }
                self.restart()
            }
        }
    }
}
