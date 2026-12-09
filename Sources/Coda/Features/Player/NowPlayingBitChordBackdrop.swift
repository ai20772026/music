// SPDX-License-Identifier: GPL-3.0-only
// Artwork-mesh presentation adapted for SwiftUI from BitChord's ArtworkMeshBackdrop.kt.
import SwiftUI

#if os(iOS)
struct NowPlayingBitChordBackdrop: View {
    let artwork: PlatformImage?
    let colors: ArtworkColors
    let playing: Bool
    let animatedArtworkColor: Color?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var meshColors: [Color] {
        let palette = ArtworkPalette.flowingColors(fromHex: colors.accentHex)
        return [
            animatedArtworkColor ?? colors.secondary,
            colors.secondary,
            palette[0],
            palette[2],
            palette[3]
        ]
    }

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !playing || reduceMotion)) { timeline in
                let size = geometry.size
                let time = timeline.date.timeIntervalSinceReferenceDate
                let palette = meshColors

                ZStack {
                    LinearGradient(
                        stops: [
                            .init(color: colors.primary.opacity(0.72), location: 0),
                            .init(color: colors.secondary.opacity(0.78), location: 0.56),
                            .init(color: palette[0], location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    if let artwork {
                        Image(platformImage: artwork)
                            .resizable()
                            .scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .blur(radius: 58)
                            .scaleEffect(1.16)
                            .opacity(0.18)
                    }

                    ForEach(palette.indices, id: \.self) { index in
                        let phase = Double(index) * 1.7
                        let diameter = max(size.width, size.height) * (0.78 + CGFloat(index % 3) * 0.16)
                        let home = Self.homes[index]
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        palette[index].opacity(0.52),
                                        palette[index].opacity(0.18),
                                        .clear
                                    ],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: diameter * 0.56
                                )
                            )
                            .frame(width: diameter, height: diameter)
                            .position(
                                x: size.width * home.x + CGFloat(sin(time * 0.07 + phase)) * size.width * 0.045,
                                y: size.height * home.y + CGFloat(cos(time * 0.06 + phase)) * size.height * 0.055
                            )
                            .blendMode(.screen)
                    }
                }
                .frame(width: size.width, height: size.height)
                .animation(.easeInOut(duration: 0.8), value: colors)
                .animation(.easeInOut(duration: 0.8), value: animatedArtworkColor)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let homes: [CGPoint] = [
        CGPoint(x: 0.22, y: 0.80),
        CGPoint(x: 0.78, y: 0.72),
        CGPoint(x: 0.30, y: 0.46),
        CGPoint(x: 0.72, y: 0.34),
        CGPoint(x: 0.48, y: 0.16)
    ]
}
#endif
