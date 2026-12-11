import FluenceCore
import Foundation
import Observation

/// The local engine a dictation runs on: Parakeet, or Apple standing in until Parakeet's model
/// is on disk (FLU-158: neither is a user choice any more, and nothing stores it).
enum SpeechEngineChoice: String, CaseIterable, Sendable {
    case apple
    case parakeet

    /// The name shown in menus; history rows store it as their `engine`.
    var displayName: String {
        switch self {
        case .apple: "Apple (streaming)"
        case .parakeet: "Parakeet (batch)"
        }
    }

    /// Apple shows text while you talk; Parakeet resolves on release.
    var showsLiveText: Bool { self == .apple }

    /// The same engines under FluenceCore's name, where the engine policies live.
    var compared: ComparedEngine {
        switch self {
        case .apple: .apple
        case .parakeet: .parakeet
        }
    }

    init(_ engine: ComparedEngine) {
        switch engine {
        case .apple: self = .apple
        case .parakeet: self = .parakeet
        }
    }
}

// MARK: - Language (Clement's quick switch over FluenceCore's languages)

extension DictationLanguage {
    /// The pill on the HUD and the menu: FR, EN, AUTO…
    var shortDisplay: String {
        self == .auto ? "AUTO" : rawValue.uppercased()
    }

    /// The locale Apple's transcriber is asked for.
    var locale: Locale { Locale(identifier: appleLocaleIdentifier(current: .current)) }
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

    /// The engine a dictation runs on now: Parakeet once its model is complete on disk, Apple
    /// meanwhile — nothing is downloaded at a key-down. The `engine` once stored is not read
    /// (FLU-158): Apple, Whisper and Cohere all land on Parakeet.
    var activeEngine: SpeechEngineChoice {
        SpeechEngineChoice(EngineDefault.active(parakeetReady: ParakeetDownload.shared.isReady))
    }

    /// Apple stands in for a Parakeet still to download: Réglages shows the download card.
    var isWaitingForParakeet: Bool { !ParakeetDownload.shared.isReady }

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

    /// FLU-113: the cloud engine's provider, nil while it is off (the default). On, each
    /// dictation's audio goes to it with the user's key; the local engine still runs, as the
    /// fallback (`CloudEngine`).
    var cloudProvider: CloudProvider? {
        didSet { defaults.set(cloudProvider?.rawValue, forKey: Keys.cloudProvider) }
    }

    /// FLU-134: where the next dictation's voice goes, nil when it stays on this Mac.
    var sentCloud: CloudProvider? {
        TranscriptionRoute.sentTo(cloud: cloudProvider, hasKey: cloudProvider.map { CloudKeys.shared.has($0) } ?? false, compareMode: compareMode)
    }

    /// Where anything can go: Précis with its key. Unlike `sentCloud`, compare mode does not
    /// pause it, because a meeting recorded now still goes there (FLU-132). The privacy texts read it.
    var anyCloud: CloudProvider? {
        cloudProvider.flatMap { CloudKeys.shared.has($0) ? $0 : nil }
    }

    // MARK: FLU-5 text

    /// How much cleanup runs between the engine and the text field. Replaces the old
    /// `cleanupEnabled` / `smartCleanup` switches, which are migrated once (see `init`).
    var cleanupLevel: CleanupLevel {
        didSet { defaults.set(cleanupLevel.rawValue, forKey: Keys.cleanupLevel) }
    }

    /// The language dictated in. Auto keeps the system locale for Apple's engine, lets
    /// Parakeet detect, and has cleanup detect each transcript's language.
    var dictationLanguage: DictationLanguage {
        didSet { defaults.set(dictationLanguage.rawValue, forKey: Keys.dictationLanguage) }
    }

    /// The writing style per kind of app, applied at cleanup level High only.
    var styles: [AppCategory: WritingStyle] {
        didSet {
            for (category, style) in styles {
                defaults.set(style.rawValue, forKey: Keys.style(category))
            }
        }
    }

    func style(for category: AppCategory) -> WritingStyle {
        styles[category] ?? category.defaultStyle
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

    /// Expand voice snippets.
    var snippetsEnabled: Bool {
        didSet { defaults.set(snippetsEnabled, forKey: Keys.snippetsEnabled) }
    }

    /// Command Mode: a second shortcut whose dictation is an instruction applied to the
    /// selected text instead of text to type.
    var commandModeEnabled: Bool {
        didSet { defaults.set(commandModeEnabled, forKey: Keys.commandModeEnabled) }
    }

    /// The Command Mode shortcut.
    var commandModeKey: PushToTalkKey {
        didSet { defaults.set(commandModeKey.rawValue, forKey: Keys.commandModeKey) }
    }

    /// Offer names, acronyms and technical terms for the dictionary once dictated three times
    /// over two days, counted in memory only (`FrequentTerms`). Off by default (opt-in).
    var learnFrequentTerms: Bool {
        didSet { defaults.set(learnFrequentTerms, forKey: Keys.learnFrequentTerms) }
    }

    // MARK: end Clement's switches

    /// "Tink" as the mic opens and on ⌥L, "Pop" when text lands, "Glass" after a comparison.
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
        /// Legacy (before FLU-5), as above.
        static let smartCleanup = "smartCleanup"
        static let compareMode = "compareMode"
        static let cloudProvider = "cloudProvider"
        static let historyRetention = "historyRetention"
        static let maxRecordingMinutes = "maxRecordingMinutes"
        static let selectedMicrophoneUID = "selectedMicrophoneUID"
        static let selectedMicrophoneName = "selectedMicrophoneName"
        // MARK: FLU-5 input
        static let lastTranscriptShortcuts = "lastTranscriptShortcuts"
        // MARK: FLU-5 text
        static let cleanupLevel = "cleanupLevel"
        static let dictationLanguage = "dictationLanguage"
        /// Clement's build stored the language here, as "fr-FR", "en-US", "auto" or "system".
        static let legacyLanguage = "language"
        static let learnFromEdits = "learnFromEdits"
        static func style(_ category: AppCategory) -> String { "style.\(category.rawValue)" }
        // Clement's switches
        static let appAwareStylesEnabled = "appAwareStylesEnabled"
        static let snippetsEnabled = "snippetsEnabled"
        static let commandModeEnabled = "commandModeEnabled"
        static let commandModeKey = "commandModeKey"
        static let learnFrequentTerms = "learnFrequentTerms"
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
        // old switches runs exactly once and a later change to them can't override it. The
        // old keys are left in place: a downgraded build still finds what it expects.
        if let level = CleanupLevel(rawValue: defaults.string(forKey: Keys.cleanupLevel) ?? "") {
            cleanupLevel = level
        } else {
            // Through a local: reading the @Observable property back would touch `self`
            // before every stored property is set.
            let migrated = CleanupLevel.migrated(
                cleanupEnabled: defaults.object(forKey: Keys.cleanupEnabled) as? Bool,
                smartCleanup: defaults.object(forKey: Keys.smartCleanup) as? Bool
            )
            cleanupLevel = migrated
            defaults.set(migrated.rawValue, forKey: Keys.cleanupLevel)
        }
        // French by default, as in Clement's build; his own "language" value is read once if
        // nothing is stored under the new key yet.
        if let stored = DictationLanguage(rawValue: defaults.string(forKey: Keys.dictationLanguage) ?? "") {
            dictationLanguage = stored
        } else {
            let migrated = LegacyMerge.dictationLanguage(fromLegacy: defaults.string(forKey: Keys.legacyLanguage))
                ?? .french
            dictationLanguage = migrated
            defaults.set(migrated.rawValue, forKey: Keys.dictationLanguage)
        }
        var styles: [AppCategory: WritingStyle] = [:]
        for category in AppCategory.allCases {
            styles[category] = WritingStyle(rawValue: defaults.string(forKey: Keys.style(category)) ?? "")
                ?? category.defaultStyle
        }
        self.styles = styles
        learnFromEdits = defaults.object(forKey: Keys.learnFromEdits) as? Bool ?? false
        // MARK: end FLU-5 text

        appAwareStylesEnabled = defaults.object(forKey: Keys.appAwareStylesEnabled) as? Bool ?? true
        snippetsEnabled = defaults.object(forKey: Keys.snippetsEnabled) as? Bool ?? true
        commandModeEnabled = defaults.object(forKey: Keys.commandModeEnabled) as? Bool ?? true
        let rawCommand = defaults.string(forKey: Keys.commandModeKey) ?? PushToTalkKey.commandOption.rawValue
        commandModeKey = PushToTalkKey(rawValue: rawCommand) ?? .commandOption
        learnFrequentTerms = defaults.object(forKey: Keys.learnFrequentTerms) as? Bool ?? false

        #if !FLUENCE_WITHOUT_WISPR
        compareMode = defaults.object(forKey: Keys.compareMode) as? Bool ?? false
        #endif
        cloudProvider = CloudProvider(rawValue: defaults.string(forKey: Keys.cloudProvider) ?? "")
        soundEnabled = defaults.object(forKey: Keys.soundEnabled) as? Bool ?? true
        pauseMediaWhileDictating = defaults.object(forKey: Keys.pauseMediaWhileDictating) as? Bool ?? true
        historyRetention = HistoryRetention(rawValue: defaults.string(forKey: Keys.historyRetention) ?? "")
            ?? .default
        // Bounded (R13): `limit * 60` trapped on a huge stored value, at every launch.
        maxRecordingMinutes = StoredSettings.recordingLimit(defaults.integer(forKey: Keys.maxRecordingMinutes))
        // MARK: FLU-5 input
        lastTranscriptShortcuts = defaults.object(forKey: Keys.lastTranscriptShortcuts) as? Bool ?? true
    }

    /// The level that actually runs (kept as the one place the cleanup level is read).
    var effectiveCleanupLevel: CleanupLevel { cleanupLevel }

    /// Quick language switch (⌥L, the HUD pill): Français ⇄ English.
    func toggleLanguage() {
        dictationLanguage = dictationLanguage == .french ? .english : .french
        if activeEngine == .apple {
            let locale = dictationLanguage.locale
            Task.detached(priority: .utility) {
                await AppleSpeechEngine.prewarm(locale: locale)
            }
        }
    }

    /// Prewarms the engine the next dictation runs on, in the background, so the first hold
    /// starts instantly. Never downloads Parakeet: until it is on disk Apple is the one warmed.
    func prewarmCurrentEngine() {
        switch activeEngine {
        case .apple:
            let locale = dictationLanguage.locale
            Task.detached(priority: .utility) {
                await AppleSpeechEngine.prewarm(locale: locale)
            }
        case .parakeet:
            guard ParakeetModels.isDownloaded else { return }
            Task.detached(priority: .utility) {
                _ = try? await ParakeetModels.shared.manager()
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
