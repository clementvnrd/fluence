import AppKit
import CoreAudio
import FluenceCore
import FluenceMeetingCore
import Foundation

/// FLU-119/121: silences the music while a dictation records and brings it back afterwards.
/// What is playing comes from CoreAudio (public, no permission); the decision is
/// `MediaPausePolicy`. Spotify and Music get their own AppleScript Pause and Play; every other
/// player (browsers, Podcasts, VLC…) is muted by a process tap for the dictation. Logs name
/// players by bundle ID only, never a title.
@MainActor
final class MediaPause {
    static let shared = MediaPause()

    private var state = MediaPausePolicy.State()
    /// Scripted players seen during this dictation: macOS's Automation prompt for them waits
    /// until it is over, never over the field being dictated into (audit 3 A7-7).
    private var consentToAsk: Set<String> = []
    /// The output as the dictation found it, read before the microphone opens: Play waits
    /// for a Bluetooth headset to be back at this rate (FLU-153).
    private var outputBefore: MediaPausePolicy.Output?
    /// A Play is waiting for the headset: its rate now is no music rate to remember.
    private var resuming = false
    private static let callApps = (MeetingApps.native + MeetingApps.browsers).flatMap(\.bundlePrefixes)

    /// The players are being looked up and paused: a Bluetooth microphone waits for it.
    private(set) var isPausing = false

    /// Key-down, before the microphone opens.
    func dictationBegan() {
        // A hold from the dictation just before carries over to this one.
        guard state.began(), Settings.shared.pauseMediaWhileDictating else { return }
        if !resuming { outputBefore = Self.output() }
        let own = Bundle.main.bundleIdentifier ?? ""
        let meeting = MeetingController.shared.isRecording
        // Never ask for System Audio Recording mid-dictation: mute only once a meeting tap asked it.
        let canMute = AppPaths.defaults.bool(forKey: MeetingPreparation.systemAudioAskedKey)
        isPausing = true
        Task {
            defer { isPausing = false }
            let processes = await Self.processes()
            let players = MediaPausePolicy.playersToPause(
                processes.map { MediaPausePolicy.AudioProcess(bundleID: $0.bundleID, isOutput: $0.isRunningOutput, isInput: $0.isRunningInput) },
                ownBundleID: own,
                callApps: Self.callApps,
                meetingRecording: meeting,
                enabled: true
            )
            guard !players.isEmpty else { return }
            let split = MediaPausePolicy.split(players, canMute: canMute)
            if !canMute, players.count > split.script.count {
                Log.audio.info("media mute skipped — system audio not asked · \(players.count - split.script.count, privacy: .public) player(s)")
            }
            consentToAsk.formUnion(split.script)
            let tap = await Self.mute(processes.filter { split.mute.contains($0.bundleID) }.map(\.objectID))
            let scripted = await PlayerScript.run(.pause, split.script)
            Log.audio.info("media paused · \(scripted.sorted().joined(separator: ", "), privacy: .public) · muted \(tap == nil ? 0 : split.mute.count, privacy: .public): \(split.mute.sorted().joined(separator: ", "), privacy: .public)")
            let hold = MediaPausePolicy.Hold(scripted: scripted, taps: tap.map { [$0] } ?? [])
            // The dictation ended while this ran: undo at once.
            if let release = state.took(hold, meetingRecording: MeetingController.shared.isRecording) { self.release(release) }
        }
    }

    func dictationEnded() {
        if !consentToAsk.isEmpty {
            PlayerScript.askConsent(consentToAsk)
            consentToAsk = []
        }
        guard let release = state.ended(meetingRecording: MeetingController.shared.isRecording) else { return }
        self.release(release)
    }

    // MARK: - System

    /// Once a Bluetooth headset is back in its music profile (`MediaPausePolicy.mayResume`):
    /// sooner, the music came back muffled and quieter, then jumped (FLU-153).
    private func release(_ hold: MediaPausePolicy.Hold) {
        resuming = true
        let before = outputBefore
        Task {
            let started = ProcessInfo.processInfo.systemUptime
            while !MediaPausePolicy.mayResume(before: before, now: Self.output(), waited: ProcessInfo.processInfo.systemUptime - started) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            resuming = false
            let waited = Int(((ProcessInfo.processInfo.systemUptime - started) * 1_000).rounded())
            // A dictation began meanwhile: the hold carries over to it.
            guard let hold = state.took(hold, meetingRecording: MeetingController.shared.isRecording) else { return }
            await Self.unmute(hold.taps)
            let played = await PlayerScript.run(.play, hold.scripted)
            Log.audio.info("media resumed after \(waited, privacy: .public) ms · \(played.count, privacy: .public)/\(hold.scripted.count, privacy: .public) scripted, \(hold.taps.count, privacy: .public) tap(s) removed")
        }
    }

    /// The default output and its nominal rate: property reads, nothing opened.
    private static func output() -> MediaPausePolicy.Output? {
        guard let device = CoreAudioObjects.defaultOutputDevice,
              let rate = CoreAudioObjects.value(device, kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        else { return nil }
        return .init(device: device, rate: rate)
    }

    /// Whether a running Spotify or Music refused Fluence in Réglages Système › Automatisation,
    /// for the note under the setting. Never prompts.
    nonisolated static func automationRefused() async -> Bool {
        PlayerScript.refused(Set(MediaPausePolicy.scriptableApps))
    }

    /// Off the main actor: the whole list takes ~60 ms to read.
    private nonisolated static func processes() async -> [CoreAudioObjects.Process] {
        CoreAudioObjects.processes()
    }

    /// `.muted`: "no audio is sent from the process to the audio hardware" (CATapDescription.h).
    /// Nothing reads the tap (no aggregate device, no IOProc), so no audio is ever captured.
    private nonisolated static func mute(_ processes: [AudioObjectID]) async -> AudioObjectID? {
        guard !processes.isEmpty else { return nil }
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Fluence media pause"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .muted
        var tap = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr, tap != kAudioObjectUnknown else {
            Log.audio.error("media mute failed: \(status)")
            return nil
        }
        return tap
    }

    private nonisolated static func unmute(_ taps: [UInt32]) async {
        for tap in taps { AudioHardwareDestroyProcessTap(tap) }
    }
}

/// Spotify's and Music's own AppleScript Pause and Play. `NSAppleScript` is not thread-safe, so
/// every script runs on one serial queue: the main actor never waits, and a Play always follows
/// its Pause. ~1 ms once AppleScript is loaded (143 ms the first time), plus the app's reply.
private enum PlayerScript {
    enum Command {
        case pause, play

        /// Acts only from the expected state, so Play never starts what the user paused themselves.
        var body: String {
            switch self {
            case .pause: "if player state is playing then\npause\nreturn true\nend if"
            case .play: "if player state is paused then\nplay\nreturn true\nend if"
            }
        }
    }

    private static let queue = DispatchQueue(label: "fluence.media.script", qos: .userInitiated)

    /// The apps the command reached in the expected state.
    static func run(_ command: Command, _ apps: Set<String>) async -> Set<String> {
        guard !apps.isEmpty else { return [] }
        let body = command.body
        return await withCheckedContinuation { continuation in
            queue.async {
                var done: Set<String> = []
                // `tell application` would launch a closed app: only those running get a script.
                for app in apps where !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty {
                    // Never asked or refused: skipped, so no prompt opens mid-dictation.
                    guard permission(app, ask: false) == noErr else { continue }
                    // The timeout bounds a hung app: the queue moves on after 2 s.
                    let source = "with timeout of 2 seconds\ntell application id \"\(app)\"\n\(body)\nend tell\nend timeout\nreturn false"
                    var error: NSDictionary?
                    if NSAppleScript(source: source)?.executeAndReturnError(&error).booleanValue == true {
                        done.insert(app)
                    } else if let error {
                        // -1743: Automation refused in System Settings.
                        Log.audio.error("media script \(app, privacy: .public) failed: \(error[NSAppleScript.errorNumber] as? Int ?? 0, privacy: .public)")
                    }
                }
                continuation.resume(returning: done)
            }
        }
    }

    /// macOS's Automation answer for a running app: `noErr` granted,
    /// `errAEEventWouldRequireUserConsent` never asked, `errAEEventNotPermitted` refused.
    /// With `ask` it puts up the prompt and blocks until it is answered.
    private static func permission(_ app: String, ask: Bool) -> OSStatus {
        AEDeterminePermissionToAutomateTarget(
            NSAppleEventDescriptor(bundleIdentifier: app).aeDesc,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            ask
        )
    }

    /// Puts up the prompt for each running app never asked. Off the script queue: an
    /// unanswered prompt must not hold back the next dictation's Pause.
    static func askConsent(_ apps: Set<String>) {
        DispatchQueue.global(qos: .utility).async {
            for app in apps where !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty
                && permission(app, ask: false) == OSStatus(errAEEventWouldRequireUserConsent) {
                _ = permission(app, ask: true)
            }
        }
    }

    static func refused(_ apps: Set<String>) -> Bool {
        apps.contains { app in
            !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty
                && permission(app, ask: false) == OSStatus(errAEEventNotPermitted)
        }
    }
}
