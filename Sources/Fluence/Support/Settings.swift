import FluenceCore
import Foundation
import Observation

/// The local engine a dictation runs on: Parakeet, Apple standing in until Parakeet's model
/// is on disk (FLU-158), or Cohere in Précis (FLU-150). Picked from the mode, never stored.
enum SpeechEngineChoice: String, CaseIterable, Sendable {
    case apple
    case parakeet
    case cohere

    /// The name shown in menus; history rows store it as their `engine`.
    var displayName: String {
        switch self {
        case .apple: "Apple (streaming)"
        case .parakeet: "Parakeet (batch)"
        case .cohere: "Cohere (batch)"
        }
    }

    /// Apple shows text while you talk; Parakeet resolves on release.
    var showsLiveText: Bool { self == .apple }

    /// The same engines under FluenceCore's name, where the engine policies live.
    var compared: ComparedEngine {
        switch self {
        case .apple: .apple
        case .parakeet: .parakeet
        case .cohere: .cohere
        }
    }

    init(_ engine: ComparedEngine) {
        switch engine {
        case .apple: self = .apple
        case .parakeet: self = .parakeet
        case .cohere: self = .cohere
        }
    }
}

@MainActor
@Observable
final class Settings {
    static let shared = Settings()

    /// The push-to-talk shortcut.
    var pushToTalkKey: PushToTalkKey {
        didSet { defaults.set(pushToTalkKey.rawValue, forKey: Keys.pushToTalkKey) }
    }

    /// UID of the selected microphone, or "default" for the macOS system input.
    var selectedMicrophoneUID: String {
        didSet { defaults.set(selectedMicrophoneUID, forKey: Keys.selectedMicrophoneUID) }
    }

    /// FLU-37: the chosen microphone's name, kept so the banner can name it once it is
    /// unplugged (it is no longer in the system's list then). A device name, not personal
    /// data — but never logged.
    var selectedMicrophoneName: String? {
        didSet { defaults.set(selectedMicrophoneName, forKey: Keys.selectedMicrophoneName) }
    }

    /// Chooses the microphone dictation listens to: a device, or nil for the system input.
    func selectMicrophone(_ device: AudioInputDevice?) {
        selectedMicrophoneUID = device?.id ?? MicrophoneAvailability.systemUID
        selectedMicrophoneName = device?.name
    }

    /// The engine a dictation runs on now (`EngineDefault`): Cohere in Précis, Parakeet
    /// otherwise, each once complete on disk — nothing is downloaded at a key-down. The `engine`
    /// once stored is not read (FLU-158).
    var activeEngine: SpeechEngineChoice {
        SpeechEngineChoice(EngineDefault.active(
            mode: transcriptionMode,
            parakeetReady: ParakeetDownload.shared.isReady,
            cohereReady: CohereDownload.shared.isReady
        ))
    }

    /// Apple stands in for a Parakeet still to download: Réglages shows the download card.
    var isWaitingForParakeet: Bool { !ParakeetDownload.shared.isReady }

    /// FLU-150: Précis dictates with Parakeet until Cohere is on disk; Réglages shows its download.
    var isWaitingForCohere: Bool { transcriptionMode == .precis && !CohereDownload.shared.isReady }

    /// Every engine transcribes each recording and the results go to the comparison window;
    /// the focused app receives nothing. A developer tool, compiled out of public builds and
    /// always off there, whatever is stored (FLU-158).
    #if FLUENCE_WITHOUT_WISPR
    var compareMode: Bool { false }
    #else
    var compareMode: Bool {
        didSet { defaults.set(compareMode, forKey: Keys.compareMode) }
    }
    #endif

    /// FLU-150: Rapide (Parakeet, the default), Précis (Cohere, local) or Cloud (ElevenLabs).
    var transcriptionMode: TranscriptionMode {
        didSet {
            defaults.set(transcriptionMode.rawValue, forKey: Keys.transcriptionMode)
            // Kept in step so a build from before FLU-150 still finds its cloud switch.
            defaults.set(cloudProvider?.rawValue, forKey: Keys.cloudProvider)
        }
    }

    /// FLU-113: the cloud engine's provider in Cloud mode, nil otherwise. Each dictation's audio
    /// goes to it with the user's key; the local engine still runs, as the fallback (`CloudEngine`).
    var cloudProvider: CloudProvider? { transcriptionMode == .cloud ? .elevenLabs : nil }

    /// FLU-134: where the next dictation's voice goes, nil when it stays on this Mac.
    var sentCloud: CloudProvider? {
        TranscriptionRoute.sentTo(cloud: cloudProvider, hasKey: cloudProvider.map { CloudKeys.shared.has($0) } ?? false, compareMode: compareMode)
    }

    /// Where anything can go: Cloud with its key. Unlike `sentCloud`, compare mode does not
    /// pause it, because a meeting recorded now still goes there (FLU-132). The privacy texts read it.
    var anyCloud: CloudProvider? {
        cloudProvider.flatMap { CloudKeys.shared.has($0) ? $0 : nil }
    }

    // MARK: FLU-5 text

    /// How much cleanup runs between the engine and the text field. Replaces the old
    /// `cleanupEnabled` switch, which is migrated once (see `init`).
    var cleanupLevel: CleanupLevel {
        didSet { defaults.set(cleanupLevel.rawValue, forKey: Keys.cleanupLevel) }
    }

    /// Re-read the text field after typing and offer, never add, words the user corrected.
    /// Off by default: it reads what is in the field around the dictation for 20 seconds.
    var learnFromEdits: Bool {
        didSet { defaults.set(learnFromEdits, forKey: Keys.learnFromEdits) }
    }

    // MARK: end FLU-5 text

    // MARK: Clement's switches

    /// Code and terminal formatting in developer tools: spoken symbols ("accolade ouvrante"),
    /// CLI flags, no trailing full stop on a one-line command.
    var appAwareStylesEnabled: Bool {
        didSet { defaults.set(appAwareStylesEnabled, forKey: Keys.appAwareStylesEnabled) }
    }

    /// FLU-158: a snippet trigger fires anywhere in a dictation (on), or only said alone (off).
    var snippetsInSentence: Bool {
        didSet { defaults.set(snippetsInSentence, forKey: Keys.snippetsInSentence) }
    }

    /// FLU-158: the retired global snippets switch, as stored; `SnippetStore` reads it once.
    var retiredSnippetsSwitch: Bool? { defaults.object(forKey: Keys.snippetsEnabled) as? Bool }

    func forgetRetiredSnippetsSwitch() { defaults.removeObject(forKey: Keys.snippetsEnabled) }

    /// Command Mode: a second shortcut whose dictation is an instruction applied to the
    /// selected text instead of text to type.
    var commandModeEnabled: Bool {
        didSet { defaults.set(commandModeEnabled, forKey: Keys.commandModeEnabled) }
    }

    /// The Command Mode shortcut.
    var commandModeKey: PushToTalkKey {
        didSet { defaults.set(commandModeKey.rawValue, forKey: Keys.commandModeKey) }
    }

    // MARK: end Clement's switches

    /// "Tink" as the mic opens, "Pop" when text lands, "Glass" after a comparison.
    var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: Keys.soundEnabled) }
    }

    /// FLU-119: pause the music while a dictation records (`MediaPause`). On by default.
    var pauseMediaWhileDictating: Bool {
        didSet { defaults.set(pauseMediaWhileDictating, forKey: Keys.pauseMediaWhileDictating) }
    }

    /// How long finished dictations stay on disk. Applied at launch, after every run and
    /// whenever it changes.
    var historyRetention: HistoryRetention {
        didSet { defaults.set(historyRetention.rawValue, forKey: Keys.historyRetention) }
    }

    /// A dictation still running after this long is finished automatically. The backstop
    /// for a key-up that never arrives: without it a lost release means an open mic, an
    /// ever-growing buffer, and text typed into whatever has focus much later.
    var maxRecordingMinutes: Int {
        didSet { defaults.set(maxRecordingMinutes, forKey: Keys.maxRecordingMinutes) }
    }

    static let recordingLimitChoices = [2, 5, 10, 30]

    // MARK: FLU-5 input

    /// ⌃⌘V pastes and ⌃⌘C copies the last transcript. Switchable because the chords are
    /// global: someone whose editor already uses them needs a way to give them back.
    var lastTranscriptShortcuts: Bool {
        didSet { defaults.set(lastTranscriptShortcuts, forKey: Keys.lastTranscriptShortcuts) }
    }

    // MARK: end FLU-5 input

    /// `.standard`, or the self-test's scratch settings (FLU-35).
    private let defaults = AppPaths.defaults

    enum Keys {
        static let pushToTalkKey = "pushToTalkKey"
        /// Legacy (before FLU-5): read once by the cleanup-level migration, never written.
        static let cleanupEnabled = "cleanupEnabled"
        static let soundEnabled = "soundEnabled"
        static let pauseMediaWhileDictating = "pauseMediaWhileDictating"
        static let compareMode = "compareMode"
        /// Before FLU-150, the only cloud setting; read once by the mode's migration.
        static let cloudProvider = "cloudProvider"
        static let transcriptionMode = "transcriptionMode"
        static let historyRetention = "historyRetention"
        static let maxRecordingMinutes = "maxRecordingMinutes"
        static let selectedMicrophoneUID = "selectedMicrophoneUID"
        static let selectedMicrophoneName = "selectedMicrophoneName"
        // MARK: FLU-5 input
        static let lastTranscriptShortcuts = "lastTranscriptShortcuts"
        // MARK: FLU-5 text
        static let cleanupLevel = "cleanupLevel"
        static let learnFromEdits = "learnFromEdits"
        // Clement's switches
        static let appAwareStylesEnabled = "appAwareStylesEnabled"
        static let snippetsEnabled = "snippetsEnabled"
        static let snippetsInSentence = "snippetsInSentence"
        static let commandModeEnabled = "commandModeEnabled"
        static let commandModeKey = "commandModeKey"
    }

    private init() {
        // Before the first read: settings chosen under the app's previous identity carry over.
        LegacyMigration.migrateDefaults(into: defaults)

        let raw = defaults.string(forKey: Keys.pushToTalkKey) ?? PushToTalkKey.optionSpace.rawValue
        pushToTalkKey = PushToTalkKey(rawValue: raw) ?? .optionSpace
        selectedMicrophoneUID = defaults.string(forKey: Keys.selectedMicrophoneUID) ?? "default"
        selectedMicrophoneName = defaults.string(forKey: Keys.selectedMicrophoneName)

        // MARK: FLU-5 text
        // The level is stored as soon as it is first derived, so the migration from the two
        // old switch runs exactly once and a later change to it can't override it. The old
        // keys are left in place: a downgraded build still finds what it expects. A stored
        // Moyen or Élevé reads as Léger (FLU-158) and is left as stored too.
        if let level = CleanupLevel.stored(defaults.string(forKey: Keys.cleanupLevel)) {
            cleanupLevel = level
        } else {
            // Through a local: reading the @Observable property back would touch `self`
            // before every stored property is set.
            let migrated = CleanupLevel.migrated(cleanupEnabled: defaults.object(forKey: Keys.cleanupEnabled) as? Bool)
            cleanupLevel = migrated
            defaults.set(migrated.rawValue, forKey: Keys.cleanupLevel)
        }
        // FLU-158: no language choice any more. Parakeet and the cloud detect it, cleanup
        // detects each transcript's; a stored `dictationLanguage` is left in place, never read.
        learnFromEdits = defaults.object(forKey: Keys.learnFromEdits) as? Bool ?? false
        // MARK: end FLU-5 text

        appAwareStylesEnabled = defaults.object(forKey: Keys.appAwareStylesEnabled) as? Bool ?? true
        snippetsInSentence = defaults.object(forKey: Keys.snippetsInSentence) as? Bool ?? true
        commandModeEnabled = defaults.object(forKey: Keys.commandModeEnabled) as? Bool ?? true
        let rawCommand = defaults.string(forKey: Keys.commandModeKey) ?? PushToTalkKey.commandOption.rawValue
        commandModeKey = PushToTalkKey(rawValue: rawCommand) ?? .commandOption

        #if !FLUENCE_WITHOUT_WISPR
        compareMode = defaults.object(forKey: Keys.compareMode) as? Bool ?? false
        #endif
        transcriptionMode = TranscriptionMode.stored(
            defaults.string(forKey: Keys.transcriptionMode), cloudProvider: defaults.string(forKey: Keys.cloudProvider))
        soundEnabled = defaults.object(forKey: Keys.soundEnabled) as? Bool ?? true
        pauseMediaWhileDictating = defaults.object(forKey: Keys.pauseMediaWhileDictating) as? Bool ?? true
        historyRetention = HistoryRetention(rawValue: defaults.string(forKey: Keys.historyRetention) ?? "")
            ?? .default
        // Bounded (R13): `limit * 60` trapped on a huge stored value, at every launch.
        maxRecordingMinutes = StoredSettings.recordingLimit(defaults.integer(forKey: Keys.maxRecordingMinutes))
        // MARK: FLU-5 input
        lastTranscriptShortcuts = defaults.object(forKey: Keys.lastTranscriptShortcuts) as? Bool ?? true
    }

    /// Prewarms the engine the next dictation runs on, in the background, so the first hold
    /// starts instantly. Never downloads: until a model is on disk its stand-in is the one warmed.
    func prewarmCurrentEngine() {
        switch activeEngine {
        case .apple:
            Task.detached(priority: .utility) {
                await AppleSpeechEngine.prewarm(locale: .current)
            }
        case .parakeet:
            guard ParakeetModels.isDownloaded else { return }
            Task.detached(priority: .utility) {
                _ = try? await ParakeetModels.shared.manager()
            }
        case .cohere:
            // FLU-150: Cohere's first load compiles for ~25 s; better here than on a key-down.
            Task.detached(priority: .utility) {
                _ = try? await CohereModels.shared.models()
            }
        }
    }
}

extension HistoryRetention {
    var displayName: String {
        switch self {
        case .never: "Ne pas garder"
        case .day: "1 jour"
        case .month: "30 jours"
        case .forever: "Toujours"
        }
    }
}
