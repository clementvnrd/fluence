import FluenceNotesCore
import Foundation

// The only place that translates between the app's meeting model and FluenceNotesCore's
// plain inputs. If the model types move to another module, this file is where an import is
// added; nothing else in the notes code names their fields.

extension Meeting {
    /// The transcript as display-named lines, in time order.
    var notesLines: [TranscriptLine] {
        segments.sorted { $0.start < $1.start }.map { segment in
            let flags = UncertainWords.flags(in: segment) ?? []
            return TranscriptLine(
                start: segment.start,
                speaker: speaker(segment.speakerID)?.displayName ?? segment.speakerID,
                text: segment.text,
                uncertainWords: flags.indices.filter { flags[$0] }
            )
        }
    }

    /// Display names of the people who spoke, in order of first appearance; every known
    /// speaker when nothing was said yet.
    var participantNames: [String] {
        var names: [String] = []
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let name = speaker(segment.speakerID)?.displayName ?? segment.speakerID
            if !names.contains(name) { names.append(name) }
        }
        return names.isEmpty ? speakers.map(\.displayName) : names
    }

    var notesLanguage: NotesLanguage {
        NotesLanguage.detect(
            bcp47: language,
            sample: segments.prefix(300).map(\.text).joined(separator: " ")
        )
    }

    func notesRequest(template: NotesTemplate) -> NotesRequest {
        NotesRequest(
            lines: notesLines,
            context: NotesContext(
                title: title,
                participants: participantNames,
                userNotes: userNotes,
                language: notesLanguage,
                template: template
            )
        )
    }

    /// The whole meeting as a Markdown document (title, facts, notes, my notes, transcript).
    ///
    /// FLU-12: in a French document, "You" / "Speaker 2" read "Vous" / "Intervenant 2" —
    /// localised here, for display; the stored names and the notes prompt are unchanged.
    func markdown(timeZone: TimeZone = .current) -> String {
        let language = notesLanguage
        let label: (String) -> String = { language == .french ? SpeakerLabel.french(displayName: $0) : $0 }
        var draft = notes?.draft
        if let current = draft {
            draft?.nextSteps = current.nextSteps.map { step in
                var step = step
                step.owner = step.owner.map(label)
                return step
            }
        }
        return MarkdownRenderer.render(MarkdownMeeting(
            title: title,
            startedAt: startedAt,
            duration: duration,
            participants: participantNames.map(label),
            language: language,
            notes: draft,
            userNotes: userNotes,
            transcript: notesLines.map {
                TranscriptLine(start: $0.start, speaker: label($0.speaker), text: $0.text, uncertainWords: $0.uncertainWords)
            },
            timeZone: timeZone
        ))
    }

    var markdownFilename: String {
        MarkdownRenderer.filename(title: title, date: startedAt)
    }

    /// Renames a speaker everywhere in this meeting. Segments refer to speakers by ID, so
    /// renaming the speaker renames every line; owners in the notes that used the old
    /// display name follow too. The name is marked as the user's, which nothing inferred
    /// may overwrite.
    mutating func renameSpeaker(_ id: String, to newName: String) {
        // FLU-22: the name of another speaker means "same person" — the two voices merge,
        // which is how over-split meetings get fixed by hand.
        if id != Speaker.meID, let existing = speaker(named: newName, other: id) {
            mergeSpeakerKeepingNotes(id, into: existing.id)
            return
        }
        if !speakers.contains(where: { $0.id == id }) {
            // A segment can name a speaker the list never got (an early live pass).
            speakers.append(Speaker(id: id))
        }
        guard let index = speakers.firstIndex(where: { $0.id == id }) else { return }
        let oldName = speakers[index].displayName
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        speakers[index].name = trimmed.isEmpty ? nil : trimmed
        speakers[index].nameSource = trimmed.isEmpty ? nil : .user
        let newDisplayName = speakers[index].displayName
        guard var notes, newDisplayName != oldName else { return }
        for step in notes.nextSteps.indices where notes.nextSteps[step].owner == oldName {
            notes.nextSteps[step].owner = newDisplayName
        }
        self.notes = notes
    }

    /// `mergeSpeaker`, plus the notes' owners that named the merged voice (FLU-22).
    mutating func mergeSpeakerKeepingNotes(_ id: String, into target: String) {
        guard id != Speaker.meID, id != target else { return }
        let oldName = speakers.first { $0.id == id }?.displayName ?? Speaker(id: id).displayName
        mergeSpeaker(id, into: target)
        let newName = speakers.first { $0.id == target }?.displayName ?? Speaker(id: target).displayName
        guard var notes else { return }
        for step in notes.nextSteps.indices where notes.nextSteps[step].owner == oldName {
            notes.nextSteps[step].owner = newName
        }
        self.notes = notes
    }
}

extension MeetingNotes {
    /// Who wrote the notes, for the French UI. `model` keeps the stored English name.
    var modelDisplayName: String {
        model == NotesEngine.modelName || model.hasPrefix("Apple Foundation Models")
            ? "le modèle d'Apple Intelligence, sur l'appareil"
            : model
    }

    init(_ draft: FinalNotesDraft, generatedAt: Date = Date(), model: String = NotesEngine.modelName) {
        self.init(
            recap: draft.recap,
            nextSteps: draft.nextSteps.map { ActionItem(text: $0.text, owner: $0.owner, due: $0.due) },
            decisions: draft.decisions,
            openQuestions: draft.openQuestions,
            generatedAt: generatedAt,
            model: model
        )
    }

    var draft: FinalNotesDraft {
        FinalNotesDraft(
            recap: recap,
            nextSteps: nextSteps.map { ActionDraft(text: $0.text, owner: $0.owner, due: $0.due) },
            decisions: decisions,
            openQuestions: openQuestions
        )
    }
}

/// The notes template chosen for each meeting. Kept beside the store rather than in
/// `Meeting` so the shared model stays as agreed; it holds meeting IDs and template names
/// only, nothing from the meeting itself.
enum NotesTemplateChoice {
    private static let key = "notetaker.notesTemplates"

    static func template(for id: UUID) -> NotesTemplate {
        let all = AppPaths.defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        return all[id.uuidString].flatMap(NotesTemplate.init(rawValue:)) ?? .general
    }

    static func set(_ template: NotesTemplate, for id: UUID) {
        var all = AppPaths.defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        all[id.uuidString] = template == .general ? nil : template.rawValue
        AppPaths.defaults.set(all, forKey: key)
    }

    static func forget(_ id: UUID) {
        var all = AppPaths.defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        all[id.uuidString] = nil
        AppPaths.defaults.set(all, forKey: key)
    }

    /// Drops choices for meetings that no longer exist.
    static func prune(keeping ids: Set<UUID>) {
        let all = AppPaths.defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        let kept = all.filter { UUID(uuidString: $0.key).map(ids.contains) ?? false }
        AppPaths.defaults.set(kept, forKey: key)
    }
}
