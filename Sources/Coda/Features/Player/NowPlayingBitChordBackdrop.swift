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

    var bottomLayerHeight: CGFloat {
        guard isFullBleed else { return 0.18 }
        return min(0.48, max(0.28, 0.30 + extensionWeight * 0.11 + scaleWeight * 0.07))
    }

    var bottomOpacity: Double {
        guard isFullBleed else { return 0.16 }
        return 0.24 + Double(extensionWeight) * 0.10 + Double(scaleWeight) * 0.08
    }

    var blurRadius: CGFloat {
        guard isFullBleed else { return 10 }
        return 14 + extensionWeight * 10 + scaleWeight * 4
    }

    var gradientStart: CGFloat {
        0.08 + extensionWeight * 0.12 + scaleWeight * 0.04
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
    let bottomPalette: ArtworkBottomPalette?
    let blend: NowPlayingArtworkBlend
    let isPlaying: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var artworkMesh: NowPlayingArtworkMesh?

    private var flowingPalette: [Color] {
        ArtworkPalette.flowingColors(fromHex: colors.accentHex)
    }

    private var resolvedBottomPalette: ArtworkBottomPalette {
        bottomPalette ?? artworkMesh?.bottomPalette
            ?? ArtworkBottomPalette(main: colors.secondary, edge: colors.primary)
    }

    private var meshTaskID: String {
        let imageID = artwork.map { ObjectIdentifier($0).hashValue } ?? 0
        return "\(artworkKey ?? "")-\(imageID)"
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let palette = flowingPalette
            let bottomPalette = resolvedBottomPalette
            let edgeHeight = size.height * blend.coverFadeStart

            ZStack(alignment: .bottom) {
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

                ArtworkBottomBlendLayer(
                    palette: bottomPalette,
                    blend: blend,
                    isPlaying: isPlaying,
                    reduceMotion: reduceMotion
                )
                .frame(height: size.height * blend.bottomLayerHeight)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(width: size.width, height: size.height)
            .animation(.easeInOut(duration: 0.85), value: colors)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: blend)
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

private struct ArtworkBottomBlendLayer: View {
    let palette: ArtworkBottomPalette
    let blend: NowPlayingArtworkBlend
    let isPlaying: Bool
    let reduceMotion: Bool

    @State private var breathing = false

    private var shouldBreathe: Bool { isPlaying && !reduceMotion }

    private var breathingAnimation: Animation {
        shouldBreathe
            ? .easeInOut(duration: 4.2).repeatForever(autoreverses: true)
            : .easeOut(duration: 0.45)
    }

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: palette.main, location: 0),
                .init(color: palette.main, location: 0.46),
                .init(color: palette.edge, location: 1)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            LinearGradient(
                colors: [.black.opacity(0.12), .black.opacity(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.72), location: blend.gradientStart),
                    .init(color: .black, location: min(1, blend.gradientStart + 0.32)),
                    .init(color: .black, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .blur(radius: blend.blurRadius)
        .opacity(blend.bottomOpacity * (breathing ? 1.035 : 0.965))
        .animation(.easeInOut(duration: 0.85), value: palette)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: blend)
        .animation(breathingAnimation, value: breathing)
        .onAppear { breathing = shouldBreathe }
        .onChange(of: isPlaying) { _ in breathing = shouldBreathe }
        .onChange(of: reduceMotion) { _ in breathing = shouldBreathe }
    }
}
#endif
