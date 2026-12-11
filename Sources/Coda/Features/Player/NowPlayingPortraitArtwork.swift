// SPDX-License-Identifier: GPL-3.0-only
// Adapted from youshen2/MeloX NowPlayingPortraitArtwork.swift at
// 09713edb847a0f0a3515a34f779cc630d4fe5985. See ThirdPartyNotices/MeloX.md.
import SwiftUI

#if os(iOS)
/// Portrait artwork backed by the already-loaded cover image.
struct NowPlayingPortraitArtwork: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let image: PlatformImage?
    let animatedArtworkURL: URL?
    let animatedArtworkFallbackURL: URL?
    var onAnimatedArtworkBottomColorChange: ((Color?) -> Void)?
    let animatedArtworkRevision: Int
    let isArtworkPage: Bool
    let isPlaying: Bool
    var isFullBleed = false
    var showsStillImage = true
    var staticCoverSize: CGFloat? = nil

    var body: some View {
        Group {
            if isFullBleed {
                artworkContent
            } else if let staticCoverSize, staticCoverSize > 0 {
                artworkContent
                    .modifier(PlayerArtworkFrame(size: staticCoverSize, style: .detail))
            } else {
                artworkContent
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: shadowOffset)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: isPlaying)
    }

    private var artworkContent: some View {
        ZStack {
            Rectangle().fill(.white.opacity(0.06))
                .overlay {
                    if image == nil, animatedArtworkURL == nil, showsStillImage {
                        Image(systemName: "music.note")
                            .font(.system(size: 48, weight: .light))
                            .foregroundStyle(.white.opacity(0.3))
                    }
                }
            if showsStillImage, let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
            if let animatedArtworkURL {
                AnimatedArtworkVideo(
                    url: animatedArtworkURL,
                    onBottomColorChange: onAnimatedArtworkBottomColorChange,
                    fallbackURL: animatedArtworkFallbackURL,
                    isPlaying: true,
                    reloadID: animatedArtworkRevision,
                    fitsFrame: false,
                    restartOnForeground: true
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mask {
            if isFullBleed {
                LinearGradient(
                    stops: [
                        .init(color: .white, location: 0),
                        .init(color: .white, location: 0.72),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Color.white
            }
        }
        .clipped()
    }

    private var shadowOpacity: Double { isArtworkPage && !isFullBleed ? (isPlaying ? 0.34 : 0.18) : 0 }
    private var shadowRadius: CGFloat { isArtworkPage && !isFullBleed ? (isPlaying ? 26 : 14) : 0 }
    private var shadowOffset: CGFloat { isArtworkPage && !isFullBleed ? (isPlaying ? 15 : 8) : 0 }
}

struct PortraitArtworkLayoutFrames: Equatable {
    var artwork: CGRect = .zero
    var video: CGRect = .zero
    var metadata: CGRect = .zero
}

struct PortraitArtworkLayoutFramesKey: PreferenceKey {
    static let defaultValue = PortraitArtworkLayoutFrames()

    static func reduce(value: inout PortraitArtworkLayoutFrames, nextValue: () -> PortraitArtworkLayoutFrames) {
        let next = nextValue()
        if next.artwork.width > 0, next.artwork.height > 0 { value.artwork = next.artwork }
        if next.video.width > 0, next.video.height > 0 { value.video = next.video }
        if next.metadata.width > 0, next.metadata.height > 0 { value.metadata = next.metadata }
    }
}

struct PortraitLyricsEntranceID: Equatable {
    let expanded: Bool
    let trackID: Int?
    let prepared: Bool
}
#endif
