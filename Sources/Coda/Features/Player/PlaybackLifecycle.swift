import SwiftUI

struct PlaybackLifecycle: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @State private var wasInBackground = false
    #endif

    func body(content: Content) -> some View {
        content
            .task { await SyncService.shared.start() }
            #if os(macOS)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { PlayerService.shared.refreshPlaybackPresentation() }
                PlayerService.shared.checkpointPlayback()
                Task { await SyncService.shared.setForeground(phase == .active) }
            }
            #else
            .onChange(of: scenePhase) { phase in
                if phase == .background {
                    wasInBackground = true
                }
                if phase == .active {
                    let player = PlayerService.shared
                    player.refreshPlaybackPresentation()
                    if wasInBackground, player.hasCurrentTrack {
                        // Return from system Now Playing surfaces to the in-app player.
                        player.showNowPlaying = true
                    }
                    wasInBackground = false
                }
                PlayerService.shared.checkpointPlayback()
                Task { await SyncService.shared.setForeground(phase == .active) }
            }
            #endif
    }
}
