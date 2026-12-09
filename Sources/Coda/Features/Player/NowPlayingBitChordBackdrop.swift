// SPDX-License-Identifier: GPL-3.0-only
// Artwork-mesh presentation adapted for SwiftUI from BitChord's ArtworkMeshBackdrop.kt.
import SwiftUI

#if os(iOS)
struct NowPlayingArtworkBlend: Equatable {
    static let baseCoverFadeStart: CGFloat = 0.58
    static let neutral = NowPlayingArtworkBlend(isFullBleed: false, extensionDistance: 0, artworkScale: 1)

    let isFullBleed: Bool
    let extensionDistance: CGFloat
    let artworkScale: CGFloat

    private var extensionWeight: CGFloat {
        min(max(extensionDistance / 72, 0), 1)
    }

    private var scaleWeight: CGFloat {
        min(max((artworkScale - 1) / 0.55, 0), 1)
    }

    var coverFadeStart: CGFloat {
        max(0.44, Self.baseCoverFadeStart - extensionWeight * 0.07 - scaleWeight * 0.03)
    }

    func differs(from other: Self) -> Bool {
        isFullBleed != other.isFullBleed
            || abs(extensionDistance - other.extensionDistance) > 0.5
            || abs(artworkScale - other.artworkScale) > 0.005
    }
}

struct NowPlayingArtworkBlendPreferenceKey: PreferenceKey {
    static let defaultValue = NowPlayingArtworkBlend.neutral

    static func reduce(value: inout NowPlayingArtworkBlend, nextValue: () -> NowPlayingArtworkBlend) {
        value = nextValue()
    }
}

struct NowPlayingBitChordBackdrop: View {
    let artwork: PlatformImage?
    let artworkKey: String?
    let colors: ArtworkColors
    let blend: NowPlayingArtworkBlend
    let animatedEdgeColors: [Color]?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var artworkMesh: NowPlayingArtworkMesh?

    private var flowingPalette: [Color] {
        ArtworkPalette.flowingColors(fromHex: colors.accentHex)
    }

    private var meshTaskID: String {
        let imageID = artwork.map { ObjectIdentifier($0).hashValue } ?? 0
        return "\(artworkKey ?? "")-\(imageID)"
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let palette = flowingPalette
            let edgeHeight = size.height * blend.coverFadeStart

            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [palette[0], palette[3], palette[1]],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if let artworkMesh {
                    VStack(spacing: 0) {
                        Image(platformImage: artworkMesh.edge)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: size.width, height: edgeHeight)
                            .clipped()
                        Image(platformImage: artworkMesh.texture)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: size.width, height: max(0, size.height - edgeHeight))
                            .clipped()
                    }
                    .frame(width: size.width, height: size.height, alignment: .top)
                }
                if let animatedEdgeColors, animatedEdgeColors.count > 1 {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: edgeHeight)
                        ZStack {
                            LinearGradient(
                                colors: animatedEdgeColors,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            LinearGradient(
                                stops: [
                                    .init(color: animatedEdgeColors.first?.opacity(0.24) ?? .clear, location: 0),
                                    .init(color: .clear, location: 0.48),
                                    .init(color: animatedEdgeColors.last?.opacity(0.22) ?? .clear, location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }
                        .blur(radius: 24)
                        .opacity(0.78)
                        .mask {
                            LinearGradient(
                                colors: [.black.opacity(0.92), .black.opacity(0.48)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .clipped()
                    .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(.easeInOut(duration: 0.85), value: colors)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: blend)
            .animation(.easeInOut(duration: 0.65), value: animatedEdgeColors)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: meshTaskID) {
            rebuildMesh()
        }
    }

    private func rebuildMesh() {
        guard let artwork else {
            artworkMesh = nil
            return
        }
        let seed = artworkKey?.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } ?? 0
        artworkMesh = NowPlayingArtworkMeshRenderer.render(from: artwork, seed: seed)
    }
}
#endif
