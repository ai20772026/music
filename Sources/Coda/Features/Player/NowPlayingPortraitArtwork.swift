// SPDX-License-Identifier: GPL-3.0-only
// Adapted from youshen2/MeloX NowPlayingPortraitArtwork.swift at
// 09713edb847a0f0a3515a34f779cc630d4fe5985. See ThirdPartyNotices/MeloX.md.
import SwiftUI

#if os(iOS)
/// Portrait artwork backed by the already-loaded cover image.
struct NowPlayingPortraitArtwork<BottomContent: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder var bottomContent: () -> BottomContent
    let image: PlatformImage?
    let animatedArtworkURL: URL?
    let animatedArtworkFallbackURL: URL?
    let animatedArtworkRevision: Int
    let isArtworkPage: Bool
    let isPlaying: Bool
    var bottomGradientColor: Color = .black
    var bottomGradientHeight: CGFloat = 140
    var isFullBleed = false
    var showsStillImage = true

    @State private var bounceScale: CGFloat = 1
    @State private var animatedArtworkBottomColor: Color?

    var body: some View {
        Group {
            if isFullBleed {
                artworkContent
            } else {
                artworkContent
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(bounceScale)
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: shadowOffset)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: isPlaying)
        .task(id: shouldBounce) { await animateBounce() }
        .onChange(of: reduceMotion) { reduced in
            if reduced { resetBounce() }
        }
    }

    private var artworkContent: some View {
        GeometryReader { geometry in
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
                        onBottomColorChange: { animatedArtworkBottomColor = $0 },
                        fallbackURL: animatedArtworkFallbackURL,
                        isPlaying: true,
                        reloadID: animatedArtworkRevision,
                        fitsFrame: !isFullBleed,
                        restartOnForeground: true
                    )
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay(alignment: .bottom) {
                if isFullBleed {
                    ZStack(alignment: .bottom) {
                        if animatedArtworkURL != nil {
                            let tint = animatedArtworkBottomColor ?? bottomGradientColor
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: tint.opacity(0.30), location: 0.35),
                                    .init(color: bottomGradientColor.opacity(0.72), location: 0.65),
                                    .init(color: bottomGradientColor.opacity(0.95), location: 0.88),
                                    .init(color: bottomGradientColor, location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: min(max(0, bottomGradientHeight), geometry.size.height))
                            .frame(maxWidth: .infinity)
                            .animation(.easeInOut(duration: 0.3), value: animatedArtworkBottomColor)
                        }
                        bottomContent()
                    }
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private var shouldBounce: Bool { isArtworkPage && !isFullBleed && isPlaying && !reduceMotion }
    private var shadowOpacity: Double { isArtworkPage && !isFullBleed ? (isPlaying ? 0.34 : 0.18) : 0 }
    private var shadowRadius: CGFloat { isArtworkPage && !isFullBleed ? (isPlaying ? 26 : 14) : 0 }
    private var shadowOffset: CGFloat { isArtworkPage && !isFullBleed ? (isPlaying ? 15 : 8) : 0 }

    private func resetBounce() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { bounceScale = 1 }
    }

    private func animateBounce() async {
        resetBounce()
        guard shouldBounce else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.17)) { bounceScale = 1.055 }
        do { try await Task.sleep(for: .milliseconds(170)) }
        catch { return }
        guard !Task.isCancelled else { return }
        if #available(iOS 17, *) {
            withAnimation(.spring(duration: 0.42, bounce: 0.24)) { bounceScale = 1 }
        } else {
            // iOS 16 has no duration/bounce spring API.
            withAnimation(.spring(response: 0.42, dampingFraction: 0.76)) { bounceScale = 1 }
        }
    }
}

struct PortraitArtworkFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 0, next.height > 0 { value = next }
    }
}

struct PortraitArtworkVideoFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 0, next.height > 0 { value = next }
    }
}

struct PortraitArtworkMetadataFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 0, next.height > 0, next.maxY > value.maxY { value = next }
    }
}

struct PortraitLyricsEntranceID: Equatable {
    let expanded: Bool
    let trackID: Int?
    let prepared: Bool
}
#endif
