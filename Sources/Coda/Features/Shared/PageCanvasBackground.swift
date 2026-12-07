import SwiftUI

struct PageCanvasBackground: ViewModifier {
    @AppStorage(Theme.pageBackgroundEnabledKey) private var pageBackgroundEnabled = false
    @AppStorage(Theme.pageBackgroundColorHexKey) private var pageBackgroundColorHex = "EC4949"

    private var pageBackgroundColor: Color {
        Theme.color(fromHex: pageBackgroundColorHex) ?? Theme.accent
    }

    func body(content: Content) -> some View {
        content
            .background(Color.clear)
            .preference(
                key: AppPageBackgroundKey.self,
                value: pageBackgroundEnabled ? pageBackgroundColor : nil
            )
    }
}

extension View {
    func pageCanvasBackground() -> some View {
        modifier(PageCanvasBackground())
    }
}
