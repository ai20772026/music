import SwiftUI

struct MiniPlayerArtworkRotation {
    private(set) var completedDegrees = 0.0
    private var startedAt: Date?

    mutating func setPlaying(_ isPlaying: Bool, at date: Date) {
        if isPlaying {
            guard startedAt == nil else { return }
            startedAt = date
        } else {
            guard let startedAt else { return }
            completedDegrees = angle(at: date)
            self.startedAt = nil
        }
    }

    func angle(at date: Date) -> Double {
        let elapsed = startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0
        return (completedDegrees + elapsed * 18).truncatingRemainder(dividingBy: 360)
    }
}

struct MiniPlayerArtwork: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var clock = PlayerService.shared.clock
    @State private var rotation = MiniPlayerArtworkRotation()

    let size: CGFloat

    private var shouldRotate: Bool { player.isPlaying && !reduceMotion }

    private var progress: Double {
        guard player.duration.isFinite, player.duration > 0 else { return 0 }
        return min(1, max(0, clock.progress / player.duration))
    }

    var body: some View {
        let ringWidth = max(1.4, size * 0.055)
        ZStack {
            Circle()
                .stroke(.primary.opacity(0.18), lineWidth: ringWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldRotate)) { timeline in
                CachedAsyncImage(url: player.currentTrack?.album.picUrl?.resizedImageURL(128))
                    .frame(width: max(0, size - ringWidth * 4), height: max(0, size - ringWidth * 4))
                    .clipShape(Circle())
                    .rotationEffect(.degrees(rotation.angle(at: timeline.date)))
            }
        }
        .frame(width: size, height: size)
        .onAppear { rotation.setPlaying(shouldRotate, at: Date()) }
        .onChange(of: shouldRotate) { isPlaying in
            rotation.setPlaying(isPlaying, at: Date())
        }
        .accessibilityHidden(true)
    }
}
