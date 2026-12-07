import Testing
@testable import CodaCore

@Suite("FLChan RMS beat gate")
struct FLChanRMSBeatGateTests {
    @Test func lowerThresholdDetectsQuieterRMSRise() {
        var sensitive = FLChanRMSBeatGate()
        var strict = FLChanRMSBeatGate()

        #expect(!sensitive.process(rms: 0.1, threshold: 1.1, at: 0))
        #expect(!strict.process(rms: 0.1, threshold: 1.5, at: 0))
        #expect(sensitive.process(rms: 0.12, threshold: 1.1, at: 0.05))
        #expect(!strict.process(rms: 0.12, threshold: 1.5, at: 0.05))
    }

    @Test func refractoryPeriodBlocksRapidRepeatedBeats() {
        var gate = FLChanRMSBeatGate()
        #expect(!gate.process(rms: 0.1, threshold: 1.1, at: 0))
        #expect(gate.process(rms: 0.13, threshold: 1.1, at: 0.2))
        #expect(!gate.process(rms: 0.08, threshold: 1.1, at: 0.24))
        #expect(!gate.process(rms: 0.15, threshold: 1.1, at: 0.3))
        #expect(!gate.process(rms: 0.08, threshold: 1.1, at: 0.35))
        #expect(gate.process(rms: 0.15, threshold: 1.1, at: 0.42))
    }
}
