import Foundation
import Testing
@testable import CodaCore

@Suite("Mini Player Artwork Rotation Tests")
struct MiniPlayerArtworkRotationTests {
    @Test func pausesAtCurrentAngleAndResumesFromThere() {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let pausedAt = startedAt.addingTimeInterval(5)
        var rotation = MiniPlayerArtworkRotation()

        rotation.setPlaying(true, at: startedAt)
        #expect(abs(rotation.angle(at: pausedAt) - 90) < 0.001)

        rotation.setPlaying(false, at: pausedAt)
        #expect(abs(rotation.angle(at: pausedAt.addingTimeInterval(30)) - 90) < 0.001)

        let resumedAt = pausedAt.addingTimeInterval(30)
        rotation.setPlaying(true, at: resumedAt)
        #expect(abs(rotation.angle(at: resumedAt.addingTimeInterval(2.5)) - 135) < 0.001)
    }

    @Test func repeatedPlayingUpdatesDoNotRestartRotation() {
        let startedAt = Date(timeIntervalSince1970: 1_000)
        var rotation = MiniPlayerArtworkRotation()
        rotation.setPlaying(true, at: startedAt)
        rotation.setPlaying(true, at: startedAt.addingTimeInterval(5))

        #expect(abs(rotation.angle(at: startedAt.addingTimeInterval(10)) - 180) < 0.001)
    }
}
