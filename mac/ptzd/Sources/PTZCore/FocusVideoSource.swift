import Foundation

/// État du lecteur du flux local de go2rtc.
public enum FocusVideoStatus: Equatable, Sendable {
    case closed
    case opening
    /// Première image décodée `firstFrameDelay` secondes après l'ouverture.
    case streaming(firstFrameDelay: TimeInterval)
    /// Flux fini ou en erreur ; le lecteur réessaie seul tant qu'il est ouvert. Le texte va au journal (jamais d'URL).
    case interrupted(String)
}

/// Le lecteur du flux vidéo local, qui mesure la netteté d'une zone sur chaque image décodée.
@MainActor
public protocol FocusVideoSource: AnyObject {
    /// Point dont la zone est mesurée sur chaque image ; nil : décodage sans mesure.
    var point: FocusPoint? { get set }
    /// Une mesure : temps monotone d'arrivée de l'image décodée (même horloge que `DispatchScheduler.now`,
    /// `ProcessInfo.systemUptime`), netteté de la zone (`Sharpness.measure`).
    var onMeasure: ((TimeInterval, Double) -> Void)? { get set }
    var onStatus: ((FocusVideoStatus) -> Void)? { get set }
    var isOpen: Bool { get }
    func open()
    func close()
}
