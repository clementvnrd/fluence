import AppKit
import FluenceCore
import Observation
import SwiftUI

/// "Set up Fluence" (FLU-5, FLU-158): a first-run window in five steps — the two permissions,
/// the microphone, the shortcuts, a real try, and the optional meetings page.
///
/// Shown at launch while Accessibility or the Microphone is missing, and from the menu at
/// any time. An AppKit window rather than a SwiftUI scene so the app delegate can open it
/// at launch, where SwiftUI's `openWindow` isn't reachable.
@MainActor
final class OnboardingWindow {
    static let shared = OnboardingWindow()

    /// Dictation cannot work without these two.
    static var isNeeded: Bool {
        !Permissions.hasAccessibility || !Permissions.hasMicrophone
    }

    private var window: NSWindow?
    /// The app's dictation, for the « Raccourcis » and « Essayer » steps (FLU-37); set by the
    /// app delegate.
    var controller: DictationController?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: DS.Onboarding.size),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Configurer Fluence"
            // FLU-12: the sidebar runs under the title bar, as in the main window.
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            // Closing tears the page down, so the « Micro » level meter and the shortcut probe
            // stop with it.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                Task { @MainActor in OnboardingWindow.shared.closed() }
            }
            self.window = window
        }
        guard let window else { return }
        AppPresence.shared.becomeRegular()
        // Fresh each time it is opened.
        if !window.isVisible {
            window.contentViewController = NSHostingController(
                rootView: OnboardingView(controller: controller) { [weak window] in window?.close() }
            )
            window.setContentSize(DS.Onboarding.size)
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func closed() {
        controller?.shortcutProbe = nil
        window?.contentViewController = nil
    }
}

// MARK: - Model

@MainActor
@Observable
final class OnboardingModel {
    enum Step: Int, CaseIterable, Identifiable {
        /// Micro and Accessibilité on one page. `tryIt` is « Essayer »: a first dictation typed
        /// into a field on the page (FLU-37).
        case permissions, microphone, shortcuts, tryIt, meetings

        var id: Int { rawValue }

        var name: String {
            switch self {
            case .permissions: "Autorisations"
            case .microphone: "Micro"
            case .shortcuts: "Raccourcis"
            case .tryIt: "Essayer"
            case .meetings: "Réunions"
            }
        }
    }

    /// The steps this window walks through, fixed when it opens.
    let steps: [Step]
    var step: Step

    private(set) var accessibility = Permissions.accessibilityState
    private(set) var hasMicrophone = Permissions.hasMicrophone
    private(set) var hasCalendar = Permissions.hasCalendar
    /// FLU-37: « Réparer » was clicked; the page waits for the user to switch Fluence on again
    /// (« Réactivez Fluence ») and moves on by itself once macOS applies it.
    private(set) var isRepairing = false
    /// FLU-144: another dictation app's data is on this Mac, so « Réunions » offers to import it.
    let importFound = OtherAppsImport.anyFound

    /// « Raccourcis »: which shortcut was held since the step opened (no dictation starts).
    private(set) var dictationReceived = false
    private(set) var commandReceived = false

    init() {
        // The shortcuts are probed and the try types through the app's controller.
        let steps = Step.allCases.filter { ![.shortcuts, .tryIt].contains($0) || OnboardingWindow.shared.controller != nil }
        self.steps = steps
        step = DevPreview.onboardingStep.flatMap(Step.init(rawValue:)) ?? .permissions
    }

    var permissionsGranted: Bool { accessibility == .granted && hasMicrophone }

    /// 1-based position, for « Étape 2 sur 5 » and the step's circle.
    func number(of step: Step) -> Int { (steps.firstIndex(of: step) ?? 0) + 1 }

    /// Done: granted, tried, or a choice already walked past.
    func isDone(_ step: Step) -> Bool {
        switch step {
        case .permissions: permissionsGranted
        case .microphone, .shortcuts: number(of: step) < number(of: self.step)
        case .tryIt: tryDone
        case .meetings: false
        }
    }

    // MARK: FLU-37 « Essayer »

    /// What the field holds: typed by the dictation, editable by the user. Never stored.
    var tryText = ""
    /// The controller's last ending when the step opened: only later ones count.
    var tryBaseline: UInt64 = 0
    private(set) var tryDone = false

    func markTryDone() { tryDone = true }

    func received(command: Bool) {
        if command { commandReceived = true } else { dictationReceived = true }
    }

    /// Re-reads every grant. When the permissions have just been granted, moves on by itself —
    /// the user is in System Settings and shouldn't have to come back to click Next.
    func refresh() {
        let wasGranted = permissionsGranted
        accessibility = Permissions.accessibilityState
        hasMicrophone = Permissions.hasMicrophone
        hasCalendar = Permissions.hasCalendar
        if accessibility == .granted { isRepairing = false }
        if step == .permissions, !wasGranted, permissionsGranted { advance() }
    }

    func advance() {
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return }
        step = steps[index + 1]
    }

    func back() {
        guard let index = steps.firstIndex(of: step), index > 0 else { return }
        step = steps[index - 1]
    }

    /// FLU-37 « Réparer »: Fluence's own Accessibility row is removed and macOS asks again.
    func repairAccessibility() {
        isRepairing = true
        Task {
            await Permissions.repairAccessibility()
            refresh()
        }
    }
}

/// The selected microphone's level while the « Micro » step is on screen: the same capture
/// and routing as a dictation, so « Automatique » never opens a Bluetooth headset's microphone
/// (which would switch it to call mode) unless that headset is chosen.
@MainActor
@Observable
final class MicLevelMeter {
    private(set) var level: Float = 0
    @ObservationIgnored private let capture = AudioCapture()

    func start(deviceUID: String) {
        stop()
        do {
            try capture.start(
                deviceUID: deviceUID,
                onBuffer: { _ in },
                onLevel: { [weak self] level, _ in Task { @MainActor in self?.level = level } },
                onInterrupted: { [weak self] _ in Task { @MainActor in self?.level = 0 } }
            )
        } catch {
            Log.audio.error("onboarding level meter: \(error.localizedDescription)")
        }
    }

    func stop() {
        capture.stop()
        level = 0
    }
}

// MARK: - View

/// FLU-12 (mock-up 10), FLU-158 (s3 mock-ups): the steps down a sidebar with a progress bar,
/// the current step on the right — a symbol, a title, its controls.
private struct OnboardingView: View {
    let controller: DictationController?
    let onDone: () -> Void

    @State private var model = OnboardingModel()
    @State private var download = ParakeetDownload.shared
    @State private var settings = Settings.shared
    @State private var inputs = InputDevices.shared
    @State private var meter = MicLevelMeter()
    @State private var isImporting = false
    @Bindable private var notetaker = NotetakerSettings.shared
    /// FLU-37: the « Essayer » field has the focus, so the dictation types into it.
    @FocusState private var tryFieldFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            detail
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(width: DS.Onboarding.size.width, height: DS.Onboarding.size.height)
        .task {
            // FLU-158: Parakeet is always installed; a missing model starts downloading now.
            download.start()
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: DS.Onboarding.poll)
            }
        }
        .task(id: model.step) {
            // « Raccourcis »: a held shortcut is reported, no dictation starts.
            controller?.shortcutProbe = model.step == .shortcuts ? { [model] in model.received(command: $0) } : nil
            // FLU-37: on « Essayer », only dictations from now on count, and the field takes
            // the focus (after the page has appeared, or the focus does not stick).
            guard model.step == .tryIt else { return }
            model.tryBaseline = controller?.lastEnding?.id ?? 0
            try? await Task.sleep(for: .milliseconds(150))
            tryFieldFocused = true
        }
        .task(id: meterKey) {
            // The microphone is open only while « Micro » is on screen, on the chosen device.
            meter.stop()
            guard model.step == .microphone, model.hasMicrophone else { return }
            meter.start(deviceUID: settings.selectedMicrophoneUID)
        }
        .onDisappear {
            controller?.shortcutProbe = nil
            meter.stop()
        }
        .onChange(of: tryPhase) { _, phase in
            guard phase == .success else { return }
            model.markTryDone()
            // Return is « Suivant » now, not a new line in the field.
            tryFieldFocused = false
        }
        .sheet(isPresented: $isImporting) { ImportSheet() }
    }

    private var meterKey: String {
        "\(model.step == .microphone && model.hasMicrophone) \(settings.selectedMicrophoneUID)"
    }

    /// FLU-37: which look the « Essayer » step has, from the controller and the field.
    private var tryPhase: TryDictation.Phase {
        guard model.step == .tryIt, let controller else { return .waiting }
        let ending = controller.lastEnding.flatMap { $0.id > model.tryBaseline ? $0.kind : nil }
        return TryDictation.phase(
            requiredGranted: model.permissionsGranted,
            isDictating: controller.state.isActive,
            lastEnding: ending,
            fieldHasText: !model.tryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private var key: String { ShortcutLabel.display(settings.pushToTalkKey.shortName) }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: 40)
            HStack(spacing: 10) {
                AquaOrbView(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Fluence").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.Color.ink)
                    Text("Premiers réglages · 2\u{00A0}min").font(DS.Font.caption).foregroundStyle(DS.Color.inkSecondary)
                }
            }
            .padding(.leading, 10)
            .padding(.bottom, DS.Space.wide)

            ForEach(model.steps) { step in
                Button {
                    withAnimation(DS.Motion.panel) { model.step = step }
                } label: {
                    stepRow(step)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 6) {
                Text("Étape \(model.number(of: model.step)) sur \(model.steps.count)")
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Color.inkSecondary)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DS.Color.seam)
                        Capsule().fill(DS.Color.accent).frame(width: geometry.size.width * progress)
                    }
                }
                .frame(height: 4)
                parakeetLine.padding(.top, DS.Space.snug)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, DS.Space.wide)
        }
        .padding(.horizontal, DS.Space.base)
        .frame(width: DS.Onboarding.stepColumnWidth)
        .frame(maxHeight: .infinity)
        .background(DS.Color.chassis)
        .overlay(alignment: .trailing) { Rectangle().fill(DS.Color.seam).frame(width: 1) }
    }

    private var progress: CGFloat {
        CGFloat(model.number(of: model.step)) / CGFloat(max(1, model.steps.count))
    }

    /// FLU-158: Parakeet's download, running on while the user moves through the steps.
    @ViewBuilder
    private var parakeetLine: some View {
        if let fraction = download.fraction {
            HStack(spacing: 5) {
                Text("Parakeet").foregroundStyle(DS.Color.inkSecondary)
                Spacer(minLength: 4)
                Text("↓ " + FrenchFormat.percent(fraction)).monospacedDigit().foregroundStyle(DS.Color.accent)
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
        } else if download.phase == .failed {
            Button { download.start() } label: {
                Label("Parakeet : réessayer", systemImage: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Color.amberText)
            }
            .buttonStyle(.plain)
        }
    }

    private func stepRow(_ step: OnboardingModel.Step) -> some View {
        let isCurrent = model.step == step
        let isDone = model.isDone(step)
        let isWedged = step == .permissions && model.accessibility == .wedged
        return HStack(spacing: 10) {
            ZStack {
                if isWedged {
                    // FLU-37: the switch shows on, macOS ignores it.
                    Circle().fill(DS.Color.meterAmber)
                    Image(systemName: "exclamationmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                } else if isDone {
                    Circle().fill(DS.Color.accent)
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                } else {
                    Circle().strokeBorder(isCurrent ? DS.Color.accent : DS.Color.seam, lineWidth: 1.5)
                    Text("\(model.number(of: step))")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(isCurrent ? DS.Color.accent : DS.Color.silkscreen)
                }
            }
            .frame(width: 20, height: 20)
            Text(step.name)
                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent || isDone ? DS.Color.ink : DS.Color.inkSecondary)
            Spacer(minLength: 0)
            if step == .meetings {
                Text("optionnel").font(.system(size: 10, weight: .medium)).foregroundStyle(DS.Color.silkscreen)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background {
            if isCurrent { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Color.selection) }
        }
        .contentShape(Rectangle())
    }

    // MARK: Detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            let head = self.head
            Image(systemName: head.symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(head.tone.color)
                .frame(width: 60, height: 60)
                .background(Circle().fill(head.tone.halo))
                .padding(.bottom, DS.Space.wide)
            HStack(spacing: 6) {
                Text(head.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(DS.Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let info = head.info { InfoButton(text: info).padding(.top, 3) }
            }
            .padding(.bottom, DS.Space.snug)
            if !head.body.isEmpty {
                Text(head.body)
                    .font(DS.Font.body)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, DS.Space.wide)
            }

            content
            Spacer(minLength: DS.Space.base)
            controls
        }
        .padding(.horizontal, 36)
        .padding(.top, 48)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.Color.panel)
    }

    @ViewBuilder
    private var content: some View {
        if let repair = repairPhase {
            // FLU-37 (mock-up 01, variant A): Fluence's row in System Settings, drawn.
            AccessibilityRowSketch(isOn: repair == .wedged)
            if repair == .waitingForUser {
                HStack(spacing: 8) {
                    SpinningArc(size: 13, lineWidth: 2)
                    Text("En attente de macOS…").font(DS.Font.caption).foregroundStyle(DS.Color.inkSecondary)
                }
                .padding(.top, DS.Space.base)
            }
        } else {
            switch model.step {
            case .permissions: permissions
            case .microphone: microphones
            case .shortcuts: shortcuts
            case .tryIt:
                // FLU-37 (mock-up 02): the field the real dictation types into.
                TryField(
                    phase: tryPhase,
                    key: key,
                    text: $model.tryText,
                    liveText: controller?.transcript ?? "",
                    level: controller?.level ?? 0,
                    focus: $tryFieldFocused
                )
                if tryPhase == .success { ShortcutsLink().padding(.top, DS.Space.base) }
            case .meetings: meetings
            }
        }
    }

    // MARK: 1 — Autorisations

    private var permissions: some View {
        VStack(alignment: .leading, spacing: DS.Space.snug) {
            WellRow(symbol: "mic.fill", title: "Micro", isHighlighted: !model.hasMicrophone) {
                if model.hasMicrophone {
                    GrantBadge(text: "Autorisé", isOK: true)
                } else {
                    InfoButton(text: "Pour vous entendre pendant une dictée, ou une réunion que vous avez acceptée. Retirable à tout moment dans Réglages Système.", subject: "Micro")
                    PrimaryButton(title: Permissions.microphoneUndecided ? "Autoriser" : "Ouvrir Réglages", height: 26) {
                        if Permissions.microphoneUndecided {
                            Task { _ = await Permissions.requestMicrophone() }
                        } else {
                            Permissions.openMicrophoneSettings()
                        }
                    }
                }
            }
            WellRow(symbol: "accessibility", title: "Accessibilité", isHighlighted: model.accessibility != .granted) {
                if model.accessibility == .granted {
                    GrantBadge(text: "Autorisé", isOK: true)
                } else {
                    InfoButton(text: "Pour voir votre raccourci dans toutes les apps et taper le texte au curseur. Fluence ignore toutes les autres touches. "
                        + "Sans elle, seuls les raccourcis avec une touche (\(PushToTalkKey.keyedExample)) marchent, et le texte reste dans Transcriptions.", subject: "Accessibilité")
                    // FLU-37: macOS's prompt first (it puts Fluence in the list), System Settings next.
                    PrimaryButton(title: Permissions.accessibilityPromptShown ? "Ouvrir Réglages" : "Autoriser", height: 26) {
                        Permissions.requestAccessibility()
                    }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: settings.anyCloud == nil ? "lock.fill" : "scope").font(.system(size: 10))
                // FLU-134: in Précis the sound does leave this computer.
                Text(settings.anyCloud.map(TranscriptionRoute.sentNote) ?? "Le son ne quitte pas ce Mac.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(DS.Font.caption)
            .foregroundStyle(DS.Color.inkSecondary)
            .padding(.top, DS.Space.snug)
        }
    }

    // MARK: 2 — Micro

    private var microphones: some View {
        ScrollView {
            VStack(spacing: DS.Space.snug) {
                microphoneCard(nil)
                ForEach(inputs.list) { microphoneCard($0) }
            }
        }
        .scrollIndicators(.automatic)
    }

    /// One choice: « Automatique » (nil, which names the microphone it picks) or a device. The
    /// chosen one shows its live level.
    private func microphoneCard(_ device: AudioInputDevice?) -> some View {
        let isSelected = device.map { settings.selectedMicrophoneUID == $0.id }
            ?? (MicrophoneAvailability.state(selectedUID: settings.selectedMicrophoneUID, availableUIDs: []) == .system)
        let name = device?.name ?? "Automatique"
        return Button {
            settings.selectMicrophone(device)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.silkscreen)
                    Image(systemName: device?.iconName ?? "wand.and.stars")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isSelected ? DS.Color.accent : DS.Color.inkSecondary)
                        .frame(width: 20)
                    Text(name).font(isSelected ? DS.Font.bodyEmphasis : DS.Font.body).foregroundStyle(DS.Color.ink).lineLimit(1)
                    if device == nil { AccentChip(text: "Recommandé") }
                    Spacer(minLength: 0)
                }
                if isSelected {
                    HStack(spacing: 10) {
                        if model.hasMicrophone {
                            MiniWave(isActive: true, level: meter.level, count: 24, maxHeight: 12)
                        } else {
                            GrantBadge(text: "Micro non autorisé", isOK: false)
                        }
                        Spacer(minLength: 8)
                        if device == nil {
                            Text(MicrophoneName.inUse(inputs.list, selectedUID: MicrophoneAvailability.systemUID)?.name ?? "Micro système")
                                .font(DS.Font.caption)
                                .foregroundStyle(DS.Color.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.leading, 58)
                }
            }
            .padding(.horizontal, DS.Space.roomy)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? DS.Color.selection : DS.Color.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? DS.Color.accent.opacity(0.6) : .clear, lineWidth: 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: 3 — Raccourcis

    @ViewBuilder
    private var shortcuts: some View {
        if let controller {
            VStack(alignment: .leading, spacing: DS.Space.snug) {
                WellRow(symbol: "waveform", title: "Dicter") {
                    received(model.dictationReceived)
                    ShortcutRecorder(controller: controller, isCommand: false)
                    // The switch's column in the row below, so both recorders line up.
                    Color.clear.frame(width: 34, height: 1)
                }
                WellRow(
                    symbol: "wand.and.rays",
                    title: "Mode Commande",
                    info: "Sélectionnez un texte, maintenez le raccourci et dites comment le réécrire."
                ) {
                    if settings.commandModeEnabled {
                        received(model.commandReceived)
                        ShortcutRecorder(controller: controller, isCommand: true)
                    }
                    RowToggle(isOn: Binding(
                        get: { settings.commandModeEnabled },
                        set: { on in
                            if on { ShortcutChoice.enableCommandMode() } else { settings.commandModeEnabled = false }
                            controller.reloadHotkey()
                        }
                    ), label: "Mode Commande")
                    .frame(width: 34)
                }
                if settings.commandModeEnabled, !FoundationModelFormatter.isAvailable {
                    Text("Le Mode Commande nécessite Apple Intelligence sur ce Mac.")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Color.amberText)
                        .padding(.leading, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func received(_ isReceived: Bool) -> some View {
        if isReceived {
            GrantBadge(text: "Reçu", isOK: true)
        } else {
            Text("À tester").font(DS.Font.caption).foregroundStyle(DS.Color.silkscreen).fixedSize()
        }
    }

    // MARK: 5 — Réunions

    private var meetings: some View {
        VStack(alignment: .leading, spacing: DS.Space.snug) {
            WellRow(symbol: "phone.bubble", title: "Proposer des notes pendant un appel") {
                RowToggle(isOn: $notetaker.detectMeetings, label: "Proposer des notes pendant un appel")
            }
            WellRow(
                symbol: "calendar",
                title: "Calendrier : nommer les réunions",
                info: "Les notes reprennent le titre de l'événement et les invités. Le calendrier est lu sur ce Mac, rien n'en est envoyé."
            ) {
                if model.hasCalendar {
                    GrantBadge(text: "Autorisé", isOK: true)
                } else {
                    CapButton(title: Permissions.calendarUndecided ? "Autoriser" : "Ouvrir Réglages", height: 26) {
                        if Permissions.calendarUndecided {
                            Task { _ = await Permissions.requestCalendar() }
                        } else {
                            Permissions.openCalendarSettings()
                        }
                    }
                }
            }
            // FLU-144: only when another app's data is on this Mac.
            if model.importFound {
                WellRow(symbol: ImportCopy.symbol, title: ImportCopy.title, info: ImportCopy.info(settings.historyRetention)) {
                    CapButton(title: "Importer…", height: 26) { isImporting = true }
                }
            }
            Text("Rien n'est enregistré sans votre clic.")
                .font(DS.Font.caption)
                .foregroundStyle(DS.Color.inkSecondary)
                .padding(.top, DS.Space.snug)
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: DS.Space.snug) {
            if model.step != model.steps.first {
                Button("Retour") { withAnimation(DS.Motion.panel) { model.back() } }
                    .buttonStyle(.plain)
                    .font(DS.Font.label)
                    .foregroundStyle(DS.Color.inkSecondary)
            }
            Spacer()
            if let repair = repairPhase {
                CapButton(title: "Plus tard", height: 32) {
                    withAnimation(DS.Motion.panel) { model.advance() }
                }
                .keyboardShortcut(.cancelAction)
                if repair == .wedged {
                    DefaultActionPill(title: "Réparer", systemImage: "wrench.and.screwdriver.fill") {
                        model.repairAccessibility()
                    }
                } else {
                    CapButton(title: "Rouvrir Réglages Système", height: 32) {
                        Permissions.openAccessibilitySettings()
                    }
                }
            } else if model.step == .permissions, !model.permissionsGranted {
                // Moves on with the permissions still off, so the step never looks done.
                CapButton(title: "Plus tard", height: 32) {
                    withAnimation(DS.Motion.panel) { model.advance() }
                }
                .keyboardShortcut(.cancelAction)
            } else if model.step == .tryIt, tryPhase != .success {
                // Skippable: dictation works the same without the test.
                CapButton(title: "Passer", height: 32) {
                    withAnimation(DS.Motion.panel) { model.advance() }
                }
                .keyboardShortcut(.cancelAction)
            } else if model.step == model.steps.last {
                DefaultActionPill(title: "Terminer", systemImage: "checkmark", action: onDone)
            } else {
                DefaultActionPill(title: "Suivant", systemImage: "chevron.right") {
                    withAnimation(DS.Motion.panel) { model.advance() }
                }
            }
        }
    }

    // MARK: Copy

    private struct Head {
        var symbol: String
        var title: String
        var body = ""
        /// An ⓘ beside the title.
        var info: String?
        var tone: Tone = .accent
    }

    /// The symbol's colour: the accent for a step, amber for something to repair (FLU-37),
    /// green once dictation is proven to work.
    private enum Tone {
        case accent, attention, success

        var color: Color {
            switch self {
            case .accent: DS.Color.accent
            case .attention: DS.Color.meterAmber
            case .success: DS.Color.meterGreen
            }
        }

        var halo: Color {
            switch self {
            case .accent: DS.Color.selection
            case .attention: DS.Color.meterAmber.opacity(0.14)
            case .success: DS.Color.meterGreen.opacity(0.14)
            }
        }
    }

    /// FLU-37: the two repair pages of the permissions step.
    private enum RepairPhase {
        /// « Réparer l'Accessibilité »: the switch shows on, macOS ignores it.
        case wedged
        /// « Réactivez Fluence »: the row was reset, waiting for the user to switch it on.
        case waitingForUser
    }

    private var repairPhase: RepairPhase? {
        guard model.step == .permissions else { return nil }
        switch model.accessibility {
        case .wedged: return .wedged
        case .missing where model.isRepairing: return .waitingForUser
        default: return nil
        }
    }

    private var head: Head {
        switch model.step {
        case .permissions where repairPhase == .wedged:
            Head(
                symbol: "accessibility",
                title: "Réparer l'Accessibilité",
                body: "macOS affiche l'interrupteur de Fluence, mais ne l'applique plus.",
                info: "Cela arrive souvent après une mise à jour de Fluence : macOS garde l'ancienne autorisation. "
                    + "Réparer ne retire que la ligne de Fluence, puis macOS vous la redemande.",
                tone: .attention
            )
        case .permissions where repairPhase == .waitingForUser:
            Head(
                symbol: "accessibility",
                title: "Réactivez Fluence",
                body: "Dans la liste qui s'ouvre, activez Fluence. Cette fenêtre passe à la suite toute seule.",
                tone: .attention
            )
        case .permissions:
            Head(symbol: "lock.open", title: "Deux autorisations")
        case .microphone:
            Head(symbol: "mic.fill", title: "Choisissez le micro", body: "Parlez : la barre doit bouger.")
        case .shortcuts:
            Head(symbol: "keyboard", title: "Vos raccourcis", body: "Maintenez-les pour les tester.")
        case .tryIt:
            Head(
                symbol: tryPhase == .success ? "checkmark" : "waveform",
                title: tryPhase == .success ? "Fluence est prêt" : "Essayez la dictée",
                body: tryLede,
                tone: tryPhase == .success ? .success : .accent
            )
        case .meetings:
            Head(symbol: "person.2.wave.2", title: "Réunions")
        }
    }

    /// « Essayer »: a line only once it worked, or when it cannot work yet.
    private var tryLede: String {
        switch tryPhase {
        case .success: "Maintenez \(key) dans n'importe quelle app."
        case .blocked: "La dictée a besoin de l'Accessibilité et du micro."
        case .waiting, .dictating, .nothingHeard: ""
        }
    }
}

/// A row in a well card (s3 mock-ups): symbol, title, an optional ⓘ, then its controls. Ringed
/// in the accent while it waits for the user.
private struct WellRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var info: String?
    var isHighlighted = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Color.accent)
                .frame(width: 20)
            Text(title).font(DS.Font.bodyEmphasis).foregroundStyle(DS.Color.ink).lineLimit(1)
            if let info { InfoButton(text: info, subject: title) }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, DS.Space.roomy)
        .frame(minHeight: 50)
        .background(isHighlighted ? DS.Color.selection : DS.Color.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isHighlighted ? DS.Color.accent.opacity(0.6) : .clear, lineWidth: 1.5)
        )
    }
}

/// FLU-37: Fluence's row in Réglages Système › Accessibilité, drawn — the paradox in one
/// picture: the switch on and « Ignoré par macOS », or, after « Réparer », off and ringed in
/// blue where the user is to switch it on. A drawing, not a control.
private struct AccessibilityRowSketch: View {
    let isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            AquaOrbView(size: 20)
            Text("Fluence").font(DS.Font.bodyEmphasis).foregroundStyle(DS.Color.ink)
            if isOn { GrantBadge(text: "Ignoré par macOS", isOK: false) }
            Spacer()
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? DS.Color.accent : DS.Color.seam)
                Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5).padding(2)
            }
            .frame(width: 32, height: 18)
            .overlay {
                if !isOn { Capsule().strokeBorder(DS.Color.accent, lineWidth: 2).padding(-4) }
            }
        }
        .padding(.horizontal, DS.Space.roomy)
        .frame(height: 46)
        .background(DS.Color.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topLeading) {
            Text("Réglages Système › Accessibilité")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(DS.Color.silkscreen)
                .offset(x: 2, y: -16)
        }
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
    }
}

/// The page's main action (FLU-37): the primary pill with the Return glyph, and Return does it.
private struct DefaultActionPill: View {
    let title: String
    var systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .semibold))
                Image(systemName: "return").font(.system(size: 10, weight: .semibold)).opacity(0.7)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background {
                Capsule()
                    .fill(LinearGradient(colors: DS.Gradient.aqua, startPoint: .top, endPoint: .bottom))
                    .shadow(color: DS.Color.focusRing.opacity(0.35), radius: 6, x: 0, y: 2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .fixedSize()
    }
}

/// FLU-37 « Essayer » (mock-up 02): a focused, editable field the real dictation types into —
/// proof that the shortcut, the microphone, the engine and the typing all work. Waiting:
/// « Maintenez <raccourci> et parlez »; dictating: blue border, live text, the orb and the
/// level; done: the typed text and « Ça marche »; nothing heard: « Aucun son reçu » and a
/// microphone menu.
private struct TryField: View {
    let phase: TryDictation.Phase
    let key: String
    @Binding var text: String
    let liveText: String
    let level: Float
    var focus: FocusState<Bool>.Binding

    private var isDictating: Bool { phase == .dictating }

    private var border: Color {
        switch phase {
        case .dictating: DS.Color.accent
        case .success: DS.Color.meterGreen.opacity(0.6)
        case .nothingHeard: DS.Color.meterAmber.opacity(0.6)
        case .waiting, .blocked: DS.Color.selectionEdge
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextField("", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .foregroundStyle(DS.Color.ink)
                    .lineLimit(1...4)
                    .focused(focus)
                    .accessibilityLabel("Champ d'essai de la dictée")
                if text.isEmpty {
                    placeholder
                        .padding(.leading, 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                switch phase {
                case .dictating:
                    AquaOrbView(size: 18, isActive: true, isListening: true)
                    MiniWave(isActive: true, level: level, count: 9, maxHeight: 14)
                    Text("Relâchez pour écrire").font(DS.Font.caption).foregroundStyle(DS.Color.inkSecondary)
                case .success:
                    GrantBadge(text: "Ça marche", isOK: true)
                case .nothingHeard:
                    GrantBadge(text: "Aucun son reçu", isOK: false)
                    Spacer()
                    MicrophoneMenu()
                case .waiting, .blocked:
                    EmptyView()
                }
            }
            .frame(height: 26)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 140)
        .background(DS.Color.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(border, lineWidth: isDictating ? 1.5 : 1)
        )
        .shadow(
            color: isDictating ? DS.Shadow.glow.color : DS.Shadow.raised.color,
            radius: isDictating ? DS.Shadow.glow.radius : DS.Shadow.raised.radius,
            y: 2
        )
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
    }

    @ViewBuilder
    private var placeholder: some View {
        if isDictating {
            // The engine's text so far (Apple streams it; Parakeet gives it at release).
            Text(liveText).font(.system(size: 15)).foregroundStyle(DS.Color.inkSecondary).lineLimit(4)
        } else {
            HStack(spacing: 6) {
                Text("Maintenez").foregroundStyle(DS.Color.silkscreen)
                KeyCap(text: key)
                Text("et parlez").foregroundStyle(DS.Color.silkscreen)
            }
            .font(.system(size: 15))
        }
    }
}

/// « Tous les raccourcis » under the proof: the gestures legend, in a popover.
private struct ShortcutsLink: View {
    @State private var isShowing = false

    var body: some View {
        Button { isShowing.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: "keyboard").font(.system(size: 11))
                Text("Tous les raccourcis").font(DS.Font.label)
            }
            .foregroundStyle(DS.Color.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            ShortcutLegend()
                .frame(width: 380)
                .padding(16)
        }
    }
}
