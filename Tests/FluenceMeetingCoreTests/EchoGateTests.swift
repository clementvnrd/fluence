import Testing

@testable import FluenceMeetingCore

/// FLU-151: LocalVQE's output only where the far end speaks.
struct EchoGateTests {
    private func gate(_ farEnd: [Float], before: Int = 2, after: Int = 1) -> [Bool] {
        (0..<farEnd.count).map { EchoGate.enhances(hop: $0, farEnd: farEnd, before: before, after: after) }
    }

    @Test("a silent far end never gets the enhanced mic")
    func silentFarEnd() {
        #expect(gate([0, 0.1, 0.49, 0.2, 0]) == [false, false, false, false, false])
        #expect(!EchoGate.enhances(hop: 0, farEnd: []))
    }

    @Test("far-end speech opens the gate from `after` hops before it to `before` hops after it")
    func window() {
        //              0  1  2    3  4  5  6  7
        let farEnd: [Float] = [0, 0, 0, 0.9, 0, 0, 0, 0]
        // Mic hop h looks at far-end hops h-2 ... h+1.
        #expect(gate(farEnd) == [false, false, true, true, true, true, false, false])
    }

    @Test("the threshold is inclusive")
    func threshold() {
        #expect(EchoGate.enhances(hop: 0, farEnd: [EchoGate.threshold], before: 0, after: 0))
        #expect(!EchoGate.enhances(hop: 0, farEnd: [EchoGate.threshold - 0.01], before: 0, after: 0))
    }

    @Test("hops the far end has not analysed yet count as silent")
    func notYetAnalysed() {
        // The mic is ahead of the system channel: nothing known past hop 1.
        #expect(!EchoGate.enhances(hop: 5, farEnd: [0.9, 0.9], before: 2, after: 1))
        #expect(EchoGate.enhances(hop: 2, farEnd: [0, 0.9], before: 2, after: 1))
    }

    @Test("the shipped window: ±4 hops back, 1 ahead")
    func shippedWindow() {
        var farEnd = [Float](repeating: 0, count: 20)
        farEnd[10] = 0.8
        let open = (0..<20).filter { EchoGate.enhances(hop: $0, farEnd: farEnd) }
        #expect(open == Array((10 - EchoGate.after)...(10 + EchoGate.before)))
    }
}
