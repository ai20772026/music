import SwiftUI

#if os(iOS)
import UIKit
#endif

/// Edge-to-edge artwork hero that dissolves its foot into the detail page color.
struct DetailArtworkHero<Content: View>: View {
    let artworkURL: String?
    var animatedArtworkURL: URL? = nil
    var usesArtworkWash = false
    var artworkPixelSize = 2048
    var bottomFadeHeight: CGFloat = 0
    @ViewBuilder var content: () -> Content

    @Environment(\.detailArtworkPalette) private var artworkPalette

    private var pageColor: Color {
        usesArtworkWash ? artworkPalette.wash : artworkPalette.background
    }

    private var topBleed: CGFloat {
        #if os(iOS)
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        let fallback: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 59 : 24
        return max(window?.safeAreaInsets.top ?? fallback, fallback) + 44
        #else
        0
        #endif
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .top) {
                pageColor
                bleedLayer(
                    CachedAsyncImage(url: artworkURL?.resizedImageURL(artworkPixelSize), animated: false) {
                        Theme.LikedMusic.cover
                    },
                    size: size
                )
                #if os(iOS)
                if let animatedArtworkURL {
                    bleedLayer(
                        AnimatedArtworkVideo(
                            url: animatedArtworkURL,
                            fitsFrame: false,
                            bottomBlurRadius: 48,
                            bottomBlurOpacity: 0.76,
                            bottomBlurScale: 1.08,
                            bottomBlurHeightFraction: 0.32
                        ),
                        size: size
                    )
                }
                #endif
                if animatedArtworkURL == nil {
                    bleedLayer(
                        CachedAsyncImage(url: artworkURL?.resizedImageURL(artworkPixelSize), animated: false) {
                            Theme.LikedMusic.cover
                        }
                        .blur(radius: 48)
                        .mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.55),
                                    .init(color: .white, location: 0.85)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        },
                        size: size
                    )
                }
                bleedLayer(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.45),
                            .init(color: pageColor.opacity(0.30), location: 0.65),
                            .init(color: pageColor.opacity(0.72), location: 0.82),
                            .init(color: pageColor.opacity(0.95), location: 0.94),
                            .init(color: pageColor, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    size: size
                )
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .bottom) {
                content()
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Theme.Spacing.phonePage)
                    .padding(.bottom, Theme.Spacing.page)
            }
        }
        .overlay(alignment: .bottom) {
            if bottomFadeHeight > 0 {
                LinearGradient(
                    colors: [pageColor, .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: bottomFadeHeight)
                .offset(y: bottomFadeHeight)
                .allowsHitTesting(false)
            }
        }
        .aspectRatio(0.95, contentMode: .fit)
        .frame(maxHeight: 520)
    }

    private func bleedLayer<Layer: View>(_ layer: Layer, size: CGSize) -> some View {
        layer
            .frame(width: size.width, height: size.height + topBleed)
            .clipped()
            .offset(y: -topBleed)
            .frame(width: size.width, height: size.height, alignment: .top)
    }
}
