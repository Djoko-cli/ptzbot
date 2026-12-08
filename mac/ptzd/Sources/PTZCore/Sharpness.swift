/// Point de l'image touché pour la mise au point : 0…1, origine en haut à gauche.
public struct FocusPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        // Un NaN ou un infini (jamais produit par le protocole, mais l'API est publique) retombe au centre.
        self.x = x.isFinite ? min(max(x, 0), 1) : 0.5
        self.y = y.isFinite ? min(max(y, 0), 1) : 0.5
    }
}

/// Netteté d'une zone de l'image : fonctions pures, sans état ni isolation (appelées depuis les fils du décodeur).
public enum Sharpness {
    /// Carré de pixels dans l'image.
    public struct Zone: Equatable, Sendable {
        public var x: Int
        public var y: Int
        public var size: Int
    }

    /// Largeur de l'image à laquelle la zone est réduite avant la mesure : les chiffres restent comparables d'une
    /// résolution à l'autre, et à ceux de l'essai.
    static let referenceWidth = 640

    /// Carré de 10 % de la largeur, centré sur le point, décalé pour rester dans l'image (jamais rogné : une zone
    /// rognée changerait la netteté mesurée).
    public static func zone(center: FocusPoint, frameWidth: Int, frameHeight: Int) -> Zone {
        let size = max(1, min(Int((Double(frameWidth) * 0.1).rounded()), frameWidth, frameHeight))
        let x = Int((center.x * Double(frameWidth) - Double(size) / 2).rounded())
        let y = Int((center.y * Double(frameHeight) - Double(size) / 2).rounded())
        return Zone(
            x: min(max(x, 0), frameWidth - size),
            y: min(max(y, 0), frameHeight - size),
            size: size
        )
    }

    /// Réduit la zone par moyenne de blocs à l'échelle 640 × 360, puis rend la variance du laplacien à 4 voisins
    /// (`4·p − gauche − droite − haut − bas`) sur les points intérieurs. 0 si la zone est trop petite ou sort de l'image.
    public static func measure(
        luma: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int, zone: Zone
    ) -> Double {
        let factor = max(1, Int((Double(width) / Double(referenceWidth)).rounded()))
        let side = zone.size / factor
        guard side >= 3, zone.x >= 0, zone.y >= 0, zone.x + side * factor <= width, zone.y + side * factor <= height,
              let base = luma.baseAddress, luma.count >= (zone.y + side * factor - 1) * bytesPerRow + zone.x + side * factor
        else { return 0 }
        let pixels = base.assumingMemoryBound(to: UInt8.self)

        var reduced = [Double](repeating: 0, count: side * side)
        let area = Double(factor * factor)
        for by in 0..<side {
            for bx in 0..<side {
                var sum = 0
                for dy in 0..<factor {
                    let row = (zone.y + by * factor + dy) * bytesPerRow + zone.x + bx * factor
                    for dx in 0..<factor {
                        sum += Int(pixels[row + dx])
                    }
                }
                reduced[by * side + bx] = Double(sum) / area
            }
        }

        var sum = 0.0
        var sumOfSquares = 0.0
        let count = Double((side - 2) * (side - 2))
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let i = y * side + x
                let laplacian = 4 * reduced[i] - reduced[i - 1] - reduced[i + 1] - reduced[i - side] - reduced[i + side]
                sum += laplacian
                sumOfSquares += laplacian * laplacian
            }
        }
        let mean = sum / count
        return max(0, sumOfSquares / count - mean * mean)
    }
}
