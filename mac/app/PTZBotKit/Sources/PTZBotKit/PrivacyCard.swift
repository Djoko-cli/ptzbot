import AppKit

/// L'image « Vie privée activée » du flux vidéo (spec B3 § 17). En vie privée, la caméra rend une image noire, que rien ne
/// distingue d'une panne : l'ffmpeg de capture pose cette image au centre, et relit son fichier dix fois par seconde. PTZBot
/// y met l'œil barré et le texte, ou une image transparente de même taille, d'après l'état que ptzd publie.
@MainActor
public final class PrivacyCard {
    public nonisolated static let fileName = "vie-privee.png"
    /// La taille de l'image pour une vidéo de 1080 lignes ; elle suit la hauteur de la vidéo.
    static let size = CGSize(width: 720, height: 300)

    private let url: URL
    private(set) var isShown = false
    /// La hauteur de la vidéo du dernier lancement ; ffmpeg n'accepte pas que l'image change de taille en route.
    private var videoHeight: Int?

    public init(url: URL) {
        self.url = url
    }

    /// Avant chaque lancement de go2rtc : écrit l'image à la taille de la vidéo et rend son chemin. nil si elle ne peut pas
    /// être écrite : le flux part alors sans elle, ffmpeg refusant de démarrer sans son fichier.
    public func prepare(videoHeight: Int) -> String? {
        self.videoHeight = videoHeight
        return write() ? url.path : nil
    }

    /// La vie privée est activée, ou ne l'est plus.
    public func show(_ active: Bool) {
        guard active != isShown else { return }
        isShown = active
        write()
    }

    /// La langue de l'app a changé.
    public func languageChanged() {
        guard isShown else { return }
        write()
    }

    @discardableResult
    private func write() -> Bool {
        // Pas encore de lancement : `prepare` écrira l'état retenu.
        guard let videoHeight, let data = Self.png(text: isShown ? Labels.privacyCard : nil, videoHeight: videoHeight) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Atomique : ffmpeg ne lit jamais une image à moitié écrite.
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// L'image, en pixels ; sans texte, entièrement transparente.
    static func png(text: String?, videoHeight: Int) -> Data? {
        let scale = CGFloat(videoHeight) / 1080
        // Des dimensions paires : la couleur de la vidéo est codée par blocs de deux pixels.
        let width = Int((size.width * scale / 2).rounded()) * 2
        let height = Int((size.height * scale / 2).rounded()) * 2
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        if let text {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            draw(text, in: context.cgContext, scale: scale)
            NSGraphicsContext.restoreGraphicsState()
        }
        return bitmap.representation(using: .png, properties: [:])
    }

    private static func draw(_ text: String, in context: CGContext, scale: CGFloat) {
        context.scaleBy(x: scale, y: scale)
        // Lisible aussi sur une image claire, quand la caméra n'a pu que détourner l'objectif.
        context.setShadow(offset: .zero, blur: 12 * scale, color: NSColor.black.withAlphaComponent(0.8).cgColor)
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
    /// Le texte posé sur le flux vidéo en vie privée.
    public static var privacyCard: String { Localization.text("Vie privée activée") }
}
