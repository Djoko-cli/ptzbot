import Foundation

/// L'heure locale en tête de chaque ligne de `ptzd.log` (spec caméra coincée § 6) : `2026-12-07 00:30:51`. Sans elle, une
/// panne ne se recoupe avec rien (heure de la veille du Mac, d'un appel, d'un geste de Djoko).
public enum LogTimestamp {
    /// Le format, à la seconde, dans le fuseau du Mac (`localtime_r`, sûr depuis tous les fils).
    public static func format(_ date: Date) -> String {
        var seconds = time_t(date.timeIntervalSince1970.rounded(.down))
        var parts = tm()
        localtime_r(&seconds, &parts)
        var buffer = [CChar](repeating: 0, count: 32)
        let length = strftime(&buffer, buffer.count, "%Y-%m-%d %H:%M:%S", &parts)
        return String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Une ligne du journal : l'heure, une espace, puis le texte.
    public static func line(_ text: String, at date: Date = Date()) -> String {
        format(date) + " " + text
    }
}
