import Foundation
import NacelleProtocol

/// Le gardien de la caméra coincée tête baissée (spec caméra coincée § 4) : la Tiny 2 reste parfois dans sa pose de
/// veille (état brut 3, inclinaison 85°) alors que quelqu'un veut s'en servir. La cause n'est pas connue : le gardien juge
/// donc **l'état constaté**, jamais un scénario.
///
/// - **Quand il lit** (`privacy status`, par la file de l'utilitaire) : toutes les `checkInterval` secondes, et tout de
///   suite à la connexion d'un client, au réveil du Mac et au branchement de la caméra ; `useStartDelay` secondes après
///   qu'une app commence à utiliser la caméra (le temps que la caméra se réveille d'elle-même, comme elle le fait en
///   moins de 3 s : la ligne du journal dit alors si elle l'a fait).
/// - **Quand il ne fait rien** : vie privée voulue, en cours, caméra peut-être en mode natif, ou vérification de la position
///   rétablie (`canAct`, le réconciliateur de la vie privée reste seul maître) ; dans les `quietAfterOrder` secondes qui
///   suivent un ordre de position ou de zoom ; sans utilitaire gardé chaud (pas de SDK, ptzd en ligne de commande).
/// - **Ce qu'il juge** : *endormie* (état `privacy` lu hors vie privée) alors que quelqu'un se sert de la caméra (une app
///   l'utilise, ou un iPhone est connecté) ; sans aucun usage, elle peut dormir. *Coincée éveillée* : état `run` et
///   inclinaison d'au moins `stuckPitch` (la pose de veille).
/// - **Ce qu'il fait** : endormie, le réveil (`privacy off`, l'ordre `Run`), relu `rereadDelay` secondes après ; toujours
///   dans la pose de veille, le recentrage si le suivi IA est coupé, sinon la réapplication du suivi (`onTrackingStuck`).
///   Recentrage : l'ordre `recenter` d'obsbot-ai (`gimbalRstPosR`), relu ; refusé (utilitaire d'avant cet ordre, erreur),
///   repli sur la position absolue UVC 0°/0°, vérifiée. Au plus une intervention par `checkInterval`. `failuresBeforeNote`
///   échecs de suite publient `wakeFailed` (la note du panneau), effacée au premier succès ou au rebranchement.
/// - **Le bouton Recentrer** (`requestRecenter`) : réveil si l'état lu est `privacy`, puis recentrage, même suivi IA
///   activé ; il abandonne une intervention du gardien en cours.
///
/// **Armé** par le signal d'usage (`cameraUse`), que le démon donne toujours au démarrage : sans lui, le gardien ne lit
/// rien de lui-même (les bancs du contrôleur qui ne le donnent pas gardent leurs séquences d'ordres). Le bouton, lui,
/// marche toujours.
///
/// Chaque intervention écrit son déclencheur, l'état et l'inclinaison lus avant, l'ordre, puis l'état relu après (spec
/// caméra coincée § 6). Les relectures sans histoire n'écrivent rien ; un changement de verdict écrit une ligne.
@MainActor
public final class StuckCameraGuard {
    /// Relecture périodique, et intervalle minimal entre deux interventions.
    public static let checkInterval: TimeInterval = 10
    /// Silence après un ordre de position ou de zoom (joystick, zoom, bouton) : un geste volontaire n'est jamais contré.
    public static let quietAfterOrder: TimeInterval = 5
    /// Relecture après un réveil ou un recentrage : le réveil prend 1,5 à 1,7 s, la remontée 1,1 s au plus (mesuré le 19/10).
    public static let rereadDelay: TimeInterval = 3
    /// Une app commence à utiliser la caméra : lecture après ce délai, le temps du réveil propre de la caméra (moins de 3 s,
    /// constaté le 07/12).
    public static let useStartDelay: TimeInterval = 3
    /// La pose de veille : inclinaison SDK d'au moins 80° (85° mesuré), au-delà de toute prise de vue utile.
    public static let stuckPitch: Double = PrivacyReconciler.nativePitch
    /// Échecs de suite avant la note du panneau.
    public static let failuresBeforeNote = 2
    /// Note affichée : le gardien ne retente plus qu'à cet intervalle, avec une seule ligne de journal par essai, jusqu'au
    /// succès ou au rebranchement (décision de Djoko, relecture finale Mo1).
    public static let noteRetryInterval: TimeInterval = 60
    /// Plafond d'une intervention : au-delà, elle est tenue pour perdue et relâchée, pour qu'un rappel manqué ne rende
    /// jamais le gardien muet (relecture du prototype, I1). Une intervention dure 6 s environ (réveil, recentrage).
    public static let busyLimit: TimeInterval = 30

    /// Deux échecs de suite : la caméra ne se réveille pas (note du panneau). Effacé au premier succès et au branchement.
    public private(set) var wakeFailed = false
    /// iPhone connectés (clients authentifiés hors du Mac) : ils montrent l'image, la caméra sert.
    public var remoteClients = 0 {
        didSet {
            guard remoteClients > oldValue else { return }
            check(reason: "connexion d'un iPhone")
        }
    }
    /// Le signal macOS « une app utilise la caméra » ; nil : illisible ou pas encore branché.
    public var cameraUse: (any CameraUseMonitor)? {
        didSet {
            lastInUse = cameraUse?.isInUse
            cameraUse?.onChange = { [weak self] in self?.cameraUseChanged() }
        }
    }

    /// Le gardien peut agir : ni vie privée voulue ou en cours, ni caméra peut-être en mode natif, ni vérification de la
    /// position rétablie (fourni par le contrôleur).
    public var canAct: () -> Bool = { true }
    /// Le suivi IA est voulu (choix retenu).
    public var trackingWanted: () -> Bool = { false }
    /// Caméra éveillée dans la pose de veille, suivi IA voulu : le suivi est réappliqué (raison donnée).
    public var onTrackingStuck: ((String) -> Void)?
    /// La nacelle a bougé (recentrage) : position et zoom à relire.
    public var onMoved: (() -> Void)?
    /// Relecture sans histoire, caméra éveillée : la position publiée se relit, pour qu'un mouvement fait hors de ptzd
    /// (main, suivi IA, autre app) se voie dans les 10 s (bouton Recentrer de l'iPhone, demande de Djoko du 15/12).
    public var onAwakeRead: (() -> Void)?
    /// `wakeFailed` a changé.
    public var onChange: (() -> Void)?
    /// Un échec du bouton, à transmettre au client qui l'a pressé.
    public var onClientError: ((ClientID, ErrorCode, String) -> Void)?

    private let camera: any CameraDevice
    private let queue: AIOrderQueue
    private let scheduler: any Scheduler
    private let log: LogSink

    /// Change à chaque intervention abandonnée (branchement, mise à jour, réveil du Mac, bouton) : la réponse d'un ordre
    /// donné avant est écartée, et un ordre encore en file ne part pas.
    private var ticket = 0
    /// Une lecture ou une intervention est en cours, depuis `busySince`.
    private var busy = false {
        didSet {
            if busy, !oldValue {
                busySince = scheduler.now
            }
        }
    }
    private var busySince: TimeInterval?
    private var periodic: (any Cancellable)?
    /// Relecture différée d'une intervention (après un réveil ou un recentrage, ou du repli UVC).
    private var pending: (any Cancellable)?
    /// Lecture différée après le début d'un usage : une minuterie à elle, jamais celle d'une intervention (I1).
    private var useStart: (any Cancellable)?
    /// La dernière intervention sur une caméra éveillée tête baissée a été une réapplication du suivi : si la caméra y est
    /// encore à la suivante, elle est recentrée quand même (relecture du prototype, M2).
    private var trackingReapplied = false
    private var lastPositionOrder: TimeInterval?
    private var lastIntervention: TimeInterval?
    private var failures = 0
    /// obsbot-ai a répondu « ordre inconnu » à `recenter` : repli UVC direct jusqu'à sa mise à jour.
    private var recenterUnsupported = false
    private var lastInUse: Bool?
    /// Le dernier verdict écrit au journal, pour n'écrire qu'aux changements.
    private var lastVerdict: String?

    public init(camera: any CameraDevice, queue: AIOrderQueue, scheduler: any Scheduler, log: @escaping LogSink) {
        self.camera = camera
        self.queue = queue
        self.scheduler = scheduler
        self.log = log
    }

    // MARK: - Événements

    /// L'utilitaire est gardé chaud (contrôleur, `keepAIWarm`) : la relecture périodique tourne. Sans effet si elle tourne
    /// déjà.
    public func start() {
        guard periodic == nil, armed, readsPossible else { return }
        schedulePeriodic()
    }

    /// Un ordre de position ou de zoom vient de partir (joystick, zoom) : silence pendant `quietAfterOrder`.
    public func positionOrdered() {
        lastPositionOrder = scheduler.now
    }

    /// Connexion d'un client, réveil du Mac : lecture tout de suite.
    public func check(reason: String) {
        if busy, let since = busySince, scheduler.now - since >= Self.busyLimit {
            log("Gardien caméra : intervention sans réponse depuis \(Self.seconds(scheduler.now - since)), relâchée.")
            abandon()
        }
        guard armed, readsPossible, camera.isPresent, !busy, canAct(), !inQuiet else { return }
        busy = true
        let current = ticket
        // L'heure de l'intervention est celle du début de la lecture : la suivante, 10 s plus tard, n'est pas repoussée
        // par la durée de la lecture (relecture du prototype, M1).
        let startedAt = scheduler.now
        queue.readPrivacy(when: { [weak self] in self?.mayAct(ticket: current) ?? false }) { [weak self] reading in
            guard let self, current == ticket else { return }
            busy = false
            judge(reading, reason: reason, at: startedAt)
        }
    }

    /// La vie privée vient d'être demandée : l'intervention en cours s'arrête tout de suite, aucun ordre (repli UVC compris)
    /// ne part plus (relecture du prototype, I2).
    public func privacyRequested() {
        guard busy || pending != nil else { return }
        log("Gardien caméra : vie privée demandée, intervention en cours arrêtée.")
        abandon()
    }

    /// Branchement ou débranchement : l'intervention en cours ne vaut plus, la note s'efface (rebrancher était le remède) ;
    /// au branchement, lecture.
    public func cameraPresenceChanged(_ present: Bool) {
        abandon()
        failures = 0
        setWakeFailed(false)
        if present {
            check(reason: "branchement de la caméra")
        }
    }

    /// PTZBot a recompilé obsbot-ai : `recenter` est peut-être connu, l'intervention en cours visait l'ancien utilitaire.
    public func utilityUpdated() {
        abandon()
        recenterUnsupported = false
    }

    /// Le Mac sort de veille : la session de l'utilitaire repart neuve, l'intervention en cours ne vaut plus, et la limite
    /// d'une intervention par `checkInterval` repart de zéro (ce qui précédait la veille ne compte plus).
    public func systemWoke() {
        abandon()
        lastIntervention = nil
        check(reason: "sortie de veille du Mac")
    }

    /// Le bouton Recentrer (message `recenter`, caméra présente, hors vie privée : vérifié par le contrôleur). Rend l'erreur
    /// à renvoyer tout de suite, ou nil ; un échec plus tardif passe par `onClientError`.
    public func requestRecenter(from client: ClientID) -> (code: ErrorCode, message: String)? {
        abandon()
        positionOrdered()
        log("Recentrer : demandé par le client \(client).")
        guard readsPossible else {
            // Sans SDK, l'état ne se lit pas : le repli UVC directement.
            recenterByUVC(origin: .button(client))
            return nil
        }
        busy = true
        let current = ticket
        queue.readPrivacy(when: { [weak self] in self?.mayAct(ticket: current, ignoringQuiet: true) ?? false }) { [weak self] reading in
            guard let self, current == ticket else { return }
            switch reading {
            case let .state(.privacy, pitch):
                log("Recentrer : caméra lue endormie (\(Self.describe(.privacy, pitch))) ; réveil d'abord.")
                wake(origin: .button(client))
            case let .state(.run, pitch):
                log("Recentrer : caméra lue éveillée (\(Self.describe(.run, pitch))).")
                recenter(origin: .button(client))
            case let .failed(result, _) where result == AIOrderQueue.discarded:
                // Vie privée voulue entre-temps, ou caméra débranchée : rien ne part.
                stopped(.button(client))
            case let .failed(result, pitch):
                // L'état ne se lit pas : la caméra peut dormir ou redémarrer, aucun ordre de position à l'aveugle (un seul
                // pilote, relecture finale Mi2). Sans SDK du tout, le repli UVC reste la seule voie (plus haut).
                failed(.button(client), "état illisible (\(result)\(pitch.map { ", inclinaison \(Self.degrees($0))" } ?? "")), rien n'est envoyé")
            }
        }
        return nil
    }

    // MARK: - Jugement

    /// Qui a lancé l'intervention : le gardien (avec son déclencheur) ou le bouton d'un client.
    private enum Origin {
        case guardian(String)
        case button(ClientID)

        var label: String {
            switch self {
            case .guardian: "Gardien caméra"
            case .button: "Recentrer"
            }
        }
    }

    private func judge(_ reading: PrivacyReading, reason: String, at startedAt: TimeInterval) {
        switch reading {
        case let .state(.privacy, pitch):
            trackingReapplied = false
            guard let use = usage else {
                verdict("caméra endormie (\(Self.describe(.privacy, pitch))), personne ne s'en sert : laissée en veille")
                if wakeFailed {
                    // Personne ne s'en sert plus : « débranchez-la » ne répond plus à rien (relecture du prototype, m1).
                    log("Gardien caméra : plus personne ne se sert de la caméra, note effacée.")
                    failures = 0
                    setWakeFailed(false)
                }
                return
            }
            guard mayIntervene(at: startedAt) else { return }
            lastVerdict = nil
            lastIntervention = startedAt
            busy = true
            if !wakeFailed {
                // Note affichée : seule la ligne du résultat s'écrit (une ligne par essai).
                log("Gardien caméra (\(reason)) : caméra endormie (\(Self.describe(.privacy, pitch))) alors qu'elle sert (\(use)) ; réveil.")
            }
            wake(origin: .guardian(reason))
        case let .state(.run, pitch?) where pitch >= Self.stuckPitch:
            guard mayIntervene(at: startedAt) else { return }
            lastVerdict = nil
            lastIntervention = startedAt
            if trackingWanted(), !trackingReapplied {
                log("Gardien caméra (\(reason)) : caméra éveillée dans la pose de veille (\(Self.describe(.run, pitch))), suivi IA voulu ; réapplication du suivi.")
                trackingReapplied = true
                onTrackingStuck?("caméra coincée tête baissée")
                return
            }
            busy = true
            if trackingReapplied {
                log("Gardien caméra (\(reason)) : toujours dans la pose de veille (\(Self.describe(.run, pitch))) après la réapplication du suivi ; recentrage quand même.")
            } else {
                log("Gardien caméra (\(reason)) : caméra éveillée dans la pose de veille (\(Self.describe(.run, pitch))) ; recentrage.")
            }
            trackingReapplied = false
            recenter(origin: .guardian(reason))
        case .state(.run, _):
            trackingReapplied = false
            if lastVerdict != nil {
                verdict(nil)
                log("Gardien caméra : caméra éveillée, hors de la pose de veille.")
            }
            succeeded(quietly: true)
            onAwakeRead?()
        case let .failed(result, _) where result == AIOrderQueue.discarded:
            break
        case let .failed(result, pitch):
            verdict("état illisible (\(result)\(pitch.map { ", inclinaison \(Self.degrees($0))" } ?? ""))")
        }
    }

    // MARK: - Interventions

    private func wake(origin: Origin) {
        let current = ticket
        let ignoringQuiet = Self.isButton(origin)
        queue.wake(when: { [weak self] in self?.mayAct(ticket: current, ignoringQuiet: ignoringQuiet) ?? false }) { [weak self] result in
            guard let self, current == ticket else { return }
            guard result != AIOrderQueue.discarded else {
                stopped(origin)
                return
            }
            if !(wakeFailed && !Self.isButton(origin)) {
                log("\(origin.label) : réveil (privacy off) \(result == .success ? "envoyé" : "refusé (\(result))") ; relecture dans \(Self.seconds(Self.rereadDelay)).")
            }
            reread(origin: origin, after: .wake, ticket: current)
        }
    }

    private enum Step {
        case wake
        case recenter
    }

    private func reread(origin: Origin, after step: Step, ticket current: Int) {
        let ignoringQuiet = Self.isButton(origin)
        pending = scheduler.schedule(after: Self.rereadDelay) { [weak self] in
            guard let self, current == ticket else { return }
            pending = nil
            queue.readPrivacy(when: { [weak self] in self?.mayAct(ticket: current, ignoringQuiet: ignoringQuiet) ?? false }) { [weak self] reading in
                guard let self, current == ticket else { return }
                checked(reading, origin: origin, after: step)
            }
        }
    }

    /// La relecture qui suit un réveil ou un recentrage.
    private func checked(_ reading: PrivacyReading, origin: Origin, after step: Step) {
        let name = step == .wake ? "réveil" : "recentrage"
        if step == .recenter {
            // La nacelle a fini de bouger : la position (et le zoom, que gimbalRstPosR pourrait changer) est relue.
            onMoved?()
        }
        switch reading {
        case let .failed(result, _) where result == AIOrderQueue.discarded:
            stopped(origin)
        case let .state(.run, pitch):
            let posed = pitch.map { $0 >= Self.stuckPitch } ?? false
            if step == .wake {
                if case .button = origin {
                    // Le bouton recentre toujours, même suivi IA activé : le suivi reprend ensuite la personne.
                    log("Recentrer : réveil réussi, relu \(Self.describe(.run, pitch)) ; recentrage.")
                    recenter(origin: origin)
                    return
                }
                if posed {
                    if trackingWanted() {
                        log("Gardien caméra : réveil réussi, relu \(Self.describe(.run, pitch)), toujours dans la pose de veille ; suivi IA voulu, réapplication du suivi.")
                        busy = false
                        trackingReapplied = true
                        succeeded()
                        onTrackingStuck?("caméra réveillée tête baissée")
                        return
                    }
                    log("Gardien caméra : réveil réussi, relu \(Self.describe(.run, pitch)), toujours dans la pose de veille ; recentrage.")
                    recenter(origin: origin)
                    return
                }
                log("Gardien caméra : réveil réussi, relu \(Self.describe(.run, pitch)).")
                busy = false
                succeeded()
                if trackingWanted() {
                    onTrackingStuck?("caméra réveillée par le gardien")
                }
                return
            }
            if posed {
                failed(origin, "\(name) sans effet, relu \(Self.describe(.run, pitch))")
                return
            }
            log("\(origin.label) : \(name) réussi, relu \(Self.describe(.run, pitch)).")
            busy = false
            succeeded()
        case let .state(.privacy, pitch):
            failed(origin, "\(name) sans effet, relu \(Self.describe(.privacy, pitch))")
        case let .failed(result, pitch):
            failed(origin, "\(name) non confirmé, état illisible (\(result)\(pitch.map { ", inclinaison \(Self.degrees($0))" } ?? ""))")
        }
    }

    private func recenter(origin: Origin) {
        guard !recenterUnsupported else {
            recenterByUVC(origin: origin)
            return
        }
        let current = ticket
        let ignoringQuiet = Self.isButton(origin)
        queue.recenter(when: { [weak self] in self?.mayAct(ticket: current, ignoringQuiet: ignoringQuiet) ?? false }) { [weak self] result in
            guard let self, current == ticket else { return }
            switch result {
            case AIOrderQueue.discarded:
                stopped(origin)
            case .success:
                log("\(origin.label) : recentrage (gimbalRstPosR) envoyé ; relecture dans \(Self.seconds(Self.rereadDelay)).")
                reread(origin: origin, after: .recenter, ticket: current)
            case .unknownOrder:
                log("\(origin.label) : obsbot-ai ne connaît pas le recentrage (en attente de sa recompilation) ; repli UVC.")
                recenterUnsupported = true
                recenterByUVC(origin: origin)
            default:
                log("\(origin.label) : recentrage refusé (\(result)) ; repli UVC.")
                recenterByUVC(origin: origin)
            }
        }
    }

    /// Le repli sans SDK : position absolue UVC 0°/0°, relue après `PTZController.settleDelay`, renvoyée au plus
    /// `PTZController.maxResends` fois (la vérification du § 6.5).
    private func recenterByUVC(origin: Origin, resends: Int = 0) {
        // Un seul pilote de la position : rien ne part pendant la vie privée (voulue, en cours, caméra peut-être en mode
        // natif, vérification de la position rétablie) ni caméra débranchée (relecture du prototype, I2).
        guard camera.isPresent, canAct() else {
            stopped(origin)
            return
        }
        busy = true
        do {
            try camera.setPanTiltAbsolute(panDegrees: 0, tiltDegrees: 0)
        } catch {
            failed(origin, "position absolue 0°/0° refusée (\(error))")
            return
        }
        if resends == 0 {
            log("\(origin.label) : position absolue UVC 0°/0° envoyée ; relecture dans \(Self.seconds(PTZController.settleDelay)).")
        }
        let current = ticket
        pending = scheduler.schedule(after: PTZController.settleDelay) { [weak self] in
            guard let self, current == ticket else { return }
            pending = nil
            onMoved?()
            let seen = try? camera.readPanTilt()
            if let seen, abs(seen.pan) <= PTZController.positionTolerance, abs(seen.tilt) <= PTZController.positionTolerance {
                log("\(origin.label) : position UVC relue \(Self.degrees(seen.pan)) / \(Self.degrees(seen.tilt)) : recentrée.")
                busy = false
                succeeded()
                return
            }
            let text = seen.map { "\(Self.degrees($0.pan)) / \(Self.degrees($0.tilt))" } ?? "illisible"
            guard resends < PTZController.maxResends else {
                failed(origin, "position UVC relue \(text) après \(resends + 1) envois")
                return
            }
            log("\(origin.label) : position UVC relue \(text) ; nouvel envoi.")
            recenterByUVC(origin: origin, resends: resends + 1)
        }
    }

    // MARK: - Issues

    private func succeeded(quietly: Bool = false) {
        failures = 0
        if wakeFailed, !quietly {
            log("Gardien caméra : la caméra répond de nouveau, note effacée.")
        }
        setWakeFailed(false)
    }

    private func failed(_ origin: Origin, _ text: String) {
        busy = false
        log("\(origin.label) : \(text).")
        switch origin {
        case let .button(client):
            onClientError?(client, .uvcFailed, RecenterFailureText.failed)
        case .guardian:
            failures += 1
            if failures >= Self.failuresBeforeNote, !wakeFailed {
                log("Gardien caméra : \(failures) échecs de suite ; note « débranchez et rebranchez la caméra » affichée.")
                setWakeFailed(true)
            }
        }
    }

    // MARK: - Outils

    /// Le démon a donné le signal d'usage : le gardien lit de lui-même.
    private var armed: Bool {
        cameraUse != nil
    }

    private var readsPossible: Bool {
        queue.keepsWarm && queue.supportsNativePrivacy
    }

    private var inQuiet: Bool {
        guard let last = lastPositionOrder else { return false }
        return scheduler.now - last < Self.quietAfterOrder
    }

    /// Hors du silence après un ordre, et la dernière intervention au moins `checkInterval` avant le début de cette lecture.
    private func mayIntervene(at startedAt: TimeInterval) -> Bool {
        guard !inQuiet else { return false }
        guard let last = lastIntervention else { return true }
        return startedAt - last >= (wakeFailed ? Self.noteRetryInterval : Self.checkInterval)
    }

    /// L'intervention s'arrête : vie privée voulue entre-temps, caméra débranchée. Le bouton le dit au client et au journal
    /// (relecture du prototype, M4).
    private func stopped(_ origin: Origin) {
        busy = false
        pending?.cancel()
        pending = nil
        guard case let .button(client) = origin else { return }
        log("Recentrer : vie privée voulue ou caméra débranchée, rien n'est envoyé.")
        onClientError?(client, .privacyActive, "Vie privée active : commande refusée.")
    }

    /// Condition relue quand l'ordre arrive en tête de la file.
    private func mayAct(ticket current: Int, ignoringQuiet: Bool = false) -> Bool {
        current == ticket && camera.isPresent && canAct() && (ignoringQuiet || !inQuiet)
    }

    /// Qui se sert de la caméra, en clair pour le journal ; nil : personne.
    private var usage: String? {
        var users: [String] = []
        if cameraUse?.isInUse == true {
            users.append("une app utilise la caméra")
        }
        if remoteClients > 0 {
            users.append(remoteClients == 1 ? "un iPhone connecté" : "\(remoteClients) iPhone connectés")
        }
        return users.isEmpty ? nil : users.joined(separator: ", ")
    }

    private func cameraUseChanged() {
        let now = cameraUse?.isInUse
        guard now != lastInUse else { return }
        // Le premier relevé (caméra branchée, démarrage) dit l'état, pas un changement (banc du 07/12).
        let first = lastInUse == nil
        lastInUse = now
        switch now {
        case true?:
            log(first
                ? "Gardien caméra : une app utilise la caméra ; lecture dans \(Self.seconds(Self.useStartDelay))."
                : "Gardien caméra : une app commence à utiliser la caméra ; lecture dans \(Self.seconds(Self.useStartDelay)).")
            useStart?.cancel()
            useStart = scheduler.schedule(after: Self.useStartDelay) { [weak self] in
                guard let self else { return }
                useStart = nil
                check(reason: "une app commence à utiliser la caméra")
            }
        case false?:
            log(first ? "Gardien caméra : aucune app n'utilise la caméra." : "Gardien caméra : plus aucune app n'utilise la caméra.")
        case nil:
            log(camera.isPresent
                ? "Gardien caméra : l'usage de la caméra ne se lit plus (CoreMediaIO)."
                : "Gardien caméra : caméra débranchée, plus d'usage à lire.")
        }
    }

    private func schedulePeriodic() {
        periodic = scheduler.schedule(after: Self.checkInterval) { [weak self] in
            guard let self else { return }
            periodic = nil
            check(reason: "relecture périodique")
            if armed, readsPossible {
                schedulePeriodic()
            }
        }
    }

    /// Une intervention en cours ne vaut plus : sa réponse sera écartée, et en file elle ne partira pas.
    private func abandon() {
        ticket += 1
        busy = false
        pending?.cancel()
        pending = nil
        useStart?.cancel()
        useStart = nil
        trackingReapplied = false
    }

    private func verdict(_ text: String?) {
        guard text != lastVerdict else { return }
        lastVerdict = text
        if let text {
            log("Gardien caméra : \(text).")
        }
    }

    private func setWakeFailed(_ value: Bool) {
        guard wakeFailed != value else { return }
        wakeFailed = value
        onChange?()
    }

    private static func isButton(_ origin: Origin) -> Bool {
        if case .button = origin { true } else { false }
    }

    private static func describe(_ state: CameraRunState, _ pitch: Double?) -> String {
        "état \(state.rawValue)" + (pitch.map { ", inclinaison \(degrees($0))" } ?? ", inclinaison illisible")
    }

    /// « 85,0° » ; une valeur qui s'arrondit à zéro s'écrit « 0,0° », jamais « -0,0° ».
    static func degrees(_ value: Double) -> String {
        let shown = abs(value) < 0.05 ? 0 : value
        return String(format: "%.1f°", shown).replacingOccurrences(of: ".", with: ",")
    }

    static func seconds(_ value: TimeInterval) -> String {
        value == value.rounded() ? "\(Int(value)) s" : String(format: "%.1f s", value).replacingOccurrences(of: ".", with: ",")
    }
}
