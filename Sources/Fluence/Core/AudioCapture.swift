import AVFoundation
import AudioToolbox
import CoreAudio
import FluenceCore
import Foundation
import Synchronization

/// Microphone capture, delivered as mono float32 at the device's own sample rate.
///
/// Capture deliberately knows nothing about the speech engine's format. That is what lets it
/// start the instant the key goes down — before the engine has loaded, before anyone knows
/// which format it wants — so the first word is never clipped. `StreamConverter` turns the
/// chunks into the engine's format later, off the audio thread, in order.
///
/// The mic is open only while a dictation is: no permanent orange dot, nothing listening
/// while idle.
///
/// `start`/`stop` are called from the main thread. The tap runs on a real-time audio thread
/// and touches only the immutable `TapSink` it was installed with.
final class AudioCapture: @unchecked Sendable {
    enum CaptureError: LocalizedError {
        case noInputDevice

        var errorDescription: String? {
            "Aucun micro disponible. Branchez-en un, ou choisissez une entrée dans Réglages Système ▸ Son."
        }
    }

    /// Rebuilt after a configuration change: an engine whose device went away keeps
    /// describing the old one.
    private var engine = AVAudioEngine()
    private var needsRebuild = false
    private var configurationObserver: NSObjectProtocol?
    private var sink: TapSink?
    /// What the tap was installed with, to tell a harmless configuration change from a real one.
    private var installedFormat: CaptureConfigurationPolicy.Format?
    /// This capture's recoveries: when the input has settled, and whether it is flapping.
    private var recovery = CaptureConfigurationPolicy.Recovery()
    /// A recovery waits for the input to settle: further notifications join it.
    private var recovering = false

    var isRunning: Bool { sink != nil }

    /// The microphone this capture records from (FLU-153: the choice made in Réglages, or
    /// the one `MicrophoneRouting` picks): a Core Audio device UID, or nil for the system
    /// input. Applied to this engine's input only — the Mac's own default input is never
    /// changed. Chosen at every start, so a new choice or device takes effect next hold.
    private var deviceUID: String?

    init() {
        observeConfiguration()
    }

    /// - Parameters:
    ///   - onBuffer: each captured chunk, on the audio thread, in capture order, stamped with
    ///     the host time of its first sample when the engine provides one.
    ///   - onLevel: a 0…1 level per chunk (`AudioLevel`) and the chunk's duration, for the meters.
    ///   - onInterrupted: capture ended on its own — the device disappeared, or kept changing.
    ///     Called on the main thread with a reason fit for the user.
    func start(
        deviceUID: String? = nil,
        onBuffer: @escaping @Sendable (AudioChunk) -> Void,
        onLevel: @escaping @Sendable (Float, TimeInterval) -> Void,
        onInterrupted: @escaping @Sendable (String) -> Void
    ) throws {
        guard sink == nil else { return }
        let sink = TapSink(onBuffer: onBuffer, onLevel: onLevel, onInterrupted: onInterrupted)
        let devices = AudioDevices.availableInputDevices()
        let route = AudioDevices.dictationRoute(deviceUID ?? MicrophoneAvailability.systemUID, devices: devices)
        let deviceUID = AudioDevices.captureUID(route, devices: devices)
        Log.audio.info("dictation mic: \(route.reason.rawValue, privacy: .public)")
        recovery = .init()
        recovering = false
        if deviceUID != self.deviceUID {
            // A different device: start from a fresh engine rather than re-pointing a
            // running one's input unit.
            self.deviceUID = deviceUID
            needsRebuild = true
        }
        try install(sink)
        self.sink = sink
    }

    func stop() {
        guard sink != nil else { return }
        sink = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        Log.audio.info("capture stopped")
    }

    // MARK: - Engine

    private func install(_ sink: TapSink) throws {
        if needsRebuild { rebuildEngine() }

        let input = engine.inputNode
        let native = AudioDevices.select(deviceUID, on: input)

        // With no input device the node reports a 0 Hz, 0-channel format, and installing a
        // tap with it raises an Objective-C exception — which Swift cannot catch, so the
        // whole app would go down. Check first and say what's wrong instead.
        guard native.sampleRate > 0, native.channelCount > 0,
              let mono = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: native.sampleRate,
                  channels: 1,
                  interleaved: false
              )
        else { throw CaptureError.noInputDevice }

        // Installing over a leftover tap crashes (an Objective-C exception), so clear the bus.
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: native, block: Self.tap(into: sink, as: mono))
        installedFormat = .init(native)

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        Log.audio.info("""
            capture started — \(native.sampleRate)Hz, \(native.channelCount, privacy: .public) channel(s)
            """)
    }

    private func rebuildEngine() {
        engine = AVAudioEngine()
        needsRebuild = false
        observeConfiguration()
    }

    /// AVAudioEngine posts this — and stops itself — when the input device is unplugged,
    /// switched, or changes rate or channel count.
    private func observeConfiguration() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            self?.configurationChanged()
        }
    }

    private func configurationChanged() {
        guard let sink else {
            needsRebuild = true // idle: the next start builds a fresh engine
            return
        }
        guard !recovering else {
            recovery.changed(at: ProcessInfo.processInfo.systemUptime) // still switching: wait longer
            return
        }
        // Choosing a microphone posts this as well, with the engine running on the format the
        // tap already has: not a failure (FLU-62).
        let current = CaptureConfigurationPolicy.Format(engine.inputNode.inputFormat(forBus: 0))
        guard CaptureConfigurationPolicy.needsRecovery(isRunning: engine.isRunning, installed: installedFormat, current: current) else {
            return
        }
        needsRebuild = true
        recovering = true
        recovery.changed(at: ProcessInfo.processInfo.systemUptime)

        // Not inside the notification: AVFoundation says the engine must not be torn down
        // from its own configuration-change handler.
        DispatchQueue.main.async { [weak self] in
            self?.recover(sink)
        }
    }

    /// Picks the capture back up on the new configuration when there still is an input.
    ///
    /// Continuing rather than ending is deliberate: Bluetooth headsets switch profile — and
    /// sample rate — the moment their mic opens or closes, which posts this notification. The
    /// tap goes back on only once the input's format has held still for
    /// `CaptureConfigurationPolicy.settle`: sooner, it read a rate mid-switch and its own
    /// restart set off the next switch (FLU-153). Chunks carry their own format, so the
    /// converter downstream follows the change. Only when no input is left, or restarts keep
    /// getting no audio, does the dictation end, with what was captured so far.
    private func recover(_ sink: TapSink) {
        guard self.sink === sink else { return } // stopped meanwhile
        // Bus 0 must be free before `install` taps it again. The change has usually stopped
        // the engine already, and a second stop does no harm.
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        guard recovery.restart(heard: sink.heard.exchange(false, ordering: .relaxed)) else {
            return lose(sink, RecoveryFailure.flapping)
        }
        resumeOnceSettled(sink)
    }

    /// Reads the input until its format has held still, then taps it with that format.
    private func resumeOnceSettled(_ sink: TapSink) {
        guard self.sink === sink else { return }
        let current = CaptureConfigurationPolicy.Format(engine.inputNode.inputFormat(forBus: 0))
        if let delay = recovery.wait(current, at: ProcessInfo.processInfo.systemUptime) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.resumeOnceSettled(sink) }
            return
        }
        recovering = false
        do {
            try install(sink)
            Log.audio.info("capture resumed after an audio configuration change")
        } catch CaptureError.noInputDevice {
            lose(sink, CaptureError.noInputDevice)
        } catch {
            // The engine refused a format that moved again while it started: one more silent restart.
            Log.audio.info("capture restart refused — waiting for the input to settle again")
            needsRebuild = true
            recovering = true
            recovery.changed(at: ProcessInfo.processInfo.systemUptime)
            guard recovery.restart(heard: false) else { return lose(sink, error) }
            resumeOnceSettled(sink)
        }
    }

    private func lose(_ sink: TapSink, _ error: any Error) {
        self.sink = nil
        recovering = false
        Log.audio.error("capture lost: \(error.localizedDescription)")
        Diagnostics.error("audio.capture.lost", error)
        sink.onInterrupted(
            (error as? RecoveryFailure) == .flapping
                ? "Le micro changeait sans cesse : l'enregistrement s'est arrêté."
                : error.localizedDescription
        )
    }

    private enum RecoveryFailure: Error { case flapping }

    // MARK: - Audio thread

    /// Built in a static context so the block can't inherit any actor isolation: it runs on
    /// the audio thread, and an isolated closure there is a runtime trap.
    private static func tap(into sink: TapSink, as mono: AVAudioFormat) -> AVAudioNodeTapBlock {
        return { buffer, when in
            guard let chunk = monoCopy(of: buffer, as: mono) else { return }
            sink.onLevel(level(of: chunk), Double(chunk.frameLength) / chunk.format.sampleRate)
            // When the first sample was heard, on the host clock: the post-roll (FLU-31) needs
            // to know which audio came before the key went up.
            let time = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : nil
            sink.onBuffer(AudioChunk(buffer: chunk, captureTime: time))
            sink.heard.store(true, ordering: .relaxed)
        }
    }

    /// A buffer of our own — AVAudioEngine reuses the tap's buffer as soon as the block
    /// returns — with every live channel mixed down, not just channel 0.
    private static func monoCopy(of buffer: AVAudioPCMBuffer, as mono: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength)
        guard frames > 0,
              let source = buffer.floatChannelData, // the input node always delivers float32
              let copy = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let destination = copy.floatChannelData?[0]
        else { return nil }
        copy.frameLength = buffer.frameLength

        let count = Int(buffer.format.channelCount)
        let channels: [UnsafePointer<Float>]
        let stride: Int
        if buffer.format.isInterleaved {
            let base = UnsafePointer(source[0])
            channels = (0..<count).map { base + $0 }
            stride = count
        } else {
            channels = (0..<count).map { UnsafePointer(source[$0]) }
            stride = 1
        }
        Downmix.mono(channels: channels, stride: stride, frames: frames, into: destination)
        return copy
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData else { return 0 }
        let channel = samples[0]
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }

        return AudioLevel.level(UnsafeBufferPointer(start: channel, count: count))
    }
}

/// What a running tap delivers into. Immutable, so the audio thread can share it freely.
private final class TapSink: Sendable {
    let onBuffer: @Sendable (AudioChunk) -> Void
    let onLevel: @Sendable (Float, TimeInterval) -> Void
    let onInterrupted: @Sendable (String) -> Void
    /// A buffer arrived since the last recovery: set on the audio thread, taken by `recover`.
    let heard = Atomic(false)

    init(
        onBuffer: @escaping @Sendable (AudioChunk) -> Void,
        onLevel: @escaping @Sendable (Float, TimeInterval) -> Void,
        onInterrupted: @escaping @Sendable (String) -> Void
    ) {
        self.onBuffer = onBuffer
        self.onLevel = onLevel
        self.onInterrupted = onInterrupted
    }
}

/// Converts captured audio into the engine's format, statefully and in order.
///
/// One per dictation, used only from that dictation's feed task. Stateful matters: a sample
/// rate converter holds the last few input frames back to filter across the next chunk, so
/// a converter rebuilt per chunk clicks at every boundary, and one never told the stream has
/// ended keeps the tail of the last word. `drain()` is that end-of-stream.
final class StreamConverter {
    let output: AVAudioFormat
    private var converter: AVAudioConverter?
    private var input: AVAudioFormat?

    init(output: AVAudioFormat) {
        self.output = output
    }

    /// - Returns: zero or more buffers in `output` format. Each is freshly allocated, or the
    ///   capture's own copy when no conversion is needed.
    func convert(_ buffer: AVAudioPCMBuffer) -> [AVAudioPCMBuffer] {
        var converted: [AVAudioPCMBuffer] = []
        // The capture can change rate mid-dictation (see `AudioCapture.recover`): finish the
        // old stream before starting a converter for the new one.
        if input != buffer.format {
            converted += drain()
            input = buffer.format
            converter = buffer.format == output ? nil : AVAudioConverter(from: buffer.format, to: output)
        }
        guard let converter else { return converted + [buffer] }
        return converted + run(converter, feeding: buffer)
    }

    /// Flushes whatever the converter is still holding.
    func drain() -> [AVAudioPCMBuffer] {
        defer {
            converter = nil
            input = nil
        }
        guard let converter else { return [] }
        return run(converter, feeding: nil)
    }

    /// - Parameter buffer: nil signals end of stream.
    private func run(_ converter: AVAudioConverter, feeding buffer: AVAudioPCMBuffer?) -> [AVAudioPCMBuffer] {
        let ratio = output.sampleRate / converter.inputFormat.sampleRate
        let frames = Double(max(buffer?.frameLength ?? 0, 1_024))
        let capacity = AVAudioFrameCount((frames * ratio).rounded(.up)) + 64

        // The input block is `@Sendable` and a PCM buffer is not, but the block only ever runs
        // inside the synchronous `convert` call below, so the buffer never leaves this thread.
        nonisolated(unsafe) let input = buffer
        let supplied = Latch()
        var results: [AVAudioPCMBuffer] = []

        // `.haveData` means the output buffer filled up and there may be more, so loop —
        // bounded, in case a converter misbehaves.
        for _ in 0..<64 {
            guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { break }
            var conversionError: NSError?
            let status = converter.convert(to: converted, error: &conversionError) { _, outStatus in
                guard let input else {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                guard !supplied.take() else {
                    // Already handed over: nothing more until the next chunk.
                    outStatus.pointee = .noDataNow
                    return nil
                }
                outStatus.pointee = .haveData
                return input
            }
            if let conversionError {
                Log.audio.error("audio conversion failed: \(conversionError.localizedDescription)")
                Diagnostics.error("audio.convert", conversionError)
                break
            }
            if converted.frameLength > 0 { results.append(converted) }
            guard status == .haveData else { break }
        }
        return results
    }

    /// One-shot flag. Only touched inside a synchronous `convert` call.
    private final class Latch: @unchecked Sendable {
        // A class, not a local `var`: the `@Sendable` input block cannot capture a mutable local.
        private var fired = false

        /// Tells whether the latch had already fired, and fires it.
        func take() -> Bool {
            let wasFired = fired
            fired = true
            return wasFired
        }
    }
}
