import SwiftUI

struct MusicAccountsManagementView: View {
    @StateObject private var presentation = MusicAccountsPresentation()
    @State private var editMode: EditMode = .inactive
    #if os(iOS)
    @ObservedObject private var bilibiliAccountPresentation = BilibiliAccountPresentation.shared
    #endif

    var body: some View {
        Form {
            MusicAccountsSection(presentation: presentation)
                .pageFormRows()
            #if os(iOS)
            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            #endif
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .environment(\.editMode, $editMode)
        .modifier(MusicAccountsPresenter(presentation: presentation))
        #if os(iOS)
        .modifier(BilibiliAccountPresenter(presentation: bilibiliAccountPresentation))
        #endif
        .navigationTitle("账号管理")
        .onDisappear { SettingsReordering.shared.target = nil }
    }
}
