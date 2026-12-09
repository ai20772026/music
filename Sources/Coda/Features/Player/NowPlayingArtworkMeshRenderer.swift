#if os(iOS)
import CoreGraphics
import Foundation
import SwiftUI
import UIKit

struct NowPlayingArtworkMesh {
    let edge: PlatformImage
    let texture: PlatformImage
    let bottomPalette: ArtworkBottomPalette
}

enum NowPlayingArtworkMeshRenderer {
    private static let gridSize = 6
    private static let textureSize = 32

    static func render(from image: PlatformImage, seed: Int) -> NowPlayingArtworkMesh? {
        guard let source = image.cgImageRef else { return nil }
        var sourcePixels = [UInt8](repeating: 0, count: gridSize * gridSize * 4)
        let rendered = sourcePixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: gridSize,
                height: gridSize,
                bitsPerComponent: 8,
                bytesPerRow: gridSize * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            context.translateBy(x: 0, y: CGFloat(gridSize))
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: gridSize, height: gridSize))
            return true
        }
        guard rendered else { return nil }

        var grid = [UInt8](repeating: 0, count: sourcePixels.count)
        for row in 0..<gridSize {
            let sourceRow = gridSize - 1 - row
            for column in 0..<gridSize {
                let sourceOffset = (sourceRow * gridSize + column) * 4
                let targetOffset = (row * gridSize + column) * 4
                for channel in 0..<3 {
                    grid[targetOffset + channel] = sourcePixels[sourceOffset + channel]
                }
                grid[targetOffset + 3] = 255
            }
        }
        rotateRowsBelowEdge(&grid, seed: seed)
        var texture = resample(grid)
        for _ in 0..<3 {
            texture = blur(texture, horizontal: true)
            texture = blur(texture, horizontal: false)
        }

        guard let textureImage = makeImage(pixels: texture, width: textureSize, height: textureSize),
              let edgeImage = makeImage(
                pixels: Array(texture.prefix(textureSize * 4)),
                width: textureSize,
                height: 1
              ) else { return nil }
        return NowPlayingArtworkMesh(
            edge: edgeImage,
            texture: textureImage,
            bottomPalette: ArtworkBottomPalette(
                main: averageColor(in: texture, rows: (textureSize * 3 / 4)..<textureSize),
                edge: averageColor(in: texture, rows: (textureSize - 2)..<textureSize)
            )
        )
    }

    private static func averageColor(in pixels: [UInt8], rows: Range<Int>) -> Color {
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var count = 0.0
        for y in rows {
            for x in 0..<textureSize {
                let offset = (y * textureSize + x) * 4
                red += Double(pixels[offset]) / 255
                green += Double(pixels[offset + 1]) / 255
                blue += Double(pixels[offset + 2]) / 255
                count += 1
            }
        }
        guard count > 0 else { return .black }
        return Color(red: red / count, green: green / count, blue: blue / count)
    }

    private static func rotateRowsBelowEdge(_ pixels: inout [UInt8], seed: Int) {
        let shift = abs(seed % gridSize)
        let mirror = seed & 1 == 1
        for row in 1..<gridSize {
            let values = (0..<gridSize).map { column -> [UInt8] in
                let sourceColumn = (mirror ? gridSize - 1 - column : column) + shift
                let wrappedColumn = sourceColumn % gridSize
                let start = (row * gridSize + wrappedColumn) * 4
                return Array(pixels[start..<(start + 4)])
            }
            for column in 0..<gridSize {
                let start = (row * gridSize + column) * 4
                pixels.replaceSubrange(start..<(start + 4), with: values[column])
            }
        }
    }

    private static func resample(_ source: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: textureSize * textureSize * 4)
        for y in 0..<textureSize {
            let fy = (Double(y) + 0.5) / Double(textureSize) * Double(gridSize) - 0.5
            let rawY0 = Int(floor(fy))
            let y0 = min(max(rawY0, 0), gridSize - 1)
            let y1 = min(y0 + 1, gridSize - 1)
            let wy = smoothstep(fy - Double(y0))
            for x in 0..<textureSize {
                let fx = (Double(x) + 0.5) / Double(textureSize) * Double(gridSize) - 0.5
                let rawX0 = Int(floor(fx))
                let x0 = min(max(rawX0, 0), gridSize - 1)
                let x1 = min(x0 + 1, gridSize - 1)
                let wx = smoothstep(fx - Double(x0))
                let target = (y * textureSize + x) * 4
                for channel in 0..<4 {
                    let top = interpolate(
                        Double(source[(y0 * gridSize + x0) * 4 + channel]),
                        Double(source[(y0 * gridSize + x1) * 4 + channel]),
                        wx
                    )
                    let bottom = interpolate(
                        Double(source[(y1 * gridSize + x0) * 4 + channel]),
                        Double(source[(y1 * gridSize + x1) * 4 + channel]),
                        wx
                    )
                    output[target + channel] = UInt8(
                        min(max(interpolate(top, bottom, wy).rounded(), 0), 255)
                    )
                }
            }
        }
        return output
    }

    private static func blur(_ source: [UInt8], horizontal: Bool) -> [UInt8] {
        var output = source
        for y in 0..<textureSize {
            for x in 0..<textureSize {
                let target = (y * textureSize + x) * 4
                for channel in 0..<4 {
                    var total = 0
                    var count = 0
                    for offset in -1...1 {
                        let sampleX = horizontal ? min(max(x + offset, 0), textureSize - 1) : x
                        let sampleY = horizontal ? y : min(max(y + offset, 0), textureSize - 1)
                        total += Int(source[(sampleY * textureSize + sampleX) * 4 + channel])
                        count += 1
                    }
                    output[target + channel] = UInt8(total / count)
                }
            }
        }
        return output
    }

    private static func makeImage(pixels: [UInt8], width: Int, height: Int) -> PlatformImage? {
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                        | CGBitmapInfo.byteOrder32Big.rawValue
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        return PlatformImage(cgImage: image)
    }

    private static func smoothstep(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }

    private static func interpolate(_ from: Double, _ to: Double, _ amount: Double) -> Double {
        from + (to - from) * amount
    }
}
#endif