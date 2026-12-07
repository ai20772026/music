// SPDX-License-Identifier: GPL-3.0-only
// Port of BitChord's artwork mesh and seam-anchored player backdrop logic.
// See ThirdPartyNotices/BitChord.md.
import CoreFoundation
import CoreGraphics
import Foundation
import SwiftUI

final class NowPlayingArtworkMesh: NSObject, @unchecked Sendable {
    let pixels: [UInt8]
    let image: CGImage

    init(pixels: [UInt8], image: CGImage) {
        self.pixels = pixels
        self.image = image
    }
}

private struct ArtworkMeshPixels: Sendable {
    let bytes: [UInt8]
    let width: Int
    let height: Int
}

enum NowPlayingArtworkMeshBuilder {
    private static let gridSize = 6
    private static let textureSize = 32
    private static let sourceSize = 120
    private static let blurRadius = 1
    private static let blurPasses = 3
    private static let vibrance = 1.12
    private static let lightnessFloor = 0.045
    private static let blackFrameLuminance = 12
    private static let cache = NSCache<NSString, NowPlayingArtworkMesh>()

    static func make(
        from image: CGImage,
        cacheKey: String?,
        isVideoFrame: Bool
    ) async -> NowPlayingArtworkMesh? {
        if !isVideoFrame, let cacheKey,
           let cached = cache.object(forKey: cacheKey as NSString) {
            return cached
        }

        let targetSize = isVideoFrame ? 128 : sourceSize
        guard let source = rasterize(image, longestEdge: targetSize) else { return nil }
        if isVideoFrame && isLikelyBlackFrame(source) { return nil }

        let seed = stableSeed(for: cacheKey ?? "")
        let mesh = await Task.detached(priority: .utility) {
            Self.buildMesh(from: source, seed: seed)
        }.value

        if !isVideoFrame, let cacheKey, let mesh {
            cache.countLimit = 64
            cache.setObject(mesh, forKey: cacheKey as NSString)
        }
        return mesh
    }

    static func makeMesh(
        rgba: [UInt8],
        width: Int,
        height: Int,
        seed: UInt64 = 0
    ) -> NowPlayingArtworkMesh? {
        buildMesh(from: ArtworkMeshPixels(bytes: rgba, width: width, height: height), seed: seed)
    }

    static func isLikelyBlackFrame(rgba: [UInt8], width: Int, height: Int) -> Bool {
        isLikelyBlackFrame(ArtworkMeshPixels(bytes: rgba, width: width, height: height))
    }

    private static func rasterize(_ image: CGImage, longestEdge: Int) -> ArtworkMeshPixels? {
        guard image.width > 0, image.height > 0 else { return nil }
        let scale = min(1, Double(longestEdge) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }

        context.interpolationQuality = .medium
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ArtworkMeshPixels(bytes: bytes, width: width, height: height)
    }

    private static func isLikelyBlackFrame(_ source: ArtworkMeshPixels) -> Bool {
        guard source.width > 0, source.height > 0,
              source.bytes.count >= source.width * source.height * 4 else { return true }
        let stride = max(1, min(source.width, source.height) / 32)
        var luminance = 0
        var count = 0
        for y in Swift.stride(from: 0, to: source.height, by: stride) {
            for x in Swift.stride(from: 0, to: source.width, by: stride) {
                let offset = (y * source.width + x) * 4
                let red = Int(source.bytes[offset])
                let green = Int(source.bytes[offset + 1])
                let blue = Int(source.bytes[offset + 2])
                luminance += (red * 30 + green * 59 + blue * 11) / 100
                count += 1
            }
        }
        return count == 0 || luminance / count < blackFrameLuminance
    }

    private static func buildMesh(from source: ArtworkMeshPixels, seed: UInt64) -> NowPlayingArtworkMesh? {
        guard source.width > 0, source.height > 0,
              source.bytes.count >= source.width * source.height * 4 else { return nil }

        let columns = min(gridSize, source.width)
        let rows = min(gridSize, source.height)
        let rowStep = max(1, source.height / 128)
        let columnStep = max(1, source.width / 128)
        let cellCount = columns * rows
        var red = [UInt64](repeating: 0, count: cellCount)
        var green = [UInt64](repeating: 0, count: cellCount)
        var blue = [UInt64](repeating: 0, count: cellCount)
        var counts = [UInt32](repeating: 0, count: cellCount)

        for y in Swift.stride(from: 0, to: source.height, by: rowStep) {
            let row = ((source.height - 1 - y) * rows / source.height) * columns
            for x in Swift.stride(from: 0, to: source.width, by: columnStep) {
                let cell = row + x * columns / source.width
                let offset = (y * source.width + x) * 4
                red[cell] += UInt64(source.bytes[offset])
                green[cell] += UInt64(source.bytes[offset + 1])
                blue[cell] += UInt64(source.bytes[offset + 2])
                counts[cell] += 1
            }
        }

        var grid = [UInt8](repeating: 255, count: cellCount * 4)
        for cell in 0..<cellCount {
            let count = max(1, Int(counts[cell]))
            let lifted = lift(
                red: Int(red[cell] / UInt64(count)),
                green: Int(green[cell] / UInt64(count)),
                blue: Int(blue[cell] / UInt64(count))
            )
            let offset = cell * 4
            grid[offset] = lifted.red
            grid[offset + 1] = lifted.green
            grid[offset + 2] = lifted.blue
        }

        var texture = rotateBelowSeam(grid, columns: columns, rows: rows, seed: seed)
        texture = resample(texture, columns: columns, rows: rows, size: textureSize)
        let rowBytes = textureSize * 4
        var scratch = [UInt8](repeating: 0, count: texture.count)
        for _ in 0..<blurPasses {
            boxBlur(texture, into: &scratch, width: textureSize, height: textureSize,
                    radius: blurRadius, horizontal: true)
            boxBlur(scratch, into: &texture, width: textureSize, height: textureSize,
                    radius: blurRadius, horizontal: false)
        }

        let data = Data(texture)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                width: textureSize,
                height: textureSize,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: rowBytes,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        return NowPlayingArtworkMesh(pixels: texture, image: image)
    }

    private static func rotateBelowSeam(
        _ source: [UInt8],
        columns: Int,
        rows: Int,
        seed: UInt64
    ) -> [UInt8] {
        guard rows > 1 else { return source }
        let mirror = seed & 1 == 1
        let shift = Int((seed >> 1) % UInt64(columns))
        var result = source
        for row in 1..<rows {
            for x in 0..<columns {
                let sourceX = mirror ? columns - 1 - x : x
                let sourceCell = row * columns + (sourceX + shift) % columns
                let destinationCell = row * columns + x
                for channel in 0..<4 {
                    result[destinationCell * 4 + channel] = source[sourceCell * 4 + channel]
                }
            }
        }
        return result
    }

    private static func resample(
        _ source: [UInt8],
        columns: Int,
        rows: Int,
        size: Int
    ) -> [UInt8] {
        var result = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            let fy = (Double(y) + 0.5) / Double(size) * Double(rows) - 0.5
            let y0 = min(rows - 1, max(0, Int(floor(fy))))
            let y1 = min(rows - 1, y0 + 1)
            let wy = smoothstep(fy - Double(y0))
            for x in 0..<size {
                let fx = (Double(x) + 0.5) / Double(size) * Double(columns) - 0.5
                let x0 = min(columns - 1, max(0, Int(floor(fx))))
                let x1 = min(columns - 1, x0 + 1)
                let wx = smoothstep(fx - Double(x0))
                let topLeft = (y0 * columns + x0) * 4
                let topRight = (y0 * columns + x1) * 4
                let bottomLeft = (y1 * columns + x0) * 4
                let bottomRight = (y1 * columns + x1) * 4
                let destination = (y * size + x) * 4
                for channel in 0..<4 {
                    let top = lerp(source[topLeft + channel], source[topRight + channel], wx)
                    let bottom = lerp(source[bottomLeft + channel], source[bottomRight + channel], wx)
                    result[destination + channel] = lerp(top, bottom, wy)
                }
            }
        }
        return result
    }

    private static func smoothstep(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return x * x * (3 - 2 * x)
    }

    private static func lerp(_ from: UInt8, _ to: UInt8, _ amount: Double) -> UInt8 {
        UInt8(min(255, max(0, Int((Double(from) + (Double(to) - Double(from)) * amount).rounded()))))
    }

    private static func boxBlur(
        _ source: [UInt8],
        into destination: inout [UInt8],
        width: Int,
        height: Int,
        radius: Int,
        horizontal: Bool
    ) {
        let major = horizontal ? width : height
        let minor = horizontal ? height : width
        let window = radius * 2 + 1
        for fixed in 0..<minor {
            var sums = [Int](repeating: 0, count: 4)
            func pixel(_ position: Int, _ channel: Int) -> Int {
                let clamped = min(major - 1, max(0, position))
                let index = horizontal
                    ? (fixed * width + clamped) * 4 + channel
                    : (clamped * width + fixed) * 4 + channel
                return Int(source[index])
            }
            for channel in 0..<4 {
                for offset in -radius...radius {
                    sums[channel] += pixel(offset, channel)
                }
            }
            for moving in 0..<major {
                let index = horizontal
                    ? (fixed * width + moving) * 4
                    : (moving * width + fixed) * 4
                for channel in 0..<4 {
                    destination[index + channel] = UInt8((sums[channel] + window / 2) / window)
                    sums[channel] += pixel(moving + radius + 1, channel) - pixel(moving - radius, channel)
                }
            }
        }
    }

    private static func lift(red: Int, green: Int, blue: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
        let r = Double(red) / 255
        let g = Double(green) / 255
        let b = Double(blue) / 255
        let maximum = max(r, max(g, b))
        let minimum = min(r, min(g, b))
        let delta = maximum - minimum
        var hue = 0.0
        var saturation = 0.0
        let lightness = (maximum + minimum) / 2
        if delta > 0 {
            saturation = delta / (1 - abs(2 * lightness - 1))
            if maximum == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maximum == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        saturation = min(1, saturation * vibrance)
        let liftedLightness = max(lightness, lightnessFloor)
        let chroma = (1 - abs(2 * liftedLightness - 1)) * saturation
        let section = hue * 6
        let secondary = chroma * (1 - abs(section.truncatingRemainder(dividingBy: 2) - 1))
        let rgb: (Double, Double, Double)
        switch section {
        case 0..<1: rgb = (chroma, secondary, 0)
        case 1..<2: rgb = (secondary, chroma, 0)
        case 2..<3: rgb = (0, chroma, secondary)
        case 3..<4: rgb = (0, secondary, chroma)
        case 4..<5: rgb = (secondary, 0, chroma)
        default: rgb = (chroma, 0, secondary)
        }
        let match = liftedLightness - chroma / 2
        return (
            UInt8(min(255, max(0, Int(((rgb.0 + match) * 255).rounded())))),
            UInt8(min(255, max(0, Int(((rgb.1 + match) * 255).rounded())))),
            UInt8(min(255, max(0, Int(((rgb.2 + match) * 255).rounded()))))
        )
    }

    private static func stableSeed(for key: String) -> UInt64 {
        key.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { partial, byte in
            (partial ^ UInt64(byte)) &* 1_099_511_628_211
        }
    }
}

private struct ArtworkMeshInputID: Equatable {
    let artworkKey: String?
    let frameRevision: Int
    let hasArtwork: Bool
    let hasVideoFrame: Bool
}

struct NowPlayingArtworkMeshBackdrop: View {
    let artwork: PlatformImage?
    let artworkKey: String?
    let videoFrame: CGImage?
    let frameRevision: Int
    let seamY: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mesh: NowPlayingArtworkMesh?
    @State private var outgoingMesh: NowPlayingArtworkMesh?
    @State private var blend = 1.0
    @State private var transitionGeneration = 0

    private var inputID: ArtworkMeshInputID {
        ArtworkMeshInputID(
            artworkKey: artworkKey,
            frameRevision: frameRevision,
            hasArtwork: artwork != nil,
            hasVideoFrame: videoFrame != nil
        )
    }

    var body: some View {
        ZStack {
            Color(red: 18.0 / 255.0, green: 18.0 / 255.0, blue: 18.0 / 255.0)
            Canvas { context, size in
                if let outgoingMesh {
                    draw(outgoingMesh, context: context, size: size, alpha: 1 - blend)
                }
                if let mesh {
                    draw(mesh, context: context, size: size, alpha: outgoingMesh == nil ? 1 : blend)
                }
            }
            LinearGradient(
                colors: [.black.opacity(0.06), .black.opacity(0.30)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .task(id: inputID) {
            let frame = videoFrame
            let source = frame ?? artwork?.cgImageRef
            guard let source else {
                if frame == nil { transition(to: nil) }
                return
            }
            let result = await NowPlayingArtworkMeshBuilder.make(
                from: source,
                cacheKey: artworkKey,
                isVideoFrame: frame != nil
            )
            guard !Task.isCancelled else { return }
            if frame != nil, result == nil { return }
            transition(to: result)
        }
        .onChange(of: reduceMotion) { reduced in
            if reduced {
                transitionGeneration += 1
                outgoingMesh = nil
                blend = 1
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func transition(to next: NowPlayingArtworkMesh?) {
        guard !reduceMotion, mesh != nil else {
            transitionGeneration += 1
            outgoingMesh = nil
            mesh = next
            blend = 1
            return
        }

        transitionGeneration += 1
        let generation = transitionGeneration
        outgoingMesh = mesh
        mesh = next
        blend = 0
        withAnimation(.easeInOut(duration: 0.9)) {
            blend = 1
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard generation == transitionGeneration else { return }
            outgoingMesh = nil
        }
    }

    private func draw(
        _ mesh: NowPlayingArtworkMesh,
        context: GraphicsContext,
        size: CGSize,
        alpha: Double
    ) {
        guard alpha > 0.001 else { return }
        var layer = context
        layer.opacity = alpha
        let image = Image(decorative: mesh.image, scale: 1).interpolation(.low)
        let seam = min(size.height, max(0, seamY))

        if seam > 0.5 {
            let topEdge = CGRect(x: 0, y: 0,
                                 width: CGFloat(mesh.image.width), height: 1)
            if let edgeImage = mesh.image.cropping(to: topEdge) {
                let edge = Image(decorative: edgeImage, scale: 1).interpolation(.low)
                layer.draw(edge, in: CGRect(x: 0, y: 0, width: size.width, height: seam))
            }
        }
        layer.draw(
            image,
            in: CGRect(x: 0, y: seam, width: size.width, height: max(0, size.height - seam))
        )
    }
}
