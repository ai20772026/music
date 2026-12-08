import Testing
@testable import CodaCore

@Suite("Download progress")
@MainActor
struct DownloadProgressTests {
    @Test func reportsAverageSpeedFromRecentSamples() {
        let progress = DownloadProgress()
        let jobID = UUID()
        progress.update(jobID: jobID, received: 0, expected: 2_000, at: 0)
        progress.update(jobID: jobID, received: 1_000, expected: 2_000, at: 1)

        #expect(progress.values[jobID]?.bytesPerSecond == 1_000)

        progress.update(jobID: jobID, received: 1_500, expected: 2_000, at: 3)
        #expect(progress.values[jobID]?.bytesPerSecond == 250)
    }

    @Test func resetClearsSamplesAndProgress() {
        let progress = DownloadProgress()
        let jobID = UUID()
        progress.update(jobID: jobID, received: 500, expected: 1_000, at: 0)
        progress.reset(jobID: jobID)
        progress.update(jobID: jobID, received: 800, expected: 1_000, at: 1)

        #expect(progress.values[jobID]?.bytesPerSecond == 0)
        #expect(progress.values[jobID]?.received == 800)
    }
}
