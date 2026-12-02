import AppKit
import FluenceCore
import SwiftUI

/// The entry point. `--selftest` (FLU-35) runs and exits before SwiftUI, the app delegate and
/// `SingleInstance` exist; anything else starts the app.
@main
enum FluenceMain {
    @MainActor
    static func main() {
        if SelfTest.isRequested { SelfTest.run() }
        FluenceApp.main()
    }
}

struct FluenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // FLU-27: a second copy hands over to the running one before anything starts.
        SingleInstance.handOverIfRunning()
    }

    var body: some Scene {
        // A `Window` rather than a `WindowGroup`: Fluence has exactly one main
        // panel, and letting ⌘N spawn a second copy of it makes no sense.
        // FLU-12: a sidebar window (navigation B) — the sidebar runs under the hidden title
        // bar, the traffic lights float over it. The meetings library lives here too.
        Window(AppDelegate.mainTitle, id: "main") {
            MainWindow(controller: delegate.controller)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: DS.Window.main.width, height: DS.Window.main.height)
        .windowResizability(.contentMinSize)
        .commands {
            // ⌘N would create a second main window, which cannot exist: leave "New" empty.
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                // FLU-26: under « À propos de Fluence », where macOS apps keep it.
                UpdateMenuButton()
                Button("Afficher le fichier du dictionnaire") {
                    NSWorkspace.shared.activateFileViewerSelecting([DictionaryStore.fileURL])
                }
            }
            MeetingsCommands()
        }

        // Clement's quick correction window: fix the last dictation and teach the dictionary.
        Window(AppDelegate.correctionTitle, id: "correction") {
            CorrectionQuickSheet()
        }
        .defaultSize(width: 480, height: 320)
        .windowResizability(.contentSize)

        // Spelled with its module: inside this app, a bare `Settings` is our own preferences
        // type, which shadows SwiftUI's scene.
        SwiftUI.Settings {
            SettingsWindow(controller: delegate.controller)
        }
        .windowStyle(.hiddenTitleBar)

        // Where Fluence lives with its window closed (FLU-59): status, the settings that matter
        // while working elsewhere, and « Ouvrir Fluence ».
        MenuBarExtra {
            MenuContent(controller: delegate.controller)
        } label: {
            // The meeting and dictation states, and FLU-80's dot while an update waits.
            MenuBarIcon(controller: delegate.controller)
        }

        Window(AppDelegate.comparisonTitle, id: "comparison") {
            ComparisonWindow(controller: delegate.controller)
        }
        .defaultSize(width: 640, height: 560)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Window titles, also used to find the windows from AppKit.
    static let mainTitle = "Fluence"
    static let correctionTitle = "Auto-Apprentissage"
    static let comparisonTitle = "Comparaison des moteurs"

    let controller = DictationController()
    /// A quit is waiting for a meeting to stop and save (FLU-54).
    private var quitPending = false
    private var hud: HUDPanel?
    private var previewHUD: HUDPanel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        // FLU-59: Dock icon, app menu and ordinary windows while a window is open; menu bar
        // only once the last one is closed, and from the start when the Mac launched us at login
        // (FLU-58). Dictating into another app still keeps that app focused: the HUD panel is
        // non-activating whatever the policy says.
        let inBackground = AppPresence.startsInBackground
        AppPresence.shared.start(inBackground: inBackground)

        hud = HUDPanel(controller: controller)
        // MARK: FLU-12 — dev-only HUD preview for screenshots, under
        // FLUENCE_SUPPORT_DIRECTORY only (see `HUDPreview`).
        if let preview = HUDPreview.requested {
            previewHUD = HUDPanel(controller: controller, preview: preview)
            previewHUD?.present()
        }

        controller.activate()
        // FLU-37: notes a working grant now, so a later update that wedges it is recognised.
        _ = Permissions.accessibilityState
        if !Permissions.hasAccessibility {
            // Carbon shortcuts already work; the event tap (Esc, ⌃⌘V, modifier-only
            // shortcuts) can only be created once the user grants Accessibility, and there's
            // no system notification when that happens, so poll until it does.
            // MARK: FLU-5 input — no bare system prompt here: the onboarding window below
            // explains Accessibility and raises the prompt from its button.
            retryActivation()
        }
        // MARK: FLU-5 input
        // FLU-37: the onboarding's « Essayer » step dictates through this controller.
        OnboardingWindow.shared.controller = controller
        // Not at login: a window nobody asked for, when the menu bar already lists what is missing.
        if (OnboardingWindow.isNeeded && !inBackground) || DevPreview.onboardingStep != nil { OnboardingWindow.shared.show() }

        // Reads (and on first run after the update, seals and replaces) the history off the
        // main thread, then applies the retention setting.
        RunLog.start()
        // FLU-12, dev only: synthetic data for screenshots (after the history load is queued,
        // so the seeded runs land after it).
        ScreenshotSeed.applyIfRequested()
        // MARK: FLU-5 text — snippets are sealed like history; open them now, not on the
        // first dictation, which would otherwise run without them.
        _ = SnippetStore.shared

        // The selected engine's models take seconds to load, and that cost lands on whichever
        // dictation touches them first. Warm them in the background — only when they're
        // already downloaded; nothing is downloaded behind the user's back.
        if Settings.shared.compareMode, ParakeetModels.isDownloaded {
            Task.detached(priority: .utility) {
                _ = try? await ParakeetModels.shared.manager()
            }
        }
        Settings.shared.prewarmCurrentEngine()

        // Each `make install` relaunches the app and its windows are lost; without this the
        // comparison window would disappear on every rebuild.
        if !inBackground, AppPaths.defaults.bool(forKey: "comparisonWindowOpen") {
            Task { @MainActor in
                // Give SwiftUI time to create the scene's window, or there is no title to find.
                try? await Task.sleep(for: .milliseconds(400))
                Self.showComparisonWindow()
            }
        }

        watchDictationState()

        // FLU-26: in-app updates, held back while a dictation or a meeting is in progress.
        AppUpdater.shared.start()
        observeBusy()

        // MARK: Notetaker (capture)
        // Watches for calls and offers to take notes; nothing records without the user.
        MeetingController.shared.start()
        MeetingController.shared.previewRecordingPanelIfRequested()
        // MARK: end Notetaker (capture)

        // MARK: Notetaker (library) — notes on `.meetingFinalized`, retention purge.
        NotetakerNotes.launch()

        Log.app.info("Fluence ready — hold \(Settings.shared.pushToTalkKey.displayName, privacy: .public) to dictate")

        DevPreview.snapshotIfRequested()

        // Clement's build brings the main window forward at launch — except at login, where
        // Fluence stays in the menu bar until it is opened.
        if !inBackground {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                AppPresence.mainWindow?.makeKeyAndOrderFront(nil)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppPresence.shared.reopenMainWindow() }
        return true
    }

    /// `fluence://show` brings the comparison window forward, `fluence://correct` the
    /// correction window — only when the user already has it on screen.
    ///
    /// Nothing destructive is reachable from here on purpose: any app, and any web page
    /// after one browser prompt, can open a custom-scheme URL. The old `clear` action wiped
    /// the whole history that way, with no confirmation. Both windows show past dictations,
    /// so a URL never opens one the user had closed (audit 3 A5-9): during a screen share
    /// that would put their text in front of the audience.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "fluence" {
            let title: String? = switch url.host {
            case "show": Self.comparisonTitle
            case "correct": Self.correctionTitle
            default: nil
            }
            guard let title, NSApp.windows.contains(where: { $0.title == title && $0.isVisible }) else { continue }
            Self.showWindow(titled: title)
        }
    }

    /// Goes through AppKit, not SwiftUI's `openWindow` (a view-only environment value), so
    /// the delegate and the URL handler can call it too.
    static func showComparisonWindow() {
        showWindow(titled: comparisonTitle)
    }

    private static func showWindow(titled title: String) {
        AppPresence.shared.becomeRegular()
        NSApp.windows.first { $0.title == title }?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// FLU-54: a meeting is recorded once. Quitting during one asks « Arrêter et enregistrer
    /// la réunion ? », then stops and saves it before Fluence goes; a log out, restart or
    /// shut down does the same without asking (`QuitPlan`). Outside quit events are not
    /// refused (FLU-64): they get the same question, and *Annuler* is the user's choice.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A second ⌘Q while the first waits: the first one's answer still ends the app.
        if quitPending { return .terminateCancel }
        let meetings = MeetingController.shared
        let reason = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: AEKeyword(QuitPlan.quitReasonKeyword))?.enumCodeValue
        let origin = QuitPlan.origin(quitReason: reason)
        switch QuitPlan.decide(recording: meetings.isRecording, origin: origin) {
        case .quitNow:
            return .terminateNow
        case .ask:
            guard confirmStoppingMeeting() else {
                Log.app.info("quit cancelled: a meeting is recording")
                return .terminateCancel
            }
        case .stopAndSave:
            break
        }
        quitPending = true
        Log.app.info("quit: stopping the meeting first (\(origin == .system ? "system" : "user", privacy: .public))")
        Task { @MainActor in
            await meetings.stopForQuit(origin: origin)
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// « Arrêter et enregistrer la réunion ? » — true for *Arrêter et quitter*.
    private func confirmStoppingMeeting() -> Bool {
        // From the menu bar Fluence may have no window and no Dock icon: bring it forward,
        // or the question opens behind the call.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = QuitPlan.question
        alert.informativeText = QuitPlan.detail
        alert.addButton(withTitle: QuitPlan.confirmTitle)
        alert.addButton(withTitle: QuitPlan.cancelTitle).keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    func applicationWillTerminate(_ notification: Notification) {
        // FLU-54: normally stopped and saved above already; this covers a termination that
        // skipped the question. The meeting's marker stays, the next launch finishes it.
        MeetingController.shared.saveBeforeExit()
        let isOpen = NSApp.windows.contains { $0.title == Self.comparisonTitle && $0.isVisible }
        AppPaths.defaults.set(isOpen, forKey: "comparisonWindowOpen")
        controller.deactivate()
        // Belt and braces: quitting mid-comparison must not leave Wispr Flow's key held down,
        // or Wispr keeps recording — and uploading — after Fluence is gone.
        #if !FLUENCE_WITHOUT_WISPR
        WisprTrigger.release()
        #endif
    }

    /// Puts the HUD on screen while the dictation state wants it and takes it away after.
    /// FLU-12: also while the auto-learn offer is on the capsule.
    private func watchDictationState() {
        withObservationTracking {
            _ = controller.state
            _ = LearnedWords.shared.spotlight
        } onChange: { [weak self] in
            // Called before the new value is stored, maybe off the main actor: read it after.
            Task { @MainActor in
                guard let self else { return }
                if self.controller.state.showsHUD || LearnedWords.shared.spotlight != nil {
                    self.hud?.present()
                } else {
                    self.hud?.dismiss()
                }
                // Observation fires once; ask again for the next change.
                self.watchDictationState()
            }
        }
    }

    /// Tells the updater when a dictation or a meeting (recording or being processed) is in
    /// progress, so no update question or relaunch lands in the middle of one (FLU-26), and
    /// which one, for the menu's « À la fin de la réunion » (FLU-80).
    private func observeBusy() {
        // Read under tracking, written outside it: the updater's own reads (when it offers
        // an update as the recording ends) must not become part of what is observed here.
        let recording = withObservationTracking {
            UpdateRecording.from(
                dictating: controller.state.isActive,
                meetingInProgress: MeetingController.shared.isBusy
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeBusy() }
        }
        if AppUpdater.shared.recording != recording { AppUpdater.shared.recording = recording }
    }

    private func retryActivation() {
        Task { @MainActor in
            while !Permissions.hasAccessibility {
                try? await Task.sleep(for: .seconds(1))
            }
            controller.reloadHotkey()
            _ = Permissions.accessibilityState  // FLU-37: remembered as granted once
            Log.app.info("Accessibility granted — event tap armed")
        }
    }
}

/// « Rechercher des mises à jour… », or « Installer Fluence x.y.z… » once a new version is
/// downloaded (FLU-26). Hidden in a build without an update feed.
///
/// In the menu bar menu (FLU-80) it is only « Rechercher des mises à jour… »: a waiting
/// version has its own item at the top instead (`UpdateReadyMenuItem`).
private struct UpdateMenuButton: View {
    var inMenuBar = false
    private let updater = AppUpdater.shared

    var body: some View {
        if inMenuBar {
            if UpdateMenuItem.showsCheckForUpdates(updaterRunning: updater.isRunning, readyVersion: updater.readyVersion) {
                Button("Rechercher des mises à jour…") { updater.checkNow() }
            }
        } else if updater.isRunning {
            Button(updater.readyVersion.map { "Installer Fluence \($0)…" } ?? "Rechercher des mises à jour…") {
                updater.checkNow()
            }
        }
    }
}

/// FLU-80: « Installer Fluence x.y.z » at the top of the menu bar menu, alone above a
/// separator, while a downloaded version waits. One click installs and relaunches. During a
/// recording it is greyed out and says when: « À la fin de la réunion » / « de la dictée ».
private struct UpdateReadyMenuItem: View {
    private let updater = AppUpdater.shared

    var body: some View {
        let item = updater.menuItem
        if let title = item.title {
            Button {
                updater.install(from: .menu)
            } label: {
                if item.isEnabled {
                    // Palette rendering keeps the accent: a plain symbol is drawn as a template.
                    Image(systemName: "arrow.down.circle")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(DS.Color.accent)
                } else {
                    Image(systemName: "arrow.down.circle")
                }
                Text(title)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                }
            }
            .disabled(!item.isEnabled)

            Divider()
        }
    }
}

private struct MenuContent: View {
    @Bindable var controller: DictationController
    @State private var settings = Settings.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var download = ParakeetDownload.shared

    /// FLU-29: the same download as Réglages › Transcription and the onboarding.
    private var parakeetItemTitle: String {
        if let fraction = download.fraction { return "Téléchargement de Parakeet… " + FrenchFormat.percent(fraction) }
        return download.isReady ? "Modèles Parakeet installés ✓" : "Télécharger les modèles Parakeet…"
    }

    var body: some View {
        // FLU-158: the microphone, to switch it in one click.
        MenuBarMicrophoneMenu()
        Divider()

        // FLU-80: a downloaded update, alone in its section.
        UpdateReadyMenuItem()

        // FLU-59: the way back to the app from the menu bar, first and plain.
        Button {
            AppPresence.shared.showMainWindow(openWindow: openWindow)
        } label: {
            Label("Ouvrir Fluence", systemImage: "macwindow")
        }

        Divider()

        Button(controller.state.isActive ? "⏹ Arrêter la dictée" : "Démarrer la dictée") {
            if controller.state.isActive {
                controller.stopButtonRecording()
            } else {
                controller.startButtonRecording()
            }
        }

        Text("Maintenir \(ShortcutLabel.display(settings.pushToTalkKey.shortName)) pour dicter")

        Divider()

        Picker("Langue", selection: Binding(
            get: { settings.dictationLanguage },
            set: { language in
                settings.dictationLanguage = language
                settings.prewarmCurrentEngine()
            }
        )) {
            Text("Français").tag(DictationLanguage.french)
            Text("English").tag(DictationLanguage.english)
            Text("Auto").tag(DictationLanguage.auto)
            if ![.french, .english, .auto].contains(settings.dictationLanguage) {
                Text(settings.dictationLanguage.displayName).tag(settings.dictationLanguage)
            }
        }

        Button("Basculer la langue (\(settings.dictationLanguage.shortDisplay))") {
            settings.toggleLanguage()
        }
        .keyboardShortcut("l", modifiers: .option)

        Picker("Raccourci Push-to-talk", selection: Binding(
            get: { settings.pushToTalkKey },
            set: { key in
                // FLU-37: never the Command Mode key (the list below leaves it out already).
                guard key == settings.pushToTalkKey || ShortcutChoice.refusal(key, isCommand: false) == nil else {
                    NSSound.beep()
                    return
                }
                settings.pushToTalkKey = key
                // The event tap listens for one key; move it to the new one.
                controller.reloadHotkey()
            }
        )) {
            if !PushToTalkKey.allCases.contains(settings.pushToTalkKey) {
                Text(settings.pushToTalkKey.displayName).tag(settings.pushToTalkKey)
            }
            ForEach(PushToTalkKey.allCases.filter { $0 == settings.pushToTalkKey || ShortcutChoice.refusal($0, isCommand: false) == nil }, id: \.self) { key in
                Text(key.displayName).tag(key)
            }
        }

        Toggle("Mode comparaison", isOn: $settings.compareMode)

        if !settings.compareMode {
            // FLU-134: in Précis the local engine is only the fallback.
            if let sent = settings.sentCloud {
                Text("Voix : \(sent.displayName)")
            }
            Picker(settings.sentCloud == nil ? "Moteur" : "Secours", selection: $settings.engine) {
                ForEach(SpeechEngineChoice.allCases, id: \.self) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
        }

        // MARK: FLU-5 text
        Picker("Nettoyage", selection: $settings.cleanupLevel) {
            ForEach(CleanupLevel.allCases, id: \.self) { level in
                Text(level.title).tag(level)
            }
        }
        if settings.cleanupLevel.usesModel, let reason = FoundationModelFormatter.unavailableReason {
            Text(reason).font(.caption)
        }
        // MARK: end FLU-5 text

        Toggle("Formatage code & terminaux", isOn: $settings.appAwareStylesEnabled)
        Toggle("Snippets vocaux", isOn: $settings.snippetsEnabled)
        Toggle("Mode Commande (\(ShortcutLabel.display(settings.commandModeKey.shortName)))", isOn: Binding(
            get: { settings.commandModeEnabled },
            set: { on in
                if on { ShortcutChoice.enableCommandMode() } else { settings.commandModeEnabled = false }
                controller.reloadHotkey()
            }
        ))
        Toggle("Son", isOn: $settings.soundEnabled)

        Divider()

        // MARK: Notetaker (capture)
        MeetingMenuItems(controller: MeetingController.shared)
        Divider()
        // MARK: end Notetaker (capture)

        Button("Corriger la dernière dictée…") {
            AppPresence.shared.becomeRegular()
            openWindow(id: "correction")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(.delete, modifiers: .option)

        Button("Afficher la comparaison des moteurs") {
            AppPresence.shared.becomeRegular()
            openWindow(id: "comparison")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("d")

        // MARK: Notetaker (library)
        MeetingsMenuButton()

        // Downloading ~600 MB on the first hold would look like a hang: it is done only when
        // the user asks for it, here, in Réglages or in the onboarding (FLU-29).
        if settings.engine == .parakeet {
            Button(parakeetItemTitle) { download.start() }
                .disabled(download.isDownloading || download.isReady)
        }

        // FLU-149: the same for Cohere's 1,5 Go.
        if settings.engine == .cohere {
            let cohere = CohereDownload.shared
            Button(cohere.isReady ? "Modèle Cohere installé ✓" : "Télécharger Cohere Transcribe…") { cohere.start() }
                .disabled(cohere.isDownloading || cohere.isReady)
        }

        if settings.engine == .whisper {
            let isLoaded = WhisperModels.isDownloaded(variant: settings.whisperModel)
            Button(isLoaded ? "Modèle Whisper prêt ✓" : "Télécharger le modèle Whisper…") {
                let model = settings.whisperModel
                Task.detached(priority: .utility) {
                    try? await WhisperModels.shared.prepare(variant: model)
                }
            }
            .disabled(isLoaded)
        }

        if let problem = RunStore.shared.problem {
            Text(problem).font(.caption)
        }

        // MARK: FLU-5 input
        Button("Configurer Fluence…") { OnboardingWindow.shared.show() }
        UpdateMenuButton(inMenuBar: true)

        switch Permissions.accessibilityState {
        case .wedged:
            // FLU-37: the onboarding's « Réparer l'Accessibilité » page.
            Button("Réparer l'Accessibilité…") { OnboardingWindow.shared.show() }
        case .missing:
            Button("Autoriser l'Accessibilité…") { Permissions.openAccessibilitySettings() }
        case .granted:
            EmptyView()
        }
        if !Permissions.hasMicrophone {
            // Never asked yet: Fluence is not in the pane, so ask (as the onboarding does).
            Button("Autoriser le micro…") {
                if Permissions.microphoneUndecided {
                    Task { _ = await Permissions.requestMicrophone() }
                } else {
                    Permissions.openMicrophoneSettings()
                }
            }
        }

        Divider()

        Button("Réglages…") {
            AppPresence.shared.becomeRegular()
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",", modifiers: .command)

        Button("Quitter Fluence") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
