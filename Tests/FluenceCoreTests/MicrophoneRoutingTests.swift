import Testing

@testable import FluenceCore

/// FLU-153 (Clément's decision 1): the microphone Fluence records from on « Automatique ».
struct MicrophoneRoutingTests {
    typealias Input = MicrophoneRouting.Input

    // Core Audio transport types (`kAudioDeviceTransportType…`).
    let mac = Input(uid: "builtin", transport: 0x626C_746E) // 'bltn'
    let c920 = Input(uid: "c920", transport: 0x7573_6220) // 'usb '
    let airPods = Input(uid: "airpods", transport: 0x626C_7565) // 'blue', music mode
    let airPodsInCall = Input(uid: "airpods", transport: 0x626C_7565, inUseElsewhere: true)
    let beats = Input(uid: "beats", transport: 0x626C_6561) // 'blea'
    let boom = Input(uid: "boom", transport: 0x7669_7274) // 'virt'
    let teams = Input(uid: "teams", transport: 0x7669_7274)
    let rekordbox = Input(uid: "rekordbox", transport: 0x6772_7570) // 'grup'
    let iPhone = Input(uid: "iphone", transport: 0x6363_776C) // 'ccwl'

    func dictation(
        _ inputs: [Input], system: String?, lidClosed: Bool = false, chosen selected: String = "default"
    ) -> MicrophoneRouting.Route {
        MicrophoneRouting.dictation(selectedUID: selected, inputs: inputs, systemDefaultUID: system, lidClosed: lidClosed)
    }

    @Test func airPodsInMusicModeWithTheLidOpenGiveWayToTheMac() {
        #expect(dictation([mac, airPods, boom, iPhone], system: "airpods") == .init(uid: "builtin", reason: .builtIn))
        #expect(dictation([airPods, mac], system: "airpods").uid == "builtin")
        #expect(dictation([mac, beats], system: "beats").uid == "builtin")
    }

    @Test func lidClosedTakesTheWebcamThenTheHeadset() {
        #expect(dictation([mac, c920, airPods], system: "airpods", lidClosed: true) == .init(uid: "c920", reason: .wired))
        #expect(dictation([mac, airPods], system: "airpods", lidClosed: true) == .init(uid: "airpods", reason: .fallback))
        // The Mac's muted microphone as the system input: the headset beats silence.
        #expect(dictation([mac, airPods], system: "builtin", lidClosed: true) == .init(uid: "airpods", reason: .fallback))
        #expect(dictation([mac], system: "builtin", lidClosed: true) == .init(uid: "builtin", reason: .fallback))
    }

    @Test func aWebcamBeatsTheMacWhenTheSystemInputIsAHeadset() {
        #expect(dictation([mac, c920, airPods], system: "airpods") == .init(uid: "c920", reason: .wired))
    }

    @Test func aHeadsetAlreadyInACallKeepsRecording() {
        #expect(dictation([mac, c920, airPodsInCall], system: "airpods") == .init(uid: "airpods", reason: .headsetInCall))
        #expect(dictation([mac, airPodsInCall], system: "builtin", lidClosed: true) == .init(uid: "airpods", reason: .headsetInCall))
    }

    @Test func aMicrophoneChosenByNameAlwaysWins() {
        #expect(dictation([mac, c920, airPods], system: "builtin", chosen: "airpods") == .init(uid: "airpods", reason: .chosen))
        #expect(dictation([mac, airPods], system: "airpods", lidClosed: true, chosen: "builtin") == .init(uid: "builtin", reason: .chosen))
        #expect(dictation([mac, boom], system: "builtin", chosen: "boom") == .init(uid: "boom", reason: .chosen))
        // Unplugged: the automatic choice stands in.
        #expect(dictation([mac, airPods], system: "airpods", chosen: "c920") == .init(uid: "builtin", reason: .builtIn))
    }

    @Test func aSystemInputThatIsNotAHeadsetIsKept() {
        #expect(dictation([mac, c920, airPods], system: "c920") == .init(uid: "c920", reason: .system))
        #expect(dictation([mac, c920, airPods], system: "builtin") == .init(uid: "builtin", reason: .system))
        #expect(dictation([mac, c920], system: "builtin", chosen: "").uid == "builtin")
        // A virtual device or a phone is used only when the user made it the system input.
        #expect(dictation([mac, teams, airPods], system: "teams") == .init(uid: "teams", reason: .system))
        #expect(dictation([iPhone, mac], system: "iphone") == .init(uid: "iphone", reason: .system))
    }

    @Test func virtualAggregateAndPhoneInputsAreNeverPickedOnTheirOwn() {
        #expect(dictation([boom, teams, rekordbox, iPhone, airPods], system: "airpods") == .init(uid: "airpods", reason: .fallback))
        #expect(dictation([boom, teams, rekordbox, iPhone, mac, airPods], system: "airpods", lidClosed: true).uid == "airpods")
    }

    @Test func aMacMiniHasNoMicrophoneOfItsOwn() {
        #expect(dictation([airPods], system: "airpods") == .init(uid: "airpods", reason: .fallback))
        #expect(dictation([c920, airPods], system: "airpods") == .init(uid: "c920", reason: .wired))
        #expect(dictation([], system: nil) == .init(uid: nil, reason: .none))
    }

    // MARK: - Meetings

    func meeting(_ inputs: [Input], system: String?, callApp: [String], chosen selected: String = "default") -> MicrophoneRouting.Route {
        MicrophoneRouting.meeting(selectedUID: selected, inputs: inputs, systemDefaultUID: system, callAppUIDs: callApp)
    }

    @Test func aMeetingRecordsTheMicrophoneTheCallAppUses() {
        #expect(meeting([mac, c920, airPods], system: "builtin", callApp: ["airpods"]) == .init(uid: "airpods", reason: .callApp))
        // A device not in the input list (an output, a private aggregate) is skipped.
        #expect(meeting([mac, c920], system: "builtin", callApp: ["speakers", "c920"]) == .init(uid: "c920", reason: .callApp))
    }

    @Test func aMeetingFallsBackToTheSystemInput() {
        #expect(meeting([mac, airPods], system: "airpods", callApp: []) == .init(uid: "airpods", reason: .system))
        #expect(meeting([mac], system: "builtin", callApp: ["gone"]) == .init(uid: "builtin", reason: .system))
        #expect(meeting([], system: nil, callApp: []) == .init(uid: nil, reason: .none))
    }

    @Test func aMeetingKeepsTheMicrophoneChosenByName() {
        #expect(meeting([mac, c920, airPods], system: "airpods", callApp: ["airpods"], chosen: "c920") == .init(uid: "c920", reason: .chosen))
        #expect(meeting([mac, airPods], system: "builtin", callApp: ["airpods"], chosen: "gone").uid == "airpods")
    }
}
