import Foundation
import Testing

@testable import FluenceMeetingCore

struct SystemEventStopTests {
    @Test func aLockedOrDarkScreenKeepsRecording() {
        #expect(StopPolicy.reason(for: .screenLocked) == nil)
        #expect(StopPolicy.reason(for: .displaySlept) == nil)
    }

    @Test func realSleepAndAnotherUserStopAndSave() {
        #expect(StopPolicy.reason(for: .systemWillSleep) == .systemSleep)
        #expect(StopPolicy.reason(for: .userSwitchedOut) == .userSwitched)
    }

    @Test func onlyTheUsersOwnStopSilencesTheOffer() {
        #expect(!StopPolicy.offersAgain(after: .user))
        for reason in [StopReason.callEnded, .silence, .maxDuration, .systemSleep, .userSwitched, .captureFailed] {
            #expect(StopPolicy.offersAgain(after: reason))
        }
    }

    @Test func anOldScreenLockedValueStillDecodes() throws {
        let decoded = try JSONDecoder().decode(StopReason.self, from: Data(#""screenLocked""#.utf8))
        #expect(decoded == .screenLocked)
    }
}

struct RecoveryPlanTests {
    @Test func twoAttemptsThenOneAnnouncementThenQuiet() {
        #expect(RecoveryPlan.decide(previousAttempts: 0) == .attempt(number: 1))
        #expect(RecoveryPlan.decide(previousAttempts: 1) == .attempt(number: 2))
        #expect(RecoveryPlan.decide(previousAttempts: 2) == .giveUp(announce: true))
        #expect(RecoveryPlan.decide(previousAttempts: RecoveryPlan.announcedCount) == .giveUp(announce: false))
    }

    @Test func aCorruptCountIsReadAsNone() {
        #expect(RecoveryPlan.decide(previousAttempts: -3) == .attempt(number: 1))
    }
}

struct TapWatchdogTests {
    @Test func waitsDoubleAndStayAtAMinute() {
        let waits = (1...8).map { TapWatchdog.delay(afterRebuilds: $0) }
        #expect(waits == [5, 10, 20, 40, 60, 60, 60, 60])
        #expect(TapWatchdog.delay(afterRebuilds: 10_000) == 60)
    }

    @Test func firstRebuildAfterFiveSecondsOfSilence() {
        #expect(!TapWatchdog.isRebuildDue(silentFor: 4.9, sinceLastRebuild: nil, rebuilds: 0))
        #expect(TapWatchdog.isRebuildDue(silentFor: 5, sinceLastRebuild: nil, rebuilds: 0))
    }

    @Test func laterRebuildsFollowTheBackoffWithNoCap() {
        #expect(!TapWatchdog.isRebuildDue(silentFor: 30, sinceLastRebuild: 9, rebuilds: 2))
        #expect(TapWatchdog.isRebuildDue(silentFor: 30, sinceLastRebuild: 10, rebuilds: 2))
        #expect(TapWatchdog.isRebuildDue(silentFor: 3_600, sinceLastRebuild: 60, rebuilds: 200))
    }

    @Test func noticesAreFrenchAndHonest() {
        #expect(TapWatchdog.notice(nextTryIn: 20).contains("20\u{00A0}s"))
        #expect(DroppedAudio.notice(blocks: 0) == nil)
        #expect(DroppedAudio.notice(blocks: 3) != nil)
    }
}

/// FLU-153: the watchdog fed once a second by a scripted tap, as `MeetingSession` feeds it.
private struct TapReplay {
    var watchdog: TapWatchdog
    var tapStart: TimeInterval = 0
    var lastSignal: TimeInterval?
    /// Every decision that was not `.wait`, with its time.
    var events: [(time: TimeInterval, decision: TapWatchdog.Decision)] = []

    init(global: Bool) {
        watchdog = TapWatchdog(global: global)
    }

    var rebuildTimes: [TimeInterval] {
        events.compactMap { if case .rebuild = $0.decision { $0.time } else { nil } }
    }

    var notices: [String?] {
        events.compactMap { if case .rebuild(let notice) = $0.decision { notice } else { nil } }
    }

    var recoveries: [TimeInterval] {
        events.compactMap { $0.decision == .recovered ? $0.time : nil }
    }

    /// - Parameters:
    ///   - playing: whether the source plays during second `t`.
    ///   - sound: whether the tap in use carries signal during second `t`, given its age.
    mutating func run(_ seconds: ClosedRange<Int>, playing: (Int) -> Bool = { _ in true }, sound: (_ t: Int, _ age: TimeInterval) -> Bool) {
        for t in seconds {
            let now = TimeInterval(t)
            if sound(t, now - tapStart) { lastSignal = now }
            let decision = watchdog.update(
                at: now,
                secondsSinceSignal: now - (lastSignal ?? tapStart),
                everHadSignal: lastSignal != nil,
                sourcePlaying: playing(t)
            )
            guard decision != .wait else { continue }
            events.append((now, decision))
            if case .rebuild = decision {
                tapStart = now
                lastSignal = nil
            }
        }
    }
}

struct TapWatchdogReplayTests {
    /// Clément's 0.2.6 log: a global tap silent for minutes, rebuilt, then each fresh tap gives a
    /// one-second blip and goes quiet while some app keeps the output running. It used to be
    /// rebuilt every 5–30 s for 40 minutes, with a false permission warning first.
    @Test func aGlobalTapThatBlipsAfterEachRebuildIsRebuiltAFewTimesOnly() {
        var replay = TapReplay(global: true)
        // The original tap never carries anything; each rebuilt one blips one second in.
        replay.run(0...2_700, playing: { $0 >= 170 }, sound: { t, age in t > 170 && age == 1 })
        #expect(replay.rebuildTimes.first == 170)
        #expect(replay.rebuildTimes.count <= TapWatchdog.globalRebuildLimit)
        #expect(replay.recoveries.isEmpty)
        #expect(replay.notices.allSatisfy { $0 == nil })
    }

    @Test func noPermissionWarningUntilARebuiltTapIsSilentToo() {
        for global in [false, true] {
            var replay = TapReplay(global: global)
            replay.run(0...120, sound: { _, _ in false })
            #expect(replay.rebuildTimes.prefix(2) == [5, 10])
            #expect(replay.notices.prefix(3) == [nil, TapWatchdog.permissionNotice, nil])
            #expect(replay.notices.filter { $0 == TapWatchdog.permissionNotice }.count == 1)
        }
    }

    @Test func aRebuiltTapThatCarriedSoundNeverMeansPermission() {
        var replay = TapReplay(global: false)
        replay.run(0...600, sound: { t, age in t > 5 && age == 1 })
        #expect(!replay.notices.contains(TapWatchdog.permissionNotice))
    }

    @Test func aBlipDoesNotResetTheBackoff() {
        var replay = TapReplay(global: false)
        replay.run(0...600, sound: { _, age in age == 1 })
        let waits = zip(replay.rebuildTimes.dropFirst(), replay.rebuildTimes).map { $0 - $1 }
        #expect(replay.recoveries.isEmpty)
        #expect(waits == waits.sorted())
        #expect(waits.last ?? 0 >= 60)
        // A meeting app's tap keeps being retried (FLU-32), with the honest message.
        #expect(replay.rebuildTimes.count > TapWatchdog.globalRebuildLimit)
        #expect(replay.notices.dropFirst().allSatisfy { $0?.hasPrefix("Le son de l'appel est coupé") == true })
    }

    @Test func onlySustainedSoundRecoversAndResetsTheBackoff() {
        var replay = TapReplay(global: false)
        // Silent, rebuilt at 5 s; the new tap carries sound from 6 to 15 s, then nothing.
        replay.run(0...40, sound: { t, _ in (6...15).contains(t) })
        #expect(replay.recoveries == [9])
        // The next silence starts over: a rebuild 5 s after the sound stopped.
        #expect(replay.rebuildTimes.prefix(2) == [5, 20])
    }

    @Test func aRecoveredGlobalTapGetsItsRebuildsBack() {
        var replay = TapReplay(global: true)
        replay.run(0...100, sound: { _, _ in false })
        #expect(replay.rebuildTimes.count == TapWatchdog.globalRebuildLimit)
        replay.run(101...110, sound: { _, _ in true })
        #expect(replay.recoveries == [104])
        replay.run(111...200, sound: { _, _ in false })
        #expect(replay.rebuildTimes.count == 2 * TapWatchdog.globalRebuildLimit)
    }
}
