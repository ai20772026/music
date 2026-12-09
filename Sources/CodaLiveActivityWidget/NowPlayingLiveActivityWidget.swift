import ActivityKit
import CodaLiveActivity
import SwiftUI
import UIKit
import WidgetKit

@main
struct NowPlayingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingActivityAttributes.self) { context in
            Link(destination: NowPlayingActivityLink.url(forTrackID: context.state.trackID)) {
                LockScreenNowPlayingActivity(state: context.state)
            }
                .buttonStyle(.plain)
                .activityBackgroundTint(Color(red: 0.12, green: 0.12, blue: 0.15))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityArtwork(data: context.state.artworkData)
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                ActivityArtwork(data: context.state.artworkData)
                    .frame(width: 18, height: 18)
                    .clipShape(Circle())
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
            } minimal: {
                ActivityArtwork(data: context.state.artworkData)
                    .frame(width: 18, height: 18)
                    .clipShape(Circle())
            }
            .widgetURL(NowPlayingActivityLink.url(forTrackID: context.state.trackID))
        }
    }
}

private struct LockScreenNowPlayingActivity: View {
    let state: NowPlayingActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ActivityArtwork(data: state.artworkData)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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

private struct ActivityArtwork: View {
    let data: Data

    var body: some View {
        Group {
            if data.count <= 1_200, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(.white.opacity(0.14))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ActivityPlaybackProgress: View {
    let state: NowPlayingActivityAttributes.ContentState

    var body: some View {
        ProgressView(
            value: min(max(state.elapsed, 0), max(state.duration, 1)),
            total: max(state.duration, 1)
        )
        .tint(.white)
    }
}
