import SwiftUI

struct MusicAccountsManagementView: View {
    @StateObject private var presentation = MusicAccountsPresentation()
    @State private var editMode: EditMode = .inactive
    #if os(iOS)
    @ObservedObject private var musicFreePlugins = ExternalPluginRegistry.musicFree
    @ObservedObject private var myGoPlugins = ExternalPluginRegistry.myGo
    #endif

    var body: some View {
        Form {
            MusicAccountsSection(presentation: presentation)
                .pageFormRows()
            #if os(iOS)
            Section("插件音源") {
                ForEach(AppPlatformRegistry.all().filter {
                    if case .plugin = $0.source { return true }
                    return false
                }) { platform in
                    if case .plugin(let kind, _) = platform.source {
                        NavigationLink {
                            PluginManagementView(kind: kind)
                        } label: {
                            Label(platform.name, systemImage: "puzzlepiece.extension")
                        }
                    }
                }
            }
            #endif
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .environment(\.editMode, $editMode)
        .modifier(MusicAccountsPresenter(presentation: presentation))
        .navigationTitle("账号管理")
        .onDisappear { SettingsReordering.shared.target = nil }
    }
}
