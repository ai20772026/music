import Testing
@testable import CodaCore

@Suite struct NowPlayingArtworkMeshTests {
    @Test func textureIs32SquaredAndOpaque() throws {
        let mesh = try #require(
            NowPlayingArtworkMeshBuilder.makeMesh(rgba: solidColor(width: 8, height: 8, red: 80, green: 30, blue: 20),
                                                  width: 8, height: 8)
        )

        #expect(mesh.image.width == 32)
        #expect(mesh.image.height == 32)
        #expect(mesh.pixels.count == 32 * 32 * 4)
        #expect(stride(from: 3, to: mesh.pixels.count, by: 4).allSatisfy { mesh.pixels[$0] == 255 })
    }

    @Test func bottomEdgeOfArtworkBecomesTheMeshSeam() throws {
        let width = 12
        let height = 12
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                if y < height / 2 {
                    pixels[offset] = 220
                    pixels[offset + 1] = 20
                    pixels[offset + 2] = 20
                } else {
                    pixels[offset] = 20
                    pixels[offset + 1] = 40
                    pixels[offset + 2] = 220
                }
            }
        }

        let mesh = try #require(NowPlayingArtworkMeshBuilder.makeMesh(rgba: pixels, width: width, height: height))
        let top = 0
        let bottom = (31 * 32) * 4
        #expect(mesh.pixels[top + 2] > mesh.pixels[top])
        #expect(mesh.pixels[bottom] > mesh.pixels[bottom + 2])
    }

    @Test func videoFramesWithNoDecodedPictureAreRejected() {
        let darkFrame = solidColor(width: 128, height: 128, red: 4, green: 4, blue: 4)
        let pictureFrame = solidColor(width: 128, height: 128, red: 40, green: 40, blue: 40)

        #expect(NowPlayingArtworkMeshBuilder.isLikelyBlackFrame(rgba: darkFrame, width: 128, height: 128))
        #expect(!NowPlayingArtworkMeshBuilder.isLikelyBlackFrame(rgba: pictureFrame, width: 128, height: 128))
    }

    @Test func meshArrangementIsStableForTheSameArtwork() throws {
        let pixels = solidColor(width: 24, height: 24, red: 220, green: 40, blue: 90)
        let first = try #require(NowPlayingArtworkMeshBuilder.makeMesh(rgba: pixels, width: 24, height: 24, seed: 42))
        let second = try #require(NowPlayingArtworkMeshBuilder.makeMesh(rgba: pixels, width: 24, height: 24, seed: 42))

        #expect(first.pixels == second.pixels)
    }

    private func solidColor(width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            pixels[offset] = red
            pixels[offset + 1] = green
            pixels[offset + 2] = blue
        }
        return pixels
    }
}
