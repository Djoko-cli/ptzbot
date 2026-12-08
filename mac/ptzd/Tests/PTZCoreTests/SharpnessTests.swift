import Testing
@testable import PTZCore

@Suite("Netteté d'une zone")
struct SharpnessTests {
    /// Image de luminance, `bytesPerRow` octets par ligne (le surplus est du rembourrage).
    private struct Image {
        var width: Int
        var height: Int
        var bytesPerRow: Int
        var pixels: [UInt8]

        init(width: Int, height: Int, bytesPerRow: Int? = nil, _ value: (Int, Int) -> UInt8) {
            self.width = width
            self.height = height
            self.bytesPerRow = bytesPerRow ?? width
            pixels = [UInt8](repeating: 77, count: self.bytesPerRow * height)
            for y in 0..<height {
                for x in 0..<width {
                    pixels[y * self.bytesPerRow + x] = value(x, y)
                }
            }
        }

        func measure(_ zone: Sharpness.Zone) -> Double {
            pixels.withUnsafeBytes {
                Sharpness.measure(luma: $0, width: width, height: height, bytesPerRow: bytesPerRow, zone: zone)
            }
        }
    }

    private static func checker(_ x: Int, _ y: Int) -> UInt8 {
        (x + y) % 2 == 0 ? 200 : 40
    }

    /// Damier de 640 × 360, flou ou non (moyenne 3 × 3 sur le damier net).
    private static func checkerImage(blurred: Bool) -> Image {
        Image(width: 640, height: 360) { x, y in
            guard blurred else { return checker(x, y) }
            var sum = 0
            for dy in -1...1 {
                for dx in -1...1 {
                    sum += Int(checker(x + dx, y + dy))
                }
            }
            return UInt8(sum / 9)
        }
    }

    private static let center = FocusPoint(x: 0.5, y: 0.5)

    @Test("Un damier net est plus net qu'un damier flou, lui-même plus net qu'une surface unie (≈ 0)")
    func sharpBlurFlat() {
        let zone = Sharpness.zone(center: Self.center, frameWidth: 640, frameHeight: 360)
        let sharp = Self.checkerImage(blurred: false).measure(zone)
        let blurred = Self.checkerImage(blurred: true).measure(zone)
        let flat = Image(width: 640, height: 360) { _, _ in 120 }.measure(zone)
        #expect(sharp > blurred)
        #expect(blurred > flat)
        #expect(flat < 0.001)
        #expect(sharp > 1000)
    }

    @Test("Une zone au bord est décalée, jamais rognée, et garde la même taille", arguments: [
        (0.0, 0.0), (1.0, 1.0), (0.0, 1.0), (1.0, 0.0), (0.01, 0.5),
    ])
    func zoneAtEdge(x: Double, y: Double) {
        let middle = Sharpness.zone(center: Self.center, frameWidth: 1920, frameHeight: 1080)
        let zone = Sharpness.zone(center: FocusPoint(x: x, y: y), frameWidth: 1920, frameHeight: 1080)
        #expect(middle.size == 192)
        #expect(zone.size == middle.size)
        #expect(zone.x >= 0 && zone.y >= 0)
        #expect(zone.x + zone.size <= 1920 && zone.y + zone.size <= 1080)
    }

    @Test("Une zone au centre est centrée sur le point")
    func zoneCentered() {
        let zone = Sharpness.zone(center: Self.center, frameWidth: 1920, frameHeight: 1080)
        #expect(zone == Sharpness.Zone(x: 864, y: 444, size: 192))
    }

    @Test("Une image 1920 × 1080 et sa réduction exacte en 640 × 360 donnent la même mesure à 1 % près")
    func scaleInvariant() {
        // Chaque bloc de 3 × 3 de la grande image répète un point de la petite : la réduction par bloc la retrouve.
        let small = Image(width: 640, height: 360) { x, y in UInt8((x * 7 + y * 13 + (x * y) % 11 * 5) % 256) }
        let large = Image(width: 1920, height: 1080) { x, y in small.pixels[(y / 3) * 640 + x / 3] }
        let smallValue = small.measure(Sharpness.zone(center: Self.center, frameWidth: 640, frameHeight: 360))
        let largeValue = large.measure(Sharpness.zone(center: Self.center, frameWidth: 1920, frameHeight: 1080))
        #expect(smallValue > 0)
        #expect(abs(largeValue - smallValue) <= smallValue * 0.01)
    }

    @Test("Un bytesPerRow plus grand que width (rembourrage du décodeur) ne change pas la mesure")
    func paddedRows() {
        let plain = Image(width: 640, height: 360) { x, y in UInt8((x * 7 + y * 13) % 256) }
        let padded = Image(width: 640, height: 360, bytesPerRow: 704) { x, y in UInt8((x * 7 + y * 13) % 256) }
        let zone = Sharpness.zone(center: Self.center, frameWidth: 640, frameHeight: 360)
        #expect(plain.measure(zone) > 0)
        #expect(padded.measure(zone) == plain.measure(zone))
    }

    @Test("FocusPoint borne ses valeurs à 0…1")
    func pointClamped() {
        #expect(FocusPoint(x: -0.2, y: 1.5) == FocusPoint(x: 0, y: 1))
        #expect(FocusPoint(x: 0.3, y: 0.7) == FocusPoint(x: 0.3, y: 0.7))
    }

    @Test("FocusPoint remplace un NaN ou un infini par 0,5")
    func focusPointRejectsNonFinite() {
        #expect(FocusPoint(x: .nan, y: .nan) == FocusPoint(x: 0.5, y: 0.5))
        #expect(FocusPoint(x: .infinity, y: -.infinity) == FocusPoint(x: 0.5, y: 0.5))
        #expect(FocusPoint(x: 0.2, y: .nan) == FocusPoint(x: 0.2, y: 0.5))
    }
}
