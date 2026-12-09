// SPDX-License-Identifier: GPL-3.0-only
// Artwork-mesh presentation adapted for SwiftUI from BitChord's ArtworkMeshBackdrop.kt.
import SwiftUI

#if os(iOS)
struct NowPlayingBitChordBackdrop: View {
    let artwork: PlatformImage?
    let artworkKey: String?
    let colors: ArtworkColors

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

            ZStack {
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
                            .frame(width: size.width, height: size.height * 0.58)
                            .clipped()
                        Image(platformImage: artworkMesh.texture)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: size.width, height: size.height * 0.42)
                            .clipped()
                    }
                    .frame(width: size.width, height: size.height)
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: colors)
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
