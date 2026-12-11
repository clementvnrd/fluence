import Foundation
import Testing

@testable import FluenceCore

struct AppCategoryTests {
    @Test func nativeApps() {
        #expect(AppCategory.classify(bundleID: "com.apple.MobileSMS") == .personal)
        #expect(AppCategory.classify(bundleID: "net.whatsapp.WhatsApp") == .personal)
        #expect(AppCategory.classify(bundleID: "com.tinyspeck.slackmacgap") == .work)
        #expect(AppCategory.classify(bundleID: "com.microsoft.teams2") == .work)
        #expect(AppCategory.classify(bundleID: "com.apple.mail") == .email)
        #expect(AppCategory.classify(bundleID: "com.microsoft.Outlook") == .email)
        #expect(AppCategory.classify(bundleID: "com.apple.TextEdit") == .other)
        #expect(AppCategory.classify(bundleID: nil) == .other)
    }
}

struct SnippetTests {
    private let address = Snippet(trigger: "my address", expansion: "12 rue de la Paix, 75002 Paris")
    private let work = Snippet(trigger: "my work address", expansion: "1 Infinite Loop")
    private let calendly = Snippet(trigger: "mon lien de réunion", expansion: "https://cal.com/clement")

    @Test func wholeUtteranceIgnoresCasePunctuationAndAccents() {
        #expect(SnippetMatcher.wholeUtterance("My address.", snippets: [address]) == address)
        #expect(SnippetMatcher.wholeUtterance("Mon lien de reunion !", snippets: [calendly]) == calendly)
        #expect(SnippetMatcher.wholeUtterance("my address is new", snippets: [address]) == nil)
    }

    @Test func phraseInsideADictation() {
        let text = "Please send it to my address, thanks"
        let found = SnippetMatcher.matches(in: text, snippets: [address])
        #expect(found.count == 1)
        #expect(found.first.map { String(text[$0.range]) } == "my address")
    }

    @Test func longestTriggerWins() {
        let text = "ship it to my work address today"
        let found = SnippetMatcher.matches(in: text, snippets: [address, work])
        #expect(found.map(\.snippet) == [work])
    }

    @Test func wholeWordsOnly() {
        #expect(SnippetMatcher.matches(in: "my addresses are old", snippets: [address]).isEmpty)
        #expect(SnippetMatcher.matches(in: "summy address", snippets: [address]).isEmpty)
    }

    @Test func aSentenceBreakSplitsATrigger() {
        #expect(SnippetMatcher.matches(in: "That's my. Address book", snippets: [address]).isEmpty)
        #expect(SnippetMatcher.matches(in: "That's my, address", snippets: [address]).count == 1)
    }

    @Test func protectAndRestoreKeepTheExpansionVerbatim() {
        let (shielded, expansions) = SnippetMatcher.protect("um send it to my address please", snippets: [address])
        #expect(shielded == "um send it to ⟦1⟧ please")
        let cleaned = RuleCleanup.apply(shielded, language: .english)
        #expect(cleaned == "Send it to ⟦1⟧ please.")
        #expect(SnippetMatcher.restore(cleaned, expansions: expansions) == "Send it to 12 rue de la Paix, 75002 Paris please.")
    }

    @Test func aSnippetOpeningTheSentenceKeepsTheNextWordLowercase() {
        let (shielded, expansions) = SnippetMatcher.protect("my address is the new one", snippets: [address])
        let cleaned = RuleCleanup.apply(shielded, language: .english)
        #expect(SnippetMatcher.restore(cleaned, expansions: expansions) == "12 rue de la Paix, 75002 Paris is the new one.")
    }

    @Test func aMangledPlaceholderFailsTheRestore() {
        #expect(SnippetMatcher.restore("Send it to ⟦1⟧ and ⟦1⟧", expansions: ["x"]) == nil)
        #expect(SnippetMatcher.restore("Send it to 1", expansions: ["x"]) == nil)
        #expect(SnippetMatcher.restore("Send ⟦2⟧ to ⟦1⟧", expansions: ["a"]) == nil)
        #expect(SnippetMatcher.restore("Send ⟦2⟧ to ⟦1⟧", expansions: ["a", "b"]) == "Send b to a")
        // An expansion containing the marker character is substituted, not re-checked.
        #expect(SnippetMatcher.restore("A ⟦1⟧", expansions: ["⟦x⟧"]) == "A ⟦x⟧")
    }

    @Test func validation() {
        #expect(address.problem(among: [address]) == nil)
        #expect(Snippet(trigger: "  ", expansion: "x").problem(among: []) != nil)
        #expect(Snippet(trigger: String(repeating: "a", count: 61), expansion: "x").problem(among: []) != nil)
        #expect(Snippet(trigger: "ok", expansion: String(repeating: "x", count: 4_001)).problem(among: []) != nil)
        #expect(Snippet(trigger: "My Address", expansion: "y").problem(among: [address]) != nil)
    }
}

/// FLU-158: the trigger rule switch, the {date} / {heure} variables, and the retired global switch.
struct SnippetRuleTests {
    private let address = Snippet(trigger: "mon adresse", expansion: "12 rue des Lilas")

    @Test func midSentenceTriggersFireOnlyWhenTheSwitchIsOn() {
        let sentence = "j'ai changé mon adresse hier"
        #expect(SnippetMatcher.fires(address, in: sentence, anywhere: true))
        #expect(!SnippetMatcher.fires(address, in: sentence, anywhere: false))
        let off = SnippetMatcher.protect(sentence, snippets: [address], anywhere: false)
        #expect(off.text == sentence && off.expansions.isEmpty)
        #expect(SnippetMatcher.protect(sentence, snippets: [address], anywhere: true).expansions == ["12 rue des Lilas"])
    }

    @Test func theTriggerAloneFiresEitherWay() {
        for anywhere in [true, false] {
            #expect(SnippetMatcher.fires(address, in: "Mon adresse.", anywhere: anywhere))
            #expect(SnippetMatcher.fires(address, in: "colle mon adresse", anywhere: anywhere))
            #expect(SnippetMatcher.fires(address, in: "mon adresse mail", anywhere: anywhere) == anywhere)
            #expect(!SnippetMatcher.fires(address, in: "mon calendrier", anywhere: anywhere))
        }
    }

    @Test func dateAndTimeVariablesAreFilledInFrench() {
        var paris = Calendar(identifier: .gregorian)
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        let date = paris.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 9, minute: 5))!
        #expect(SnippetMatcher.fillVariables("Le {date} à {heure}.", at: date, calendar: paris) == "Le 1er mars 2026 à 09:05.")
        #expect(SnippetMatcher.fillVariables("{Date} {time} {}", at: date, calendar: paris) == "{Date} {time} {}")
    }

    @Test func aGlobalSwitchLeftOffTurnsEverySnippetOff() {
        let snippets = [address, Snippet(trigger: "ma signature", expansion: "Camille", isEnabled: false)]
        #expect(Snippet.applyingRetiredSwitch(snippets, stored: false).map(\.isEnabled) == [false, false])
        #expect(Snippet.applyingRetiredSwitch(snippets, stored: true) == snippets)
        #expect(Snippet.applyingRetiredSwitch(snippets, stored: nil) == snippets)
    }

    @Test func theCapsuleNamesTheTriggerBriefly() {
        let message = CapsuleMessage.snippet(trigger: "mon calendly")
        #expect(message == CapsuleMessage(icon: .snippet, title: "Snippet «\u{00A0}mon calendly\u{00A0}»"))
        #expect(message.duration == 1.5)
    }
}

struct EditLearnerTests {
    @Test func aCorrectedNameIsProposed() {
        let proposals = EditLearner.proposals(inserted: "Ask clod about the release.", edited: "Ask Claude about the release.")
        #expect(proposals == [EditLearner.Proposal(heard: "clod", written: "Claude")])
        #expect(proposals.first?.isCorrection == true)
    }

    @Test func aCommonWordBecomesATermNotARewrite() {
        let proposals = EditLearner.proposals(inserted: "We use cloud daily.", edited: "We use Claude daily.")
        #expect(proposals.map(\.written) == ["Claude"])
        // A rule "cloud -> Claude" would rewrite every cloud.
        #expect(proposals.first?.isCorrection == false)
    }

    @Test func aPhraseIsProposedWhole() {
        let proposals = EditLearner.proposals(inserted: "Open cloud code now.", edited: "Open Claude Code now.")
        #expect(proposals == [EditLearner.Proposal(heard: "cloud code", written: "Claude Code")])
        #expect(proposals.first?.isCorrection == true)
    }

    @Test func gluedAndSplitWords() {
        #expect(EditLearner.proposals(inserted: "It runs on cloud flare.", edited: "It runs on Cloudflare.")
            == [EditLearner.Proposal(heard: "cloud flare", written: "Cloudflare")])
    }

    @Test func ordinaryEditsTeachNothing() {
        // Grammar, a lowercase word, a capital at a sentence start, a rephrasing.
        #expect(EditLearner.proposals(inserted: "Put it over their.", edited: "Put it over there.").isEmpty)
        #expect(EditLearner.proposals(inserted: "hello there.", edited: "Hello there.").isEmpty)
        #expect(EditLearner.proposals(inserted: "the meeting moved.", edited: "The meeting moved.").isEmpty)
        #expect(EditLearner.proposals(inserted: "See you monday.", edited: "See you Monday.").isEmpty)
        #expect(EditLearner.proposals(inserted: "Mail me.", edited: "Mail me at bob@example.com.").isEmpty)
    }

    /// FLU-89: the « Corriger » sheet saved « est -> et », which rewrote every later « est ».
    @Test func aOneWordCommonFixMakesNoRule() {
        #expect(EditLearner.proposals(inserted: "Je crois que c'est prêt est on verra.", edited: "Je crois que c'est prêt et on verra.").isEmpty)
        #expect(EditLearner.proposals(inserted: "Il est la.", edited: "Il est là.").isEmpty)
    }

    /// FLU-89: the sheet previewed word by position (an inserted word shifted every pair after
    /// it) and saved by alignment. It now shows and saves this one list.
    @Test func anInsertedWordDoesNotShiftTheProposals() {
        #expect(EditLearner.proposals(inserted: "On passe par cloud code demain.", edited: "On passe vraiment par Claude Code demain.")
            == [EditLearner.Proposal(heard: "cloud code", written: "Claude Code")])
    }

    @Test func aCaseFixMidSentenceIsProposedAsATerm() {
        let proposals = EditLearner.proposals(inserted: "I asked anthropic yesterday.", edited: "I asked Anthropic yesterday.")
        #expect(proposals.map(\.written) == ["Anthropic"])
        #expect(proposals.first?.isCorrection == false)
        #expect(EditLearner.proposals(inserted: "My new iphone.", edited: "My new iPhone.").map(\.written) == ["iPhone"])
    }

    @Test func frenchToo() {
        let proposals = EditLearner.proposals(inserted: "J'ai parlé à jean luc ce matin.", edited: "J'ai parlé à Jean-Luc ce matin.")
        #expect(proposals == [EditLearner.Proposal(heard: "jean luc", written: "Jean-Luc")])
    }

    @Test func tooLongIsNotAName() {
        let long = String(repeating: "Abcdefghij", count: 5)
        #expect(EditLearner.proposals(inserted: "Use xyz.", edited: "Use \(long).").isEmpty)
    }

    /// FLU-153: a chat app reuses its message field. After sending or switching chats the
    /// field holds something else (« WhatsApp », a group name), which is not a correction.
    @Test func aRewrittenFieldTeachesNothing() {
        let sentence = "essaie de l'intégrer d'une manière ou d'une autre demain."
        let whole = 0..<sentence.utf16.count
        let span = EditLearner.follow(whole, from: sentence, to: "WhatsApp")
        let edited = span.flatMap { EditLearner.text(of: $0, in: "WhatsApp") }
        #expect(edited == "WhatsApp")
        #expect(EditLearner.proposals(inserted: sentence, edited: "WhatsApp").isEmpty)
        #expect(EditLearner.proposals(inserted: sentence, edited: "Famille Dupont").isEmpty)
        // Most of the words gone: a rewrite, even with a few left.
        #expect(EditLearner.proposals(inserted: sentence, edited: "essaie de WhatsApp Famille Dupont").isEmpty)
        // Short, but nothing in common.
        #expect(EditLearner.proposals(inserted: "ok merci", edited: "Famille Dupont").isEmpty)
        #expect(EditLearner.proposals(inserted: "ok merci", edited: "").isEmpty)
    }

    @Test func heardAndWrittenMustLookAlike() {
        #expect(EditLearner.proposals(inserted: "Mon compte Finari marche.", edited: "Mon compte Finary marche.")
            == [EditLearner.Proposal(heard: "Finari", written: "Finary")])
        #expect(EditLearner.proposals(inserted: "J'ai vu nova tec hier.", edited: "J'ai vu Novatek hier.")
            == [EditLearner.Proposal(heard: "nova tec", written: "Novatek")])
        #expect(EditLearner.proposals(inserted: "Lance claudecode ici.", edited: "Lance Claude Code ici.")
            == [EditLearner.Proposal(heard: "claudecode", written: "Claude Code")])
        // A one-word dictation fixed outright still teaches the word.
        #expect(EditLearner.proposals(inserted: "clod", edited: "Claude")
            == [EditLearner.Proposal(heard: "clod", written: "Claude")])
        // One word swapped for an unrelated name: the user changed their mind, not a mishearing.
        #expect(EditLearner.proposals(inserted: "Je vais l'intégrer demain.", edited: "Je vais WhatsApp demain.").isEmpty)
    }

    /// FLU-158: most of the words Clément fixes have no capital (« pouche » → « push »).
    @Test func aLowercaseWordFixIsProposedAsACorrection() {
        let cases: [(String, String, EditLearner.Proposal)] = [
            ("Il faut pouche la branche.", "Il faut push la branche.", .init(heard: "pouche", written: "push")),
            ("On mèrdge demain.", "On merge demain.", .init(heard: "mèrdge", written: "merge")),
            ("Fais le comite ce soir.", "Fais le commit ce soir.", .init(heard: "comite", written: "commit")),
            // The unchanged « request » anchors the diff: the rule is the changed word.
            ("Ouvre une poule request.", "Ouvre une pull request.", .init(heard: "poule", written: "pull")),
            ("pouche", "push", .init(heard: "pouche", written: "push")),
        ]
        for (inserted, edited, expected) in cases {
            let proposals = EditLearner.proposals(inserted: inserted, edited: edited)
            #expect(proposals == [expected], "\(inserted)")
            #expect(proposals.first?.isCorrection == true, "\(inserted)")
        }
    }

    @Test func aLowercaseFixOfAnEverydayWordOrOfGrammarTeachesNothing() {
        let cases: [(String, String)] = [
            ("Je vois le maison.", "Je vois la maison."),
            ("J'ai pris mais clés.", "J'ai pris mes clés."),
            ("Il et parti.", "Il est parti."),
            ("On passe par cloud demain.", "On passe par claude demain."),   // « cloud » is everyday
            ("Je vais mangé demain.", "Je vais manger demain."),
            ("Les test passent.", "Les tests passent."),
            ("Il est deja la.", "Il est déjà là."),                          // accents only
            ("On va pu ce soir.", "On va push ce soir."),                     // would be a plain term
        ]
        for (inserted, edited) in cases {
            #expect(EditLearner.proposals(inserted: inserted, edited: edited).isEmpty, "\(inserted)")
        }
    }

    @Test func differsOnlyByAFrenchEnding() {
        #expect(EditLearner.differsOnlyByEnding("mangé", "manger"))
        #expect(EditLearner.differsOnlyByEnding("mangeait", "manger"))
        #expect(EditLearner.differsOnlyByEnding("test", "tests"))
        #expect(EditLearner.differsOnlyByEnding("arrivée", "arrivés"))
        #expect(!EditLearner.differsOnlyByEnding("pouche", "push"))
        #expect(!EditLearner.differsOnlyByEnding("mèrdge", "merge"))
        #expect(!EditLearner.differsOnlyByEnding("comite", "commit"))
    }

    @Test func theHeardSideIsAtMostThreeWords() {
        #expect(EditLearner.proposals(inserted: "We will use a b c d for the next release.",
                                      edited: "We will use Abcd for the next release.").isEmpty)
        #expect(EditLearner.proposals(inserted: "We will use a b c for the next release.",
                                      edited: "We will use Abc for the next release.")
            == [EditLearner.Proposal(heard: "a b c", written: "Abc")])
    }

    @Test func aFieldWithNoWordOfTheDictationLeft() {
        #expect(EditLearner.sharesAWord("Ask clod about it.", with: "Dear team, Ask Claude about it."))
        #expect(!EditLearner.sharesAWord("Ask clod about it.", with: "WhatsApp"))
        #expect(!EditLearner.sharesAWord("Ask clod about it.", with: ""))
    }

    @Test func theInsertedSpanIsFollowedThroughEdits() {
        let field = "Dear team, Ask clod about it. Thanks"
        let at = (field as NSString).range(of: "Ask clod about it.")
        let span = at.location..<(at.location + at.length)

        // A fix inside it.
        let fixed = "Dear team, Ask Claude about it. Thanks"
        let afterFix = EditLearner.follow(span, from: field, to: fixed)
        #expect(afterFix.flatMap { EditLearner.text(of: $0, in: fixed) } == "Ask Claude about it.")

        // Then typing after it, and before it: the span moves with the text.
        let more = "Dear team, Ask Claude about it. Thanks a lot"
        let afterMore = afterFix.flatMap { EditLearner.follow($0, from: fixed, to: more) }
        let hello = "Hello! Dear team, Ask Claude about it. Thanks a lot"
        let afterHello = afterMore.flatMap { EditLearner.follow($0, from: more, to: hello) }
        #expect(afterHello.flatMap { EditLearner.text(of: $0, in: hello) } == "Ask Claude about it.")

        // An edit across its edge loses it, rather than guessing.
        let across = "Dear folks, ask clod about it. Thanks"
        #expect(EditLearner.follow(span, from: field, to: across) == nil)
        // Nothing changed: same span.
        #expect(EditLearner.follow(span, from: field, to: field) == span)
    }
}
