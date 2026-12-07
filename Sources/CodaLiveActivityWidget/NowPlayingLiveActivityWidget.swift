import ActivityKit
import CodaLiveActivity
import SwiftUI
import WidgetKit

@main
struct NowPlayingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingActivityAttributes.self) { context in
            LockScreenNowPlayingActivity(state: context.state)
                .widgetURL(NowPlayingActivityLink.url)
                .activityBackgroundTint(Color(red: 0.12, green: 0.12, blue: 0.15))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(context.state.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActivityPlaybackProgress(state: context.state)
                }
            } compactLeading: {
                Image(systemName: "music.note")
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
            } minimal: {
                Image(systemName: "music.note")
            }
            .widgetURL(NowPlayingActivityLink.url)
        }
    }
}

private enum NowPlayingActivityLink {
    static let url = URL(string: "coda://now-playing")!
}

private struct LockScreenNowPlayingActivity: View {
    let state: NowPlayingActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "music.note")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(state.artist)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !state.album.isEmpty {
                        Text(state.album)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(.white)
            }
            ActivityPlaybackProgress(state: state)
        }
        .padding(.vertical, 6)
        .foregroundStyle(.white)
    }
}

private struct ActivityPlaybackProgress: View {
    let state: NowPlayingActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.isPlaying {
                ProgressView(timerInterval: state.playbackInterval, countsDown: false)
            } else {
                ProgressView(value: min(state.elapsed, state.duration), total: max(state.duration, 1))
            }
        }
        .tint(.white)
    }
}
