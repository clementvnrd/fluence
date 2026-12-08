import Testing

@testable import FluenceCore

/// A chosen microphone must not be treated as a broken one (FLU-62).
struct CaptureConfigurationPolicyTests {
    typealias Format = CaptureConfigurationPolicy.Format

    let webcam = Format(sampleRate: 16_000, channelCount: 2)
    let builtIn = Format(sampleRate: 44_100, channelCount: 1)

    @Test("running on the format the tap was installed with: nothing to recover")
    func harmlessNotification() {
        #expect(!CaptureConfigurationPolicy.needsRecovery(isRunning: true, installed: webcam, current: webcam))
    }

    @Test("the device changed rate under the tap: recover")
    func rateChanged() {
        #expect(CaptureConfigurationPolicy.needsRecovery(isRunning: true, installed: builtIn, current: webcam))
        let mono = Format(sampleRate: 16_000, channelCount: 1)
        #expect(CaptureConfigurationPolicy.needsRecovery(isRunning: true, installed: webcam, current: mono))
    }

    @Test("the engine stopped: recover, whatever the format")
    func engineStopped() {
        #expect(CaptureConfigurationPolicy.needsRecovery(isRunning: false, installed: webcam, current: webcam))
    }

    @Test("no tap installed yet: recover")
    func nothingInstalled() {
        #expect(CaptureConfigurationPolicy.needsRecovery(isRunning: true, installed: nil, current: webcam))
    }

    // MARK: - FLU-153: Bluetooth profile switches

    let hfp = Format(sampleRate: 24_000, channelCount: 1)
    let a2dp = Format(sampleRate: 48_000, channelCount: 1)

    /// Drives `Recovery` the way `AudioCapture` does: each change posts a notification; one
    /// that finds no recovery under way starts one (a restart, never with audio here: the worst
    /// case), read one main-queue hop later; later ones join it.
    func replay(_ changes: [(at: Double, format: Format)], until end: Double = 10)
        -> (installs: [(at: Double, format: Format)], lost: Bool) {
        func format(at time: Double) -> Format { changes.last { $0.at <= time }!.format }
        var recovery = CaptureConfigurationPolicy.Recovery()
        var installs: [(at: Double, format: Format)] = []
        var pending = changes[...]
        var poll: Double?
        while let next = [pending.first?.at, poll].compactMap({ $0 }).min(), next <= end {
            if let change = pending.first, change.at == next {
                pending.removeFirst()
                if poll == nil {
                    guard recovery.restart(heard: false) else { return (installs, true) }
                    poll = change.at + 0.137
                }
                recovery.changed(at: change.at)
            } else if let at = poll {
                if let delay = recovery.wait(format(at: at), at: at) {
                    poll = at + delay
                } else {
                    installs.append((at, format(at: at)))
                    poll = nil
                }
            }
        }
        return (installs, false)
    }

    @Test("13:44 replayed: 24k → 48k → 24k → 48k within 3 s loses nothing and taps the settled rate")
    func airPodsSwitchesOf1344() {
        // Seconds after the first self-stop (13:44:10.348), from the audit's log.
        let changes: [(at: Double, format: Format)] = [(0, hfp), (0.611, a2dp), (1.188, hfp), (2.152, a2dp)]
        let result = replay(changes)
        #expect(!result.lost)
        #expect(result.installs.last?.format == a2dp)
        for install in result.installs {
            // Never a format read mid-switch: nothing changed during the settle before it.
            #expect(!changes.contains { $0.at > install.at - CaptureConfigurationPolicy.settle && $0.at <= install.at })
            #expect(install.format == changes.last { $0.at <= install.at }?.format)
        }
    }

    @Test("a device that keeps switching is waited out, not restarted into")
    func switchesAreCoalesced() {
        let changes = (0..<25).map { (at: Double($0) * 0.2, format: $0.isMultiple(of: 2) ? hfp : a2dp) }
        let result = replay(changes)
        #expect(!result.lost)
        #expect(result.installs.count == 1)
        #expect((result.installs.first?.at ?? 0) >= 4.8 + CaptureConfigurationPolicy.settle - 0.001)
    }

    @Test("only restarts that got no audio count as flapping; audio resets the count")
    func silentRestartsOnly() {
        var silent = CaptureConfigurationPolicy.Recovery()
        let first = silent.restart(heard: false)
        let second = silent.restart(heard: false)
        let third = silent.restart(heard: false)
        let fourth = silent.restart(heard: false)
        #expect(first && second && third && !fourth)

        var talking = CaptureConfigurationPolicy.Recovery()
        for _ in 0..<10 {
            let goesOn = talking.restart(heard: true)
            #expect(goesOn)
        }
    }
}
