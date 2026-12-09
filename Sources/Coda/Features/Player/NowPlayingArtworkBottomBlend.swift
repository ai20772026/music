import SwiftUI

#if os(iOS)
/// Extends sampled artwork colors from the cover's lower edge behind the controls.
struct NowPlayingArtworkBottomBlend: View {
    let artwork: PlatformImage?
    let colors: [Color]
    let isPlaying: Bool

    private var averageColor: Color {
        guard !colors.isEmpty else { return Color(red: 0.12, green: 0.10, blue: 0.15) }
        return colors[colors.count / 2]
    }

    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: averageColor.opacity(0.03), location: 0),
                    .init(color: averageColor.opacity(isPlaying ? 0.76 : 0.66), location: 0.34),
                    .init(color: averageColor.opacity(0.58), location: 0.72),
                    .init(color: averageColor.opacity(0.30), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            if let artwork {
                Image(platformImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(isPlaying ? 1.10 : 1.05, anchor: .top)
                    .blur(radius: isPlaying ? 34 : 26)
                    .opacity(isPlaying ? 0.38 : 0.32)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0),
                                .init(color: .white.opacity(0.82), location: 0.34),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .clipped()
            }
            if !colors.isEmpty {
                LinearGradient(
                    colors: colors.map { $0.opacity(isPlaying ? 0.48 : 0.40) },
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white.opacity(0.86), location: 0.40),
                            .init(color: .white.opacity(0.34), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
        .animation(.easeInOut(duration: 0.55), value: isPlaying)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
