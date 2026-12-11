import AppKit
import FluenceCore
import SwiftUI

/// Snippets (FLU-12, FLU-158): spoken shortcuts — say « mon adresse », Fluence types the full
/// text. One card per snippet with its own switch; « Tester » listens once and says whether
/// what Fluence heard fires it.
struct SnippetPanel: View {
    let controller: DictationController
    @State private var store = SnippetStore.shared
    @State private var settings = Settings.shared
    @State private var query = ""
    @State private var editing: Snippet?
    @State private var isAdding = false
    /// The card whose « Tester » is listening.
    @State private var testing: Snippet.ID?
    /// What the last « Tester » heard, and for which card. On screen only, never stored.
    @State private var heard: (id: Snippet.ID, text: String)?

    private var entries: [Snippet] { store.filtered(by: query) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: DS.Space.base) {
                ContentTitle(title: "Snippets", subtitle: FrenchFormat.count(store.entries.count, "snippet"))
                Spacer(minLength: DS.Space.roomy)
                CapButton(title: "Ajouter", systemImage: "plus") { isAdding = true }
                    .keyboardShortcut("n", modifiers: .command)
            }
            .padding(.horizontal, DS.Space.panel)
            .padding(.top, 28)
            .padding(.bottom, DS.Space.roomy)

            SearchWell(text: $query, placeholder: "Rechercher parmi les snippets…")
                .padding(.horizontal, DS.Space.panel)
                .padding(.bottom, DS.Space.base)

            if entries.isEmpty {
                EmptyState(
                    systemImage: store.entries.isEmpty ? "text.badge.plus" : "magnifyingglass",
                    title: store.entries.isEmpty ? "Aucun snippet" : "Aucun résultat",
                    detail: store.entries.isEmpty
                        ? "Dites \(FrenchFormat.quoted("mon adresse")), Fluence écrit votre adresse."
                        : "Essayez une autre recherche.",
                    actionTitle: store.entries.isEmpty ? "Ajouter un snippet" : nil,
                    action: store.entries.isEmpty ? { isAdding = true } : nil
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: DS.Space.snug) {
                        ForEach(entries) { entry in
                            SnippetCard(
                                entry: entry,
                                isTesting: testing == entry.id,
                                heard: heard?.id == entry.id ? heard?.text : nil,
                                fires: heard.map { SnippetMatcher.fires(entry, in: $0.text, anywhere: settings.snippetsInSentence) } ?? false,
                                onTest: { test(entry) },
                                onUse: { use(heard?.text, for: entry) },
                                onEdit: { editing = entry },
                                onToggle: { store.toggle(entry) },
                                onDelete: { store.delete(entry) }
                            )
                        }
                    }
                    .padding(.horizontal, DS.Space.panel)
                    .padding(.bottom, DS.Space.roomy)
                }
            }

            ListFooter(text: settings.snippetsInSentence ? "Dites un déclencheur seul ou dans une phrase" : "Dites un déclencheur seul") {
                // The file is sealed, so there is nothing to reveal; a fault is said here instead.
                if let problem = store.problem {
                    Text(problem).font(DS.Font.caption).foregroundStyle(DS.Color.faultText).lineLimit(2)
                } else {
                    Text("Chiffrés sur ce Mac").font(DS.Font.caption).foregroundStyle(DS.Color.inkSecondary)
                }
            }
        }
        .onChange(of: controller.state.isActive) { _, isActive in
            if !isActive { testing = nil }
        }
        .sheet(isPresented: $isAdding) {
            SnippetEditor(entry: nil, others: store.entries, controller: controller) { trigger, expansion in
                store.add(cue: trigger, expansion: expansion)
            }
        }
        .sheet(item: $editing) { entry in
            SnippetEditor(entry: entry, others: store.entries, controller: controller) { trigger, expansion in
                var updated = entry
                updated.trigger = trigger
                updated.expansion = expansion
                store.update(updated)
            }
        }
    }

    /// « Tester »: one dictation, kept on screen instead of typed; a second click stops it.
    private func test(_ entry: Snippet) {
        if testing == entry.id {
            controller.stopButtonRecording()
            return
        }
        heard = nil
        controller.listen { text in heard = (entry.id, text) }
        testing = controller.state.isActive ? entry.id : nil
    }

    /// « Utiliser »: what Fluence heard becomes the trigger, when it is a valid one.
    private func use(_ text: String?, for entry: Snippet) {
        guard let text else { return }
        var updated = entry
        updated.trigger = SnippetEditor.trigger(fromHeard: text)
        guard updated.problem(among: store.entries) == nil else { return }
        store.update(updated)
    }
}

// MARK: - Card

private struct SnippetCard: View {
    let entry: Snippet
    let isTesting: Bool
    let heard: String?
    let fires: Bool
    let onTest: () -> Void
    let onUse: () -> Void
    let onEdit: () -> Void
    let onToggle: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false
    private let reveal = HoverActionsReveal()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "quote.bubble")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(DS.Color.accent)
                .frame(width: 20)
                .padding(.top, 1)
                .opacity(entry.isEnabled ? 1 : 0.5)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text("Dites").font(DS.Font.body).foregroundStyle(DS.Color.inkSecondary)
                    Text(FrenchFormat.quoted(entry.trigger)).font(DS.Font.bodyEmphasis).foregroundStyle(DS.Color.ink)
                }
                .lineLimit(1)
                Text(entry.expansion)
                    .font(DS.Font.body)
                    .foregroundStyle(DS.Color.inkSecondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                if let heard {
                    HStack(spacing: 6) {
                        GrantBadge(text: "Entendu \(FrenchFormat.quoted(heard)) → \(fires ? "déclenche" : "ne déclenche pas")", isOK: fires)
                            .lineLimit(1)
                        if !fires, !heard.isEmpty {
                            ChipButton(title: "Utiliser \(FrenchFormat.quoted(SnippetEditor.trigger(fromHeard: heard)))", accent: true, action: onUse)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .opacity(entry.isEnabled ? 1 : 0.5)

            Spacer(minLength: 8)

            if isHovering || reveal.withoutPointer || isTesting {
                HStack(spacing: 6) {
                    ChipButton(title: isTesting ? "Arrêter" : "Tester", systemImage: "mic", accent: true, action: onTest)
                    ChipButton(title: "Modifier", action: onEdit)
                    ChipButton(title: "Supprimer", tint: DS.Color.destructive, action: onDelete)
                }
            }
            RowToggle(
                isOn: Binding(get: { entry.isEnabled }, set: { _ in onToggle() }),
                label: "Activer \(FrenchFormat.quoted(entry.trigger))"
            )
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DS.Color.panel)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.Color.seam, lineWidth: DS.Border.hairline))
                .shadow(color: DS.Shadow.raised.color, radius: DS.Shadow.raised.radius, y: DS.Shadow.raised.y)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
        .onHover { isHovering = $0 }
    }
}

// MARK: - Editor

/// The add / edit sheet (FLU-158): « Dire » fills the trigger with what Fluence hears, the
/// text can start from the last dictation or the clipboard, and take {date} / {heure}.
private struct SnippetEditor: View {
    let entry: Snippet?
    let others: [Snippet]
    let controller: DictationController
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var trigger: String
    @State private var expansion: String
    @State private var isListening = false

    init(entry: Snippet?, others: [Snippet], controller: DictationController, onSave: @escaping (String, String) -> Void) {
        self.entry = entry
        self.others = others
        self.controller = controller
        self.onSave = onSave
        _trigger = State(initialValue: entry?.trigger ?? "")
        _expansion = State(initialValue: entry?.expansion ?? "")
    }

    /// The engine's words without the full stop or the spaces around them.
    static func trigger(fromHeard text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// FluenceCore's rules: one-breath trigger, bounded text, no duplicate trigger.
    private var problem: String? {
        Snippet(id: entry?.id ?? UUID(), trigger: trigger, expansion: expansion).problem(among: others)
    }

    /// The last dictation: this session's, else the newest one in Transcriptions.
    private var lastDictation: String? {
        controller.lastTranscript ?? RunStore.shared.runs.last(where: { $0.failed != true })?.text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(entry == nil ? "Nouveau snippet" : "Modifier le snippet")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(DS.Color.ink)

            VStack(alignment: .leading, spacing: 6) {
                label("Quand je dis")
                HStack(spacing: 8) {
                    TextField("mon calendly", text: $trigger)
                        .textFieldStyle(.plain)
                        .font(DS.Font.body)
                        .foregroundStyle(DS.Color.ink)
                        .padding(8)
                        .background(DS.Color.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.Color.seam, lineWidth: 1))
                        .accessibilityLabel("Quand je dis")
                    CapButton(title: isListening ? "Arrêter" : "Dire", systemImage: "mic.fill", isEngaged: isListening, height: 32) {
                        dictateTrigger()
                    }
                    .help("Dites le déclencheur : il est écrit comme Fluence l'entend")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    label("Fluence écrit")
                    Spacer()
                    ChipButton(title: "date", systemImage: "calendar") { insert("{date}") }
                        .help("Remplacé par la date du jour")
                    ChipButton(title: "heure", systemImage: "clock") { insert("{heure}") }
                        .help("Remplacé par l'heure")
                }
                TextEditor(text: $expansion)
                    .font(DS.Font.body)
                    .foregroundStyle(DS.Color.ink)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 110)
                    .background(DS.Color.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.Color.seam, lineWidth: 1))
                    .accessibilityLabel("Fluence écrit")
                HStack(spacing: 6) {
                    ChipButton(title: "Depuis la dernière dictée", systemImage: "arrow.uturn.backward") {
                        if let lastDictation { expansion = lastDictation }
                    }
                    .disabled(lastDictation == nil)
                    ChipButton(title: "Coller", systemImage: "doc.on.clipboard") {
                        // Read only on this click.
                        if let text = NSPasteboard.general.string(forType: .string) { expansion = text }
                    }
                }
            }

            if let problem, !trigger.isEmpty || !expansion.isEmpty {
                Text(problem).font(DS.Font.caption).foregroundStyle(DS.Color.inkSecondary)
            }

            HStack(spacing: 8) {
                Spacer()
                CapButton(title: "Annuler") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                PrimaryButton(title: "Enregistrer", isEnabled: problem == nil) {
                    guard problem == nil else { return }
                    onSave(
                        trigger.trimmingCharacters(in: .whitespacesAndNewlines),
                        expansion.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(DS.Color.chassis)
        .onChange(of: controller.state.isActive) { _, isActive in
            if !isActive { isListening = false }
        }
        .onDisappear {
            if isListening { controller.stopButtonRecording() }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(DS.Font.label).foregroundStyle(DS.Color.inkSecondary)
    }

    /// « Dire »: one dictation whose words, as the engine wrote them, become the trigger —
    /// what snippets are matched against. A second click stops it.
    private func dictateTrigger() {
        if isListening {
            controller.stopButtonRecording()
            return
        }
        controller.listen { text in
            let heard = Self.trigger(fromHeard: text)
            if !heard.isEmpty { trigger = heard }
        }
        isListening = controller.state.isActive
    }

    private func insert(_ variable: String) {
        let joiner = expansion.isEmpty || expansion.last?.isWhitespace == true ? "" : " "
        expansion += joiner + variable
    }
}
