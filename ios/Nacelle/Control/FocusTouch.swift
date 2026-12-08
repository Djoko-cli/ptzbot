import CoreGraphics
import Foundation
import NacelleProtocol
import Observation
import os

/// Le carré jaune de la mise au point au toucher (spec mise au point § 4) : ce qu'il montre, d'après l'appui sur la vidéo,
/// l'état `focus` publié par ptzd et ses refus. Sans vue ni réseau : la vue dessine `square`, le modèle de l'app lui passe
/// les faits.
///
/// ptzd publie `searching` dès qu'il accepte un appui, puis `locked` ou un échec (`unavailable(noDetail | videoStopped)`).
/// Un état reçu après l'appui ne termine donc le carré qu'une fois `searching` vu ; avant, c'est l'état d'avant l'appui
/// (un ancien verrou, un ancien échec). Un appui pendant une recherche n'en publie pas de nouvelle (l'état ne change pas) :
/// la recherche compte alors comme déjà vue.
@MainActor
@Observable
final class FocusTouch {
    enum Phase: Equatable, Sendable {
        /// L'appui est parti ; ptzd n'a pas encore dit « recherche ».
        case pending
        /// ptzd cherche le réglage net.
        case searching
        /// Mise au point trouvée et verrouillée : le carré se fige, puis disparaît.
        case locked
        /// Échec : le carré clignote deux fois, puis disparaît.
        case failed
    }

    struct Square: Equatable, Sendable {
        /// Numéro de l'appui : un nouveau carré rejoue son apparition.
        let id: Int
        /// Le point de l'image entière, 0…1, origine en haut à gauche.
        let point: CGPoint
        var phase: Phase
    }

    /// Le carré affiché, ou nil.
    private(set) var square: Square?

    /// Sans « recherche » de ptzd 3 s après l'appui (message perdu, connexion coupée), le carré disparaît sans bruit.
    static let startTimeout: TimeInterval = 3
    /// Une recherche dure 2 à 3 s chez ptzd, qui abandonne après 3 s sans image : au-delà de 10 s, le carré disparaît.
    static let searchTimeout: TimeInterval = 10
    /// Le carré figé s'estompe 2 s après le verrou (spec § 4.3).
    static let lockedDuration: TimeInterval = 2
    /// Deux clignotements, puis le carré disparaît (spec § 4.6).
    static let failedDuration: TimeInterval = 0.6

    @ObservationIgnored private let scheduler: any Scheduler
    /// La minuterie du carré en cours : une seule à la fois (attente, recherche, estompe ou clignotement).
    @ObservationIgnored private var timer: (any Cancellable)?
    @ObservationIgnored private var lastID = 0
    private static let logger = Logger(subsystem: "io.github.djoko-cli.nacelle", category: "focus")

    init(scheduler: any Scheduler) {
        self.scheduler = scheduler
    }

    /// Un appui long sur l'image, au point `point` de l'image entière ; `current` : l'état publié au moment de l'appui.
    func tapped(at point: CGPoint, current: FocusState?) {
        lastID += 1
        // ptzd cherchait déjà : il ne republiera pas « recherche » pour ce nouvel appui.
        let phase: Phase = current == .searching ? .searching : .pending
        square = Square(id: lastID, point: point, phase: phase)
        Self.logger.info("Appui \(self.lastID, privacy: .public) en (\(Self.rounded(point.x), privacy: .public) ; \(Self.rounded(point.y), privacy: .public)), \(phase == .searching ? "recherche déjà en cours" : "en attente", privacy: .public)")
        arm(phase == .searching ? Self.searchTimeout : Self.startTimeout, reason: phase == .searching ? "recherche trop longue" : "pas de recherche de ptzd")
    }

    /// L'état `focus` publié par ptzd a changé (nil : état perdu, connexion coupée).
    func stateChanged(_ focus: FocusState?) {
        guard let square else { return }
        switch focus {
        case nil, .unavailable(.privacy), .unavailable(.noCamera):
            // Plus rien à viser : le carré s'en va sans clignoter, à toute étape.
            remove(focus == nil ? "état perdu" : "mise au point indisponible")
            return
        default:
            break
        }
        switch (square.phase, focus) {
        case (.pending, .searching?):
            set(.searching)
            arm(Self.searchTimeout, reason: "recherche trop longue")
        case (.searching, .locked?):
            set(.locked)
            arm(Self.lockedDuration, reason: "verrou affiché")
        case (.searching, .unavailable?):
            // `noDetail`, `videoStopped`, ou une raison d'un ptzd plus récent : un échec de la recherche.
            set(.failed)
            arm(Self.failedDuration, reason: "échec affiché")
        case (.searching, .auto?), (.searching, .manual?):
            // Un autre ordre a pris la main (autofocus, réglette), ou la caméra a refusé la recherche.
            remove("recherche interrompue")
        default:
            // Avant « recherche » : l'état d'avant l'appui. Après le verrou ou l'échec : le carré s'en va de lui-même.
            break
        }
    }

    /// ptzd a refusé un ordre. Seul un carré en attente en dépend, et seulement pour les deux refus immédiats de `focusAt`
    /// (caméra absente, vie privée) : un échec de recherche se lit dans l'état publié, qui précède son erreur, et l'erreur
    /// d'un autre ordre (zoom, mouvement) ne dit rien de la recherche qui va commencer.
    func errorReceived(_ code: ErrorCode) {
        guard square?.phase == .pending, code == .privacyActive || code == .cameraAbsent else { return }
        remove("appui refusé (\(code.rawValue))")
    }

    /// Retire le carré (la réglette ou le retour à l'autofocus prennent la main).
    func clear() {
        guard square != nil else { return }
        remove("autre ordre de mise au point")
    }

    private func set(_ phase: Phase) {
        square?.phase = phase
        Self.logger.info("Appui \(self.lastID, privacy: .public) : \(String(describing: phase), privacy: .public)")
    }

    private func remove(_ reason: String) {
        timer?.cancel()
        timer = nil
        square = nil
        Self.logger.info("Carré retiré : \(reason, privacy: .public)")
    }

    /// Une seule minuterie, liée au carré qui l'arme : un nouveau carré l'annule, et elle se tait si le carré a changé.
    private func arm(_ delay: TimeInterval, reason: String) {
        timer?.cancel()
        let id = lastID
        timer = scheduler.schedule(after: delay) { [weak self] in
            guard let self, self.square?.id == id else { return }
            self.remove(reason)
        }
    }

    private static func rounded(_ value: CGFloat) -> String {
        String(format: "%.2f", Double(value))
    }
}
