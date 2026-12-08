import Foundation
import NacelleProtocol

/// Mise au point au toucher : recherche du réglage net sous le doigt, verrou, retour à l'autofocus (spec mise au point § 4
/// à § 6). La caméra n'est jamais laissée en mise au point figée : sans iPhone depuis 30 s, à l'arrêt de ptzd, au démarrage
/// et à l'entrée en vie privée, l'autofocus est remis.
@MainActor
public final class FocusController {
    /// Sans image après ce délai, la recherche échoue (`videoStopped`).
    public static let noFrameTimeout: TimeInterval = 3
    /// Sans iPhone ni recherche, le lecteur reste ouvert ce délai, puis l'autofocus est remis et le lecteur fermé.
    public static let idleDelay: TimeInterval = 30
    /// Hors autofocus, la caméra est relue à cet intervalle : elle a pu reprendre l'autofocus d'elle-même.
    public static let rereadInterval: TimeInterval = 10

    /// Une recherche en cours : une seule à la fois, la dernière demande gagne.
    @MainActor
    private final class Search {
        let client: ClientID
        let point: FocusPoint
        var sweep: FocusSweep?
        var noFrames: (any Cancellable)?
        /// Mesures reçues, pour la ligne de journal d'une recherche interrompue.
        var measures = 0

        init(client: ClientID, point: FocusPoint) {
            self.client = client
            self.point = point
        }
    }

    /// L'état publié, de 0 à 1 (réglage / 100).
    public private(set) var state: FocusState
    /// Appelé quand `state` change.
    public var onChange: (() -> Void)?
    /// Un échec à montrer au client qui a demandé la recherche.
    public var onClientError: ((ClientID, ErrorCode, String) -> Void)?
    /// Un ordre de mise au point peut partir : la caméra n'est ni en vie privée, ni peut-être en mode natif (un seul pilote).
    public var canOrder: () -> Bool = { true }

    private let camera: any CameraDevice
    private let scheduler: any Scheduler
    private let video: any FocusVideoSource
    private let log: LogSink
    private var remoteClients = 0
    private var search: Search?
    private var idleTimer: (any Cancellable)?
    private var rereadTimer: (any Cancellable)?
    /// ptzd veut la caméra en autofocus et la caméra ne l'a pas encore confirmé par un ordre parti sans erreur : au
    /// démarrage (même caméra absente), après un ordre refusé, à l'entrée en vie privée. Faux dès que l'ordre part, ou que
    /// ptzd pose un verrou ou un réglage manuel. Tant qu'il est vrai, la relecture renvoie l'ordre à une caméra lue en manuel.
    private var wantsAuto = false

    public init(camera: any CameraDevice, scheduler: any Scheduler, video: any FocusVideoSource, log: @escaping LogSink) {
        self.camera = camera
        self.scheduler = scheduler
        self.video = video
        self.log = log
        state = camera.isPresent ? .auto : .unavailable(.noCamera)
        video.onMeasure = { [weak self] time, sharpness in self?.measured(time: time, sharpness: sharpness) }
    }

    // MARK: - Demandes des clients

    /// Un appui sur l'image : recherche du réglage net au point touché. Rend l'erreur à renvoyer tout de suite, ou nil ; un
    /// échec plus tardif passe par `onClientError`.
    public func focusAt(x: Double, y: Double, from client: ClientID) -> (code: ErrorCode, message: String)? {
        if let refusal = refusal() {
            return refusal
        }
        cancelSearch()
        idleTimer?.cancel()
        idleTimer = nil
        let search = Search(client: client, point: FocusPoint(x: x, y: y))
        self.search = search
        setState(.searching)
        video.point = search.point
        search.noFrames = scheduler.schedule(after: Self.noFrameTimeout) { [weak self, weak search] in
            guard let self, let search, self.search === search else { return }
            self.fail(search, .videoStopped, measures: 0)
        }
        // Le balayage part toujours à la première mesure reçue après l'appel : un lecteur « ouvert » peut être muet (flux
        // interrompu, réessai en cours), et la caméra ne doit pas balayer à vide.
        video.open()
        return nil
    }

    public func focusManual(_ value: Double, from client: ClientID) -> (code: ErrorCode, message: String)? {
        if let refusal = refusal() {
            return refusal
        }
        cancelSearch()
        let setting = Int((min(max(value, 0), 1) * 100).rounded())
        do {
            try camera.setFocusAuto(false)
            try camera.setFocus(setting)
        } catch {
            return failed(error)
        }
        wantsAuto = false
        setState(.manual(Double(setting) / 100))
        armIdleTimerIfNeeded()
        return nil
    }

    public func focusAuto() -> (code: ErrorCode, message: String)? {
        if let refusal = refusal() {
            return refusal
        }
        cancelSearch()
        wantsAuto = true
        do {
            try camera.setFocusAuto(true)
        } catch {
            return failed(error)
        }
        wantsAuto = false
        setState(.auto)
        armIdleTimerIfNeeded()
        return nil
    }

    // MARK: - Événements de ptzd

    /// ptzd démarre : la caméra est rendue à son autofocus, que la session précédente ait pu laisser figé.
    public func start() {
        // Armé même caméra absente : au premier branchement, une caméra restée en manuel est rendue à l'autofocus.
        wantsAuto = true
        guard camera.isPresent else {
            setState(.unavailable(.noCamera))
            return
        }
        guard canOrder() else {
            setState(.unavailable(.privacy))
            return
        }
        if restoreAuto() {
            setState(.auto)
        } else {
            followCamera()
        }
    }

    /// ptzd s'arrête : plus aucune minuterie, lecteur fermé, autofocus remis.
    public func shutdown() {
        cancelSearch()
        idleTimer?.cancel()
        idleTimer = nil
        rereadTimer?.cancel()
        rereadTimer = nil
        video.close()
        restoreAuto()
    }

    /// Le nombre d'iPhone connectés change : le lecteur est ouvert tant qu'il y en a ; sans iPhone, il l'est encore 30 s.
    public func remoteClientsChanged(_ count: Int) {
        remoteClients = count
        if count > 0 {
            idleTimer?.cancel()
            idleTimer = nil
            openReaderIfNeeded()
        } else {
            armIdleTimerIfNeeded()
        }
    }

    /// Une entrée en vie privée est demandée : à appeler avant que l'ordre ne parte (la caméra peut passer en mode natif et
    /// ne doit plus recevoir d'ordre de mise au point). La recherche est annulée et l'autofocus remis tout de suite.
    public func privacyRequested() {
        cancelSearch()
        idleTimer?.cancel()
        idleTimer = nil
        // Le Mac n'a rien à mesurer pendant la vie privée : le lecteur se rouvre à la sortie (`privacyEnded`).
        video.close()
        // Un ordre encore en attente (`wantsAuto`) part aussi : l'état « auto » n'est alors pas confirmé.
        if state != .auto || wantsAuto {
            restoreAuto()
        }
        setState(.unavailable(.privacy))
    }

    /// La vie privée est finie, la caméra lue éveillée : état auto, puis relecture de ce que la caméra fait vraiment.
    public func privacyEnded() {
        if state == .unavailable(.privacy) {
            setState(.auto)
        }
        reread(force: true)
        openReaderIfNeeded()
    }

    public func systemWoke() {
        reread()
    }

    public func cameraPresenceChanged(_ present: Bool) {
        guard present else {
            if let search {
                end(search)
                log(Self.line(search, measures: search.measures, outcome: "échec (caméra débranchée)"))
            }
            idleTimer?.cancel()
            idleTimer = nil
            video.close()
            setState(.unavailable(.noCamera))
            return
        }
        guard canOrder() else {
            setState(.unavailable(.privacy))
            return
        }
        reread()
        openReaderIfNeeded()
        updateRereadTimer()
    }

    // MARK: - Recherche

    private func refusal() -> (code: ErrorCode, message: String)? {
        if !camera.isPresent {
            return (.cameraAbsent, "Caméra débranchée.")
        }
        if !canOrder() {
            return (.privacyActive, "Vie privée active : commande refusée.")
        }
        return nil
    }

    /// Une image mesurée : elle lance le balayage s'il attendait la première image, sinon elle lui est remise.
    private func measured(time: TimeInterval, sharpness: Double) {
        guard let search else { return }
        search.measures += 1
        search.noFrames?.cancel()
        search.noFrames = nil
        if let sweep = search.sweep {
            sweep.measure(time: time, sharpness: sharpness)
        } else {
            launch(search)
        }
    }

    private func launch(_ search: Search) {
        do {
            // Une caméra réelle refuse le réglage manuel tant que l'autofocus est actif.
            try camera.setFocusAuto(false)
        } catch {
            abort(search, error)
            return
        }
        let sweep = FocusSweep(
            scheduler: scheduler,
            setFocus: { [weak self, weak search] value in
                guard let self, let search, self.search === search else { return }
                do {
                    try self.camera.setFocus(value)
                } catch {
                    self.abort(search, error)
                }
            },
            onResult: { [weak self, weak search] result in
                guard let self, let search, self.search === search else { return }
                self.finish(search, result)
            }
        )
        search.sweep = sweep
        sweep.start()
    }

    private func finish(_ search: Search, _ result: FocusSweep.Result) {
        switch result {
        case let .locked(value, measures, duration):
            do {
                try camera.setFocusAuto(false)
                try camera.setFocus(value)
            } catch {
                abort(search, error)
                return
            }
            wantsAuto = false
            end(search)
            setState(.locked(Double(value) / 100))
            log(Self.line(search, measures: measures, outcome: "réglage \(value), \(Self.seconds(duration)), verrouillée"))
            armIdleTimerIfNeeded()
        case let .failed(failure, measures):
            fail(search, failure, measures: measures)
        }
    }

    private func fail(_ search: Search, _ failure: FocusSweep.Failure, measures: Int) {
        end(search)
        // Refusé : l'état dit l'échec, jamais « auto » ; `wantsAuto` fait réessayer la relecture de 10 s.
        restoreAuto()
        let reason: FocusUnavailableReason
        let text: String
        switch failure {
        case .noDetail:
            reason = .noDetail
            text = FocusFailureText.noDetail
        case .videoStopped:
            reason = .videoStopped
            text = FocusFailureText.videoStopped
        }
        setState(.unavailable(reason))
        log(Self.line(search, measures: measures, outcome: "échec (\(reason.rawValue)), autofocus remis"))
        onClientError?(search.client, .uvcFailed, text)
        armIdleTimerIfNeeded()
    }

    /// Un ordre refusé par la caméra pendant la recherche : elle est abandonnée, l'autofocus remis si possible.
    private func abort(_ search: Search, _ error: Error) {
        end(search)
        let restored = restoreAuto()
        log("Mise au point au toucher abandonnée : commande UVC refusée (\(error)).")
        if let error = error as? CameraError, error == .absent {
            setState(.unavailable(.noCamera))
            onClientError?(search.client, .cameraAbsent, "Caméra débranchée.")
        } else {
            if restored {
                setState(.auto)
            } else {
                followCamera()
            }
            onClientError?(search.client, .uvcFailed, "La caméra a refusé la commande (\(error)).")
        }
        // Sans iPhone, le lecteur ouvert par la recherche doit se fermer, et un réglage figé se rendre.
        armIdleTimerIfNeeded()
    }

    /// La recherche prend fin : plus de balayage ni de minuterie.
    private func end(_ search: Search) {
        search.sweep?.cancel()
        search.noFrames?.cancel()
        if self.search === search {
            self.search = nil
        }
    }

    private func cancelSearch() {
        if let search {
            end(search)
        }
    }

    // MARK: - Autofocus, lecteur, relecture

    /// Rend la caméra à l'autofocus, si elle est là et que la vie privée laisse partir un ordre. Rend vrai seulement si
    /// l'ordre est parti sans erreur : sinon `wantsAuto` reste vrai, et l'appelant ne publie pas « auto ».
    @discardableResult
    private func restoreAuto() -> Bool {
        wantsAuto = true
        guard camera.isPresent, canOrder() else { return false }
        do {
            try camera.setFocusAuto(true)
        } catch {
            log("Autofocus non remis : \(error)")
            return false
        }
        wantsAuto = false
        return true
    }

    /// Un ordre manuel refusé : l'état d'avant n'est plus connu, l'autofocus est remis si possible. L'état suit la caméra
    /// relue, jamais « auto » sans sa confirmation ; la relecture de 10 s réessaie.
    private func failed(_ error: Error) -> (code: ErrorCode, message: String) {
        if restoreAuto() {
            setState(.auto)
        } else {
            followCamera()
        }
        armIdleTimerIfNeeded()
        if let error = error as? CameraError, error == .absent {
            return (.cameraAbsent, "Caméra débranchée.")
        }
        log("Commande UVC refusée : \(error)")
        return (.uvcFailed, "La caméra a refusé la commande (\(error)).")
    }

    /// Après un ordre d'autofocus refusé : l'état suit une relecture, sans renvoyer l'ordre tout de suite.
    private func followCamera() {
        reread(retryAuto: false)
        // Une lecture en échec n'appelle pas `setState` : la relecture de 10 s est armée ici.
        updateRereadTimer()
    }

    private func openReaderIfNeeded() {
        // Pas de lecteur pendant la vie privée : le Mac n'a rien à mesurer, il se rouvre à la sortie (`privacyEnded`).
        guard camera.isPresent, state != .unavailable(.privacy), remoteClients > 0 || search != nil, !video.isOpen else { return }
        video.open()
    }

    /// Sans iPhone ni recherche : le lecteur reste ouvert 30 s, un réglage figé aussi, puis tout est rendu à l'autofocus.
    private func armIdleTimerIfNeeded() {
        guard remoteClients == 0, search == nil, idleTimer == nil else { return }
        switch state {
        case .locked, .manual:
            break
        default:
            guard video.isOpen else { return }
        }
        idleTimer = scheduler.schedule(after: Self.idleDelay) { [weak self] in
            self?.idleTimer = nil
            self?.idleExpired()
        }
    }

    private func idleExpired() {
        guard remoteClients == 0, search == nil else { return }
        switch state {
        case .locked, .manual:
            if restoreAuto() {
                setState(.auto)
                log("Mise au point : 30 s sans iPhone, autofocus remis.")
            } else {
                followCamera()
                log("Mise au point : 30 s sans iPhone, autofocus non remis, nouvel essai à la relecture.")
            }
        default:
            break
        }
        video.close()
    }

    /// Relit l'autofocus de la caméra : l'état publié suit la caméra, jamais l'ordre seul. Une lecture qui échoue garde
    /// l'état. Sans effet pendant la vie privée (la caméra peut dormir en mode natif), sauf à sa sortie (`force`). Quand
    /// ptzd veut l'autofocus (`wantsAuto`) et lit la caméra en manuel, l'ordre est renvoyé, puis la caméra relue
    /// (`retryAuto` faux : le refus vient d'avoir lieu, la minuterie de 10 s réessaiera).
    private func reread(force: Bool = false, retryAuto: Bool = true) {
        guard camera.isPresent, force || canOrder(), search == nil else { return }
        var isAuto: Bool
        do {
            isAuto = try camera.readFocusAuto()
        } catch {
            return
        }
        var ownOrder = false
        if !isAuto, wantsAuto, retryAuto, canOrder(), restoreAuto() {
            ownOrder = true
            do {
                isAuto = try camera.readFocusAuto()
            } catch {
                return
            }
        }
        if isAuto {
            guard state != .auto else { return }
            // Un rebranchement, une sortie de vie privée ou un échec de recherche (ptzd a remis l'autofocus lui-même) rendent
            // l'autofocus sans que la caméra l'ait « repris ».
            let wasHeld = !ownOrder && state != .unavailable(.noCamera) && state != .unavailable(.privacy)
                && state != .unavailable(.noDetail) && state != .unavailable(.videoStopped)
            setState(.auto)
            if wasHeld {
                log("La caméra a repris l'autofocus.")
            }
            return
        }
        // Autofocus coupé alors que ptzd croit la caméra en auto, absente ou en échec (rebranchement, sortie de vie privée,
        // ordre d'autofocus refusé).
        switch state {
        case .locked, .manual:
            break
        default:
            if let value = try? camera.readFocus() {
                setState(.manual(min(max(Double(value) / 100, 0), 1)))
            }
        }
        armIdleTimerIfNeeded()
    }

    /// La relecture périodique tourne tant que la caméra n'est pas en autofocus ; elle n'a pas de sens sans caméra ni en vie
    /// privée (le débranchement et la sortie de vie privée relisent d'eux-mêmes).
    private func updateRereadTimer() {
        let wanted: Bool
        switch state {
        case .auto:
            // Auto publié mais pas confirmé (ordre refusé ou lecture en échec) : la relecture réessaie.
            wanted = wantsAuto
        case .unavailable(.privacy):
            wanted = false
        case .unavailable(.noCamera):
            wanted = camera.isPresent
        default:
            wanted = true
        }
        guard wanted else {
            rereadTimer?.cancel()
            rereadTimer = nil
            return
        }
        guard rereadTimer == nil else { return }
        rereadTimer = scheduler.schedule(after: Self.rereadInterval) { [weak self] in
            guard let self else { return }
            rereadTimer = nil
            reread()
            updateRereadTimer()
        }
    }

    private func setState(_ next: FocusState) {
        guard next != state else {
            updateRereadTimer()
            return
        }
        state = next
        updateRereadTimer()
        onChange?()
    }

    // MARK: - Journal

    private static func line(_ search: Search, measures: Int, outcome: String) -> String {
        let point = "(\(String(format: "%.2f", search.point.x)) ; \(String(format: "%.2f", search.point.y)))"
        return "Mise au point au toucher : point \(point), \(measures) mesures, \(outcome)."
    }

    private static func seconds(_ value: TimeInterval) -> String {
        "\(String(format: "%.1f", value)) s"
    }
}
