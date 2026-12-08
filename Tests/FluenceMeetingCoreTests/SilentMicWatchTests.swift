import Foundation
import Testing

@testable import FluenceMeetingCore

/// FLU-152: a meeting mic that delivers only near-silence (lid closed, muted input) is said.
/// FLU-153: « near-silence » means never heard since the device opened, or exact zeros.
struct SilentMicWatchTests {
    private static let speech: Float = 0.2      // about -14 dBFS
    private static let roomNoise: Float = 0.003 // about -50 dBFS: a live mic in a quiet room
    private static let muted: Float = 0.0002    // about -74 dBFS

    @Test func twentySecondsOfNearSilenceFromTheStartWarns() {
        var watch = SilentMicWatch()
        for second in 1...19 {
            watch.update(peak: Self.muted, at: TimeInterval(second))
            #expect(!watch.isSilent, "warned after \(second) s")
        }
        watch.update(peak: Self.muted, at: 20)
        #expect(watch.isSilent)
    }

    @Test func noAudioAtAllCountsAsSilence() {
        var watch = SilentMicWatch()
        watch.update(peak: 0, at: 20)
        #expect(watch.isSilent)
    }

    @Test func aQuietRoomOnALiveMicNeverWarns() {
        var watch = SilentMicWatch()
        for second in 1...300 { watch.update(peak: Self.roomNoise, at: TimeInterval(second)) }
        #expect(!watch.isSilent)
    }

    @Test func soundClearsTheWarningAtOnce() {
        var watch = SilentMicWatch()
        watch.update(peak: 0, at: 25)
        #expect(watch.isSilent)
        watch.update(peak: Self.speech, at: 26)
        #expect(!watch.isSilent)
    }

    @Test func silenceAfterSoundWarnsAgainTwentySecondsLater() {
        var watch = SilentMicWatch()
        watch.update(peak: Self.speech, at: 5)
        watch.update(peak: 0, at: 24)
        #expect(!watch.isSilent)
        watch.update(peak: 0, at: 25)
        #expect(watch.isSilent)
    }

    @Test func thresholdIsMinusSixtyDBFS() {
        var heard = SilentMicWatch()
        heard.update(peak: 0.001, at: 20)  // exactly -60 dBFS: a signal
        #expect(!heard.isSilent)
        var never = SilentMicWatch()
        never.update(peak: 0.00099, at: 20)
        #expect(never.isSilent)
    }

    // FLU-153: a headset mic with noise suppression sends near-silence while its user listens.

    @Test func aQuietHeadsetAfterSpeechNeverWarns() {
        var watch = SilentMicWatch()
        watch.update(peak: Self.speech, at: 3)
        for second in 4...300 {
            watch.update(peak: Self.muted, at: TimeInterval(second))
            #expect(!watch.isSilent, "warned at \(second) s")
        }
    }

    @Test func exactZerosAfterSpeechWarnAfterTwentySeconds() {
        var watch = SilentMicWatch()
        watch.update(peak: Self.speech, at: 3)
        watch.update(peak: Self.muted, at: 10)
        watch.update(peak: 0, at: 29)
        #expect(!watch.isSilent)
        watch.update(peak: 0, at: 30)
        #expect(watch.isSilent)
    }

    @Test func anotherDeviceHasToBeHeardAgain() {
        var watch = SilentMicWatch()
        watch.update(peak: Self.speech, at: 3)
        watch.deviceOpened(at: 30)
        watch.update(peak: Self.muted, at: 49)
        #expect(!watch.isSilent)
        watch.update(peak: Self.muted, at: 50)
        #expect(watch.isSilent)
    }

    @Test func openingAnotherDeviceClearsTheWarning() {
        var watch = SilentMicWatch()
        watch.update(peak: 0, at: 25)
        #expect(watch.isSilent)
        watch.deviceOpened(at: 26)
        watch.update(peak: 0, at: 27)
        #expect(!watch.isSilent)
    }

    @Test func theNoticeNamesTheDeviceWithoutDigitsOrSettings() {
        #expect(SilentMicWatch.notice(device: "AirPods Max") == "Aucun son de « AirPods Max » : choisissez un autre micro.")
        #expect(SilentMicWatch.notice(device: nil) == "Aucun son du micro : choisissez un autre micro.")
    }
}
