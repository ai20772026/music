import SwiftUI

extension MusicProvider {
    var shortName: String {
        switch self {
        case .netease: return "云村"
        case .qq: return "鹅语"
        case .kugou: return "犬秀"
        case .qishui: return "蒸汽"
        case .bodian: return "渴望"
        case .migu: return "蘑菇"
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
        case .migu: return [0x635BFF, 0x9D8CFF, 0x4437C5, 0xC4B8FF].map(rgb)
        }
    }
}
