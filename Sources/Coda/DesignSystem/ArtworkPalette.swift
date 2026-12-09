import CoreGraphics
import Foundation
import SwiftUI

/// Dominant-color extraction for artwork-driven backgrounds
/// (kaset's ColorExtractor approach: tiny bitmap, saturation-weighted averages).
struct ArtworkColors: Equatable {
    var primary: Color
    var secondary: Color
    var accentHex: String

    static let fallback = ArtworkColors(
        primary: Color(red: 0.16, green: 0.16, blue: 0.20),
        secondary: Color(red: 0.09, green: 0.09, blue: 0.12),
        accentHex: "EC4949"
    )
}

struct ArtworkBottomPalette: Equatable {
    let main: Color
    let edge: Color
    let gradientDirection: Double
    let edgeContrast: Double
    let highlightStrength: Double

    init(
        main: Color,
        edge: Color,
        gradientDirection: Double = 0,
        edgeContrast: Double = 0,
        highlightStrength: Double = 0
    ) {
        self.main = main
        self.edge = edge
        self.gradientDirection = min(1, max(-1, gradientDirection))
        self.edgeContrast = min(1, max(0, edgeContrast))
        self.highlightStrength = min(1, max(0, highlightStrength))
    }
}

enum ArtworkPalette {
    private static var cache: [String: ArtworkColors] = [:]

    static func flowingColors(fromHex hex: String) -> [Color] {
        let value = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else {
            return flowingColors(fromHex: ArtworkColors.fallback.accentHex)
        }

        let red = CGFloat((rgb >> 16) & 0xFF) / 255
        let green = CGFloat((rgb >> 8) & 0xFF) / 255
        let blue = CGFloat(rgb & 0xFF) / 255
        let maximum = max(red, max(green, blue))
        let minimum = min(red, min(green, blue))
        let delta = maximum - minimum
        var hue: CGFloat = 0
        if delta > 0 {
            if red == maximum {
                hue = (green - blue) / delta
            } else if green == maximum {
                hue = 2 + (blue - red) / delta
            } else {
                hue = 4 + (red - green) / delta
            }
            hue = (hue / 6).truncatingRemainder(dividingBy: 1)
            if hue < 0 { hue += 1 }
        }
        let saturation = min(max(delta == 0 ? 0.3 : delta / maximum, 0.3), 0.78)
        let brightness = min(max(maximum, 0.38), 0.78)
        return [
            Color(hue: hue, saturation: saturation * 0.82, brightness: min(0.82, brightness + 0.12)),
            Color(hue: (hue + 0.035).truncatingRemainder(dividingBy: 1),
                  saturation: saturation * 0.72, brightness: brightness * 0.72),
            Color(hue: (hue + 0.075).truncatingRemainder(dividingBy: 1),
                  saturation: min(0.9, saturation * 1.12), brightness: brightness * 0.42),
            Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1),
                  saturation: saturation * 0.76, brightness: min(0.78, brightness + 0.04)),
        ]
    }

    @MainActor
    static func extract(from image: PlatformImage, cacheKey: String) -> ArtworkColors {
        if let cached = cache[cacheKey] {
            return cached
        }
        let colors = compute(from: image)
        if cache.count > 200 { cache.removeAll() }
        cache[cacheKey] = colors
        return colors
    }

    private static func compute(from image: PlatformImage) -> ArtworkColors {
        guard let cgImage = image.cgImageRef else { return .fallback }
        let size = 10
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * size
        let bitsPerComponent = 8
        var rawData = [UInt8](repeating: 0, count: size * size * bytesPerPixel)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: &rawData,
            width: size,
            height: size,
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return .fallback }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var samples: [(h: CGFloat, s: CGFloat, b: CGFloat, weight: CGFloat)] = []
        for y in 0..<size {
            for x in 0..<size {
                let offset = (y * size + x) * bytesPerPixel
                let r = CGFloat(rawData[offset]) / 255.0
                let g = CGFloat(rawData[offset + 1]) / 255.0
                let b_val = CGFloat(rawData[offset + 2]) / 255.0
                let a = CGFloat(rawData[offset + 3]) / 255.0
                guard a > 0.1 else { continue }

                // Convert RGB to HSB
                let maxC = max(r, max(g, b_val))
                let minC = min(r, min(g, b_val))
                let delta = maxC - minC

                var h: CGFloat = 0
                let s: CGFloat = maxC == 0 ? 0 : delta / maxC
                let b: CGFloat = maxC

                if delta > 0.00001 {
                    if r == maxC {
                        h = (g - b_val) / delta
                    } else if g == maxC {
                        h = 2 + (b_val - r) / delta
                    } else {
                        h = 4 + (r - g) / delta
                    }
                    h /= 6.0
                    if h < 0 { h += 1.0 }
                }

                // Weight vivid mid-brightness pixels highest.
                let weight = s * (1 - abs(b - 0.55))
                samples.append((h, s, b, max(weight, 0.01)))
            }
        }
        guard !samples.isEmpty else { return .fallback }

        // Dominant hue = weighted circular mean.
        var sinSum: CGFloat = 0, cosSum: CGFloat = 0, weightSum: CGFloat = 0
        var satSum: CGFloat = 0, brightSum: CGFloat = 0
        for sample in samples {
            let angle = sample.h * 2 * .pi
            sinSum += sin(angle) * sample.weight
            cosSum += cos(angle) * sample.weight
            satSum += sample.s * sample.weight
            brightSum += sample.b * sample.weight
            weightSum += sample.weight
        }
        var hue = atan2(sinSum, cosSum) / (2 * .pi)
        if hue < 0 { hue += 1 }
        let saturation = min(satSum / weightSum * 1.15, 0.72)
        let brightness = brightSum / weightSum

        let primary = Color(hue: hue, saturation: saturation,
                            brightness: min(max(brightness, 0.32), 0.5))
        let secondary = Color(hue: (hue + 0.06).truncatingRemainder(dividingBy: 1),
                              saturation: min(saturation * 1.1, 0.8),
                              brightness: min(max(brightness * 0.5, 0.12), 0.26))
        let dominant = Self.dominantColor(
            in: samples,
            fallback: (hue: hue, saturation: saturation, brightness: brightness)
        )
        let accentHex = Self.hexColor(
            hue: dominant.hue,
            saturation: min(dominant.saturation * 1.15, 0.86),
            brightness: min(max(dominant.brightness, 0.45), 0.86)
        )
        return ArtworkColors(primary: primary, secondary: secondary, accentHex: accentHex)
    }

    private static func dominantColor(
        in samples: [(h: CGFloat, s: CGFloat, b: CGFloat, weight: CGFloat)],
        fallback: (hue: CGFloat, saturation: CGFloat, brightness: CGFloat)
    ) -> (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        let binCount = 36
        var counts = Array(repeating: 0, count: binCount)
        var hueSinSums = Array(repeating: CGFloat.zero, count: binCount)
        var hueCosSums = Array(repeating: CGFloat.zero, count: binCount)
        var saturationSums = Array(repeating: CGFloat.zero, count: binCount)
        var brightnessSums = Array(repeating: CGFloat.zero, count: binCount)

        for sample in samples where sample.s > 0.12 {
            let bin = min(binCount - 1, Int(sample.h * CGFloat(binCount)))
            let angle = sample.h * 2 * .pi
            counts[bin] += 1
            hueSinSums[bin] += sin(angle)
            hueCosSums[bin] += cos(angle)
            saturationSums[bin] += sample.s
            brightnessSums[bin] += sample.b
        }

        guard let dominantBin = counts.indices.max(by: { counts[$0] < counts[$1] }),
              counts[dominantBin] > 0 else { return fallback }
        let count = CGFloat(counts[dominantBin])
        var hue = atan2(hueSinSums[dominantBin], hueCosSums[dominantBin]) / (2 * .pi)
        if hue < 0 { hue += 1 }
        return (
            hue: hue,
            saturation: saturationSums[dominantBin] / count,
            brightness: brightnessSums[dominantBin] / count
        )
    }

    private static func hexColor(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> String {
        let chroma = brightness * saturation
        let sector = hue * 6
        let secondary = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let rgb: (CGFloat, CGFloat, CGFloat)
        switch sector {
        case 0..<1: rgb = (chroma, secondary, 0)
        case 1..<2: rgb = (secondary, chroma, 0)
        case 2..<3: rgb = (0, chroma, secondary)
        case 3..<4: rgb = (0, secondary, chroma)
        case 4..<5: rgb = (secondary, 0, chroma)
        default: rgb = (chroma, 0, secondary)
        }
        let offset = brightness - chroma
        return [rgb.0, rgb.1, rgb.2]
            .map { Int((($0 + offset) * 255).rounded()) }
            .map { String(format: "%02X", $0) }
            .joined()
    }
}
