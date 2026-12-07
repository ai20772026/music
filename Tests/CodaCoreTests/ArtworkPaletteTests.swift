import CoreGraphics
import Foundation
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
import Testing
@testable import CodaCore

@Suite("Artwork palette")
struct ArtworkPaletteTests {
    @Test func flowingPaletteFollowsTheSelectedColor() {
        let red = ArtworkPalette.flowingColors(fromHex: "FF0000")
        let blue = ArtworkPalette.flowingColors(fromHex: "#0000FF")

        #expect(red.count == 4)
        #expect(red != blue)
        #expect(ArtworkPalette.flowingColors(fromHex: "invalid")
                == ArtworkPalette.flowingColors(fromHex: ArtworkColors.fallback.accentHex))
    }

    @MainActor
    @Test func accentUsesTheMostCommonArtworkHue() throws {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try #require(CGContext(
            data: nil,
            width: 10,
            height: 10,
            bitsPerComponent: 8,
            bytesPerRow: 40,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 6, height: 10))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 6, y: 0, width: 4, height: 10))
        let cgImage = try #require(context.makeImage())
        #if os(iOS)
        let image = UIImage(cgImage: cgImage)
        #elseif os(macOS)
        let image = NSImage(cgImage: cgImage, size: NSSize(width: 10, height: 10))
        #endif

        let palette = ArtworkPalette.extract(from: image, cacheKey: UUID().uuidString)
        let rgb = try #require(UInt32(palette.accentHex, radix: 16))
        #expect(((rgb >> 16) & 0xFF) > (rgb & 0xFF))
    }
}
