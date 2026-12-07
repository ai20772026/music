import Testing
@testable import CodaCore

// AutoMix's opt-in layering, as two pure rules.
//
// Both are decisions the player makes constantly and neither needs a player to
// state: `analysisWanted` is what a whole-track decode costs get charged
// against, and the queue-order cycle is the one place the order of the three
// states is written down now that the standalone AutoMix-order buttons are
// gone.

@Suite @MainActor struct AutoMixSettingsTests {

    // MARK: - What buys an analysis

    @Test func theMasterSwitchIsNecessaryForAnalysis() {
        // Every sub-setting on and the master off is still nothing: the master
        // is the one switch that means "do not spend CPU on my library".
        #expect(!PlayerService.analysisWanted(master: false, transitions: true,
                                              order: true, loudness: true))
    }

    @Test func anySingleConsumerIsEnoughToBuyAnAnalysis() {
        // Three consumers, three independent reasons. Transitions is the
        // obvious one; the other two are the regression this exists to stop —
        // turning transitions off used to be the same thing as turning the
        // analysis off, which silently took the loudness trim and the AutoMix
        // order with it.
        #expect(PlayerService.analysisWanted(master: true, transitions: true,
                                             order: false, loudness: false))
        #expect(PlayerService.analysisWanted(master: true, transitions: false,
                                             order: true, loudness: false))
        #expect(PlayerService.analysisWanted(master: true, transitions: false,
                                             order: false, loudness: true))
    }

    @Test func aMasterOnWithNothingToSpendItOnAnalyzesNothing() {
        #expect(!PlayerService.analysisWanted(master: true, transitions: false,
                                              order: false, loudness: false))
    }

    // MARK: - Manual crossfade

    @Test func fixedCrossfadeCanRunWithoutSmartAutoMix() {
        #expect(PlayerService.transitionsWanted(smartEnabled: false, crossfadeSeconds: 0) == false)
        #expect(PlayerService.transitionsWanted(smartEnabled: false, crossfadeSeconds: 5))
        #expect(PlayerService.transitionsWanted(smartEnabled: true, crossfadeSeconds: 0))
    }

    @Test func fixedCrossfadeUsesRequestedLengthAndEndsAtTrackBoundary() {
        let planned = PlayerService.fixedCrossfadePlan(
            outgoingDuration: 180, incomingDuration: 150, requestedDuration: 8
        )
        guard case .crossfade(let duration, let outPoint, let inPoint) = planned.plan else {
            Issue.record("Expected a fixed crossfade")
            return
        }
        #expect(duration == 8)
        #expect(outPoint == 172)
        #expect(inPoint == 0)
    }

    @Test func fixedCrossfadeIsBoundedByShortTrackAndRejectsUnknownDurations() {
        let bounded = PlayerService.fixedCrossfadePlan(
            outgoingDuration: 10, incomingDuration: 6, requestedDuration: 12
        )
        guard case .crossfade(let duration, let outPoint, _) = bounded.plan else {
            Issue.record("Expected a bounded crossfade")
            return
        }
        #expect(duration == 3)
        #expect(outPoint == 7)
        let unknownDuration = PlayerService.fixedCrossfadePlan(
            outgoingDuration: 0, incomingDuration: 120, requestedDuration: 5
        )
        guard case .gapless = unknownDuration.plan else {
            Issue.record("Expected gapless playback without a known duration")
            return
        }
    }

    // MARK: - The one queue-order control

    @Test func theShuffleButtonCyclesThroughAllThreeOrders() {
        #expect(PlayerService.nextQueueOrder(after: .listed,
                                             autoMixAvailable: true) == .shuffled)
        #expect(PlayerService.nextQueueOrder(after: .shuffled,
                                             autoMixAvailable: true) == .autoMix)
        #expect(PlayerService.nextQueueOrder(after: .autoMix,
                                             autoMixAvailable: true) == .listed)
    }

    @Test func withoutTheAutoMixOrderTheCycleIsTheTwoStateShuffleItAlwaysWas() {
        // iOS, AutoMix off, or the order sub-setting off. The button must
        // behave exactly as it did before the third state existed.
        #expect(PlayerService.nextQueueOrder(after: .listed,
                                             autoMixAvailable: false) == .shuffled)
        #expect(PlayerService.nextQueueOrder(after: .shuffled,
                                             autoMixAvailable: false) == .listed)
    }

    @Test func anAutoMixOrderThatIsNoLongerOfferedCyclesOutOfItself() {
        // The state can be entered and then have its setting turned off under
        // it; the cycle must still lead home rather than trapping the queue in
        // a mode nothing can reach any more.
        #expect(PlayerService.nextQueueOrder(after: .autoMix,
                                             autoMixAvailable: false) == .listed)
    }
}
