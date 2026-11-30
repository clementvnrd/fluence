import Foundation

/// FLU-151: which stretches of the mic get LocalVQE's echo-cancelled audio.
///
/// On a raw mic LocalVQE also removes real speech: on 20 real meetings, run whenever the output
/// was the Mac's speakers, it took the WER from 28.3 % to 43.6 % (FLU-150). Echo only exists
/// while the far end plays, so the mic takes the enhanced audio only around far-end speech and
/// the raw audio elsewhere; the canceller itself keeps running, so its state stays converged.
public enum EchoGate {
    /// The system channel's Silero probability that counts as far-end speech.
    public static let threshold: Float = 0.5
    /// Far-end hops looked at behind a mic hop: the echo path's delay and tail, and the VAD
    /// releasing late (4 hops = 1 s).
    public static let before = 4
    /// Far-end hops looked at ahead of a mic hop: the VAD rising a hop late at the start of
    /// far-end speech (1 hop = 256 ms).
    public static let after = 1

    /// Whether mic hop `hop` takes the enhanced audio: some far-end hop in
    /// `hop - before ... hop + after` reaches `threshold`. `farEnd`: the system channel's
    /// probability per hop on the same timeline; hops it has not analysed yet count as silent.
    public static func enhances(hop: Int, farEnd: [Float], before: Int = before, after: Int = after) -> Bool {
        let lower = max(0, hop - before), upper = min(farEnd.count - 1, hop + after)
        guard lower <= upper else { return false }
        return farEnd[lower...upper].contains { $0 >= threshold }
    }
}
