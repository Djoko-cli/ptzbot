import AppKit

/// L'image « Vie privée activée » que le flux montre pendant la vie privée, à la place de la caméra (spec B3 § 17 et § 18) :
/// un œil barré et le texte, dans la langue de l'app, sur fond transparent.
@MainActor
enum PrivacyCard {
    /// La taille de l'image pour une vidéo de 1080 lignes ; elle suit la hauteur de la vidéo.
    static let size = CGSize(width: 720, height: 300)

    /// L'image en PNG.
    static func png(text: String, videoHeight: Int) -> Data? {
        let scale = CGFloat(videoHeight) / 1080
        // Des dimensions paires : la couleur de la vidéo est codée par blocs de deux pixels.
        let width = Int((size.width * scale / 2).rounded()) * 2
        let height = Int((size.height * scale / 2).rounded()) * 2
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        draw(text, in: context.cgContext, scale: scale)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }

    private static func draw(_ text: String, in context: CGContext, scale: CGFloat) {
        context.scaleBy(x: scale, y: scale)
        let color = NSColor(white: 0.92, alpha: 1)
        let configuration = NSImage.SymbolConfiguration(pointSize: 96, weight: .regular).applying(.init(paletteColors: [color]))
        if let icon = NSImage(systemSymbolName: "eye.slash.fill", accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
            icon.draw(in: CGRect(x: (size.width - icon.size.width) / 2, y: 140, width: icon.size.width, height: icon.size.height))
        }
        let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 54, weight: .semibold), .foregroundColor: color])
        line.draw(at: CGPoint(x: (size.width - line.size().width) / 2, y: 40))
    }
}

extension Labels {
    /// Le texte du flux vidéo pendant la vie privée.
    public static var privacyCard: String { Localization.text("Vie privée activée") }
}
