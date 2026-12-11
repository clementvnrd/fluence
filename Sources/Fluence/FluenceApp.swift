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

        // Spelled with its module: inside this app, a bare `Settings` is our own preferences
        // type, which shadows SwiftUI's scene.
        SwiftUI.Settings {
            SettingsWindow(controller: delegate.controller)
        }
        .windowStyle(.hiddenTitleBar)

        // Where Fluence lives with its window closed (FLU-59): dictation, meetings, micro,
        // language and « Ouvrir Fluence » (FLU-158).
        MenuBarExtra {
            MenuContent(controller: delegate.controller)
        } label: {
            // The meeting and dictation states, and FLU-80's dot while an update waits.
            MenuBarIcon(controller: delegate.controller)
        }

        #if !FLUENCE_WITHOUT_WISPR  // FLU-158: compare mode is a developer tool, out of public builds
        Window(AppDelegate.comparisonTitle, id: "comparison") {
            ComparisonWindow(controller: delegate.controller)
        }
        .defaultSize(width: 640, height: 560)
        .windowResizability(.contentMinSize)
        #endif
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Window titles, also used to find the windows from AppKit.
    static let mainTitle = "Fluence"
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

        // The engine's model takes seconds to load, and that cost lands on whichever
        // dictation touches it first. Warm it in the background — only when it is already
        // downloaded; nothing is downloaded behind the user's back.
        Settings.shared.prewarmCurrentEngine()

        #if !FLUENCE_WITHOUT_WISPR
        // Each `make install` relaunches the app and its windows are lost; without this the
        // comparison window would disappear on every rebuild.
        if !inBackground, AppPaths.defaults.bool(forKey: "comparisonWindowOpen") {
            Task { @MainActor in
                // Give SwiftUI time to create the scene's window, or there is no title to find.
                try? await Task.sleep(for: .milliseconds(400))
                Self.showComparisonWindow()
            }
        }
        #endif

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

    /// Goes through AppKit, not SwiftUI's `openWindow` (a view-only environment value), so
    /// the delegate can call it too.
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
/// downloaded (FLU-26), in the app menu. Hidden in a build without an update feed.
private struct UpdateMenuButton: View {
    private let updater = AppUpdater.shared

    var body: some View {
        if updater.isRunning {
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

/// The menu bar menu (FLU-158): what is done every day, plus rows at the top only while
/// something needs the user. One-time settings live in Réglages.
private struct MenuContent: View {
    @Bindable var controller: DictationController
    @State private var settings = Settings.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var download = ParakeetDownload.shared

    /// FLU-29: the same download as Réglages › Transcription and the onboarding.
    private var parakeetItemTitle: String {
        if let fraction = download.fraction { return "Téléchargement de Parakeet… " + FrenchFormat.percent(fraction) }
        return "Télécharger les modèles Parakeet…"
    }

    var body: some View {
        // FLU-80: a downloaded update, alone in its section.
        UpdateReadyMenuItem()

        let accessibility = Permissions.accessibilityState
        let microphoneMissing = !Permissions.hasMicrophone
        let problem = RunStore.shared.problem
        switch accessibility {
        case .wedged:
            // FLU-37: the onboarding's « Réparer l'Accessibilité » page.
            Button { OnboardingWindow.shared.show() } label: {
                Label("Réparer l'Accessibilité…", systemImage: "exclamationmark.triangle")
            }
        case .missing:
            Button { Permissions.openAccessibilitySettings() } label: {
                Label("Autoriser l'Accessibilité…", systemImage: "exclamationmark.triangle")
            }
        case .granted:
            EmptyView()
        }
        if microphoneMissing {
            Button {
                // Never asked yet: Fluence is not in the pane, so ask (as the onboarding does).
                if Permissions.microphoneUndecided {
                    Task { _ = await Permissions.requestMicrophone() }
                } else {
                    Permissions.openMicrophoneSettings()
                }
            } label: {
                Label("Autoriser le micro…", systemImage: "exclamationmark.triangle")
            }
        }
        // Until Parakeet is on disk Apple stands in. Downloading ~600 MB on the first hold would
        // look like a hang: only when the user asks, here, in Réglages or the onboarding (FLU-29).
        if !download.isReady {
            Button { download.start() } label: {
                Label(parakeetItemTitle, systemImage: "square.and.arrow.down")
            }
            .disabled(download.isDownloading)
        }
        if let problem {
            Text(problem).font(.caption)
        }
        if accessibility != .granted || microphoneMissing || !download.isReady || problem != nil {
            Divider()
        }

        Button {
            if controller.state.isActive {
                controller.stopButtonRecording()
            } else {
                controller.startButtonRecording()
            }
        } label: {
            if controller.state.isActive {
                Label("Arrêter la dictée", systemImage: "stop.circle")
            } else {
                Image(systemName: "mic")
                Text("Démarrer la dictée")
                Text("Ou maintenir \(ShortcutLabel.display(settings.pushToTalkKey.shortName))")
            }
        }

        // MARK: Notetaker (capture)
        MeetingMenuItems(controller: MeetingController.shared)
        // MARK: end Notetaker (capture)

        Divider()

        // FLU-158: the microphone, to switch it in one click.
        MenuBarMicrophoneMenu()

        Picker(selection: Binding(
            get: { settings.dictationLanguage },
            set: { language in
                settings.dictationLanguage = language
                settings.prewarmCurrentEngine()
            }
        )) {
            Text("Auto").tag(DictationLanguage.auto)
            Text("Français").tag(DictationLanguage.french)
            Text("English").tag(DictationLanguage.english)
            if ![.french, .english, .auto].contains(settings.dictationLanguage) {
                Text(settings.dictationLanguage.displayName).tag(settings.dictationLanguage)
            }
        } label: {
            Label("Langue : \(settings.dictationLanguage.displayName)", systemImage: "globe")
        }
        .pickerStyle(.menu)

        Divider()

        // FLU-59: the way back to the app from the menu bar.
        Button {
            AppPresence.shared.showMainWindow(openWindow: openWindow)
        } label: {
            Label("Ouvrir Fluence", systemImage: "macwindow")
        }

        Button {
            AppPresence.shared.becomeRegular()
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            Label("Réglages…", systemImage: "gearshape")
        }
        .keyboardShortcut(",", modifiers: .command)

        #if !FLUENCE_WITHOUT_WISPR
        Divider()
        Toggle("Mode comparaison", isOn: $settings.compareMode)
        Button("Afficher la comparaison des moteurs") {
            AppPresence.shared.becomeRegular()
            openWindow(id: "comparison")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("d")
        #endif

        Divider()

        Button { NSApp.terminate(nil) } label: {
            Label("Quitter Fluence", systemImage: "power")
        }
        .keyboardShortcut("q")
    }
}
