import Foundation
import Testing

@testable import FluenceMeetingCore

/// FLU-153: the meeting mic backs off when a device keeps changing, and is said lost
/// rather than stopping the whole meeting.
struct MicRecoveryTests {
    @Test func theFirstRestartWaitsForABluetoothHeadsetToSettle() {
        var recovery = MicRecovery()
        #expect(recovery.delay(at: 100) == 0.5)
    }

    @Test func aDeviceThatKeepsChangingGetsLongerWaits() {
        var recovery = MicRecovery()
        var now: TimeInterval = 0
        var waits: [TimeInterval] = []
        for _ in 0..<8 {
            let wait = recovery.delay(at: now)
            waits.append(wait)
            now += wait + 0.1  // started, then changed again at once
        }
        #expect(waits == [0.5, 0.5, 1, 2, 4, 8, 8, 8])
    }

    @Test func aQuietSpellResetsTheWaits() {
        var recovery = MicRecovery()
        for second in 0..<5 { _ = recovery.delay(at: TimeInterval(second)) }
        #expect(recovery.delay(at: 5 + MicRecovery.window) == 0.5)
    }

    @Test func lostOnlyAfterFailedStartsInARow() {
        var recovery = MicRecovery()
        for _ in 1..<MicRecovery.lostAfter { recovery.failed() }
        #expect(!recovery.isLost)
        recovery.started()
        for _ in 1..<MicRecovery.lostAfter { recovery.failed() }
        #expect(!recovery.isLost)
        recovery.failed()
        #expect(recovery.isLost)
        recovery.started()
        #expect(!recovery.isLost)
    }
}

/// FLU-153: the panel has one notice line; a notice gives way only to one at least as important.
struct MeetingNoticeTests {
    private static let download = "Téléchargement des modèles locaux depuis Hugging Face (une seule fois) : Parakeet."

    @Test func yourVoiceMissingComesFirst() {
        #expect(MeetingNotice.replaces(TapWatchdog.callLostNotice, with: MeetingNotice.micLost))
        #expect(MeetingNotice.replaces(DroppedAudio.notice(blocks: 3), with: MeetingNotice.micLost))
        #expect(!MeetingNotice.replaces(MeetingNotice.micLost, with: DroppedAudio.notice(blocks: 3)!))
        #expect(!MeetingNotice.replaces(MeetingNotice.micLost, with: TapWatchdog.callLostNotice))
    }

    @Test func theDownloadNeverHidesAMissingChannel() {
        #expect(!MeetingNotice.replaces(MeetingNotice.micOnly, with: Self.download))
        #expect(MeetingNotice.replaces(Self.download, with: MeetingNotice.micOnly))
        #expect(MeetingNotice.replaces(nil, with: Self.download))
    }

    @Test func theCallComingAndGoingDoesNotHideLostAudio() {
        #expect(!MeetingNotice.replaces(DroppedAudio.notice(blocks: 1), with: TapWatchdog.callLostNotice))
        #expect(MeetingNotice.replaces(TapWatchdog.callLostNotice, with: TapWatchdog.permissionNotice))
    }
}
