import SwiftUI

extension MusicProvider {
    var shortName: String {
        switch self {
        case .netease: return "云村"
        case .qq: return "鹅语"
        case .kugou: return "犬秀"
        case .qishui: return "蒸汽"
        case .bodian: return "冰点"
        case .migu: return "迷谷"
        case .kuwo: return "扣我"
        }
    }

    /// Four related tones for its generated mix covers.
    var palette: [Color] {
        func rgb(_ value: UInt32) -> Color {
            Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
        switch self {
        case .netease: return [0xFF2600, 0xFF8A7A, 0xD4142A, 0xFFB3AE].map(rgb)
        case .qq: return [0x12B86E, 0xF5CC1B, 0x0B8F72, 0x8ED65A].map(rgb)
        case .kugou: return [0x0062FF, 0x5FB2FF, 0x0040C2, 0x8FB4FF].map(rgb)
        case .qishui: return [0x18A83A, 0x9AD03A, 0x0B2A1C, 0x22B3A0].map(rgb)
        case .bodian: return [0x05C995, 0x3FD9B4, 0x067A63, 0x7FE3C6].map(rgb)
        case .migu: return [0xE60044, 0xFF779B, 0xA90030, 0xFDB5C3].map(rgb)
        case .kuwo: return [0xFF5000, 0xFF9A32, 0xCE3900, 0xFFD065].map(rgb)
        }
    }

}

enum BilibiliPlatformStyle {
    static let brandColorHex = "FB7299"
    static let accentColor = Theme.color(fromHex: brandColorHex) ?? .pink
    static let palette: [Color] = [
        Color(hue: 0.953, saturation: 0.42, brightness: 1.0),
        Color(hue: 0.953, saturation: 0.55, brightness: 0.98),
        Color(hue: 0.953, saturation: 0.82, brightness: 0.72),
        Color(hue: 0.953, saturation: 0.25, brightness: 1.0),
    ]
    static let paletteKey = "bilibili-\(brandColorHex)"
}
