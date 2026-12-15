import Foundation
import NacelleProtocol
import Testing
@testable import PTZCore

/// Le signal macOS « une app utilise la caméra », simulé.
@MainActor
final class FakeCameraUse: CameraUseMonitor {
    var isInUse: Bool? = false {
        didSet {
            if isInUse != oldValue {
                onChange?()
            }
        }
    }
    var onChange: (() -> Void)?
}

/// Ce que le contrôleur fournit au gardien, et ce qu'il en reçoit.
@MainActor
final class GuardHooks {
    var canAct = true
    var trackingWanted = false
    private(set) var trackingStuck: [String] = []
    private(set) var moved = 0
    private(set) var awakeReads = 0
    private(set) var changes = 0
    private(set) var errors: [String] = []

    /// Le gardien vit aussi longtemps que le banc, comme dans le contrôleur (ses rappels le tiennent en faible).
    private(set) var held: StuckCameraGuard?

    func wire(_ stuck: StuckCameraGuard) {
        held = stuck
        stuck.canAct = { [unowned self] in canAct }
        stuck.trackingWanted = { [unowned self] in trackingWanted }
        stuck.onTrackingStuck = { [unowned self] in trackingStuck.append($0) }
        stuck.onMoved = { [unowned self] in moved += 1 }
        stuck.onAwakeRead = { [unowned self] in awakeReads += 1 }
        stuck.onChange = { [unowned self] in changes += 1 }
        stuck.onClientError = { [unowned self] client, code, message in errors.append("\(client) \(code) \(message)") }
    }
}

@MainActor
@Suite("Gardien de la caméra coincée")
struct StuckCameraGuardTests {
    let camera = FakeCamera()
    let scheduler = FakeScheduler()
    let runner = FakeAIRunner()
    let log = LogRecorder()
    let use = FakeCameraUse()
    let hooks = GuardHooks()

    /// Utilitaire gardé chaud, SDK installé, caméra liée (l'invariant « un seul pilote » est actif : aucun ordre UVC
    /// pendant que la caméra dort ou bascule).
    private func makeGuard(inUse: Bool? = false) -> StuckCameraGuard {
        runner.keepsWarm = true
        runner.nativePrivacyAvailable = true
        runner.attach(camera: camera, scheduler: scheduler)
        use.isInUse = inUse
        let stuck = StuckCameraGuard(camera: camera, queue: AIOrderQueue(runner: runner), scheduler: scheduler, log: log.sink)
        hooks.wire(stuck)
        stuck.cameraUse = use
        stuck.start()
        return stuck
    }

    /// La pose de veille de la Tiny 2 : état 3, nacelle à 85° vers le bas.
    private func asleep() {
        runner.state = .privacy
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
    }

    private func lines(containing text: String) -> [String] {
        log.lines.filter { $0.contains(text) }
    }

    // MARK: - Endormie

    @Test("Endormie alors qu'une app l'utilise : réveil, relu 3 s après, rien d'autre ; le journal dit l'avant et l'après")
    func wakesWhenInUse() {
        asleep()
        runner.autoReads = true
        runner.wakeReturn = PanTiltPosition(pan: 0, tilt: 0)
        _ = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.inFlight == .privacy(false))
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(runner.privacyOrders == [false])
        #expect(runner.recenters == 0)
        #expect(camera.absoluteCommands.isEmpty)
        #expect(lines(containing: "relecture périodique) : caméra endormie (état privacy, inclinaison 85,0°) alors qu'elle sert (une app utilise la caméra) ; réveil").count == 1)
        #expect(lines(containing: "réveil réussi, relu état run, inclinaison 0,0°").count == 1)
        #expect(hooks.errors.isEmpty)
    }

    @Test("Endormie, personne ne s'en sert : laissée en veille, une seule ligne pour six relectures")
    func sleepsWhenUnused() {
        asleep()
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        scheduler.advance(by: 60)
        #expect(runner.statusReads == 6)
        #expect(runner.privacyOrders.isEmpty)
        #expect(lines(containing: "personne ne s'en sert : laissée en veille").count == 1)
    }

    @Test("Usage illisible (CoreMediaIO) : compté comme personne, la caméra peut dormir")
    func unreadableUseIsNotUse() {
        asleep()
        runner.autoReads = true
        _ = makeGuard(inUse: nil)
        scheduler.advance(by: 30)
        #expect(runner.privacyOrders.isEmpty)
    }

    @Test("Un iPhone se connecte pendant que la caméra dort : lecture tout de suite, puis réveil")
    func iPhoneCountsAsUse() {
        asleep()
        runner.autoReads = true
        let stuck = makeGuard(inUse: false)
        stuck.remoteClients = 1
        #expect(runner.inFlight == .privacy(false))
        #expect(lines(containing: "connexion d'un iPhone) : caméra endormie").count == 1)
        #expect(lines(containing: "un iPhone connecté").count == 1)
    }

    @Test("Une app commence à utiliser la caméra : lecture 3 s après, le temps de son réveil propre")
    func useStartReadsAfterDelay() {
        asleep()
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        use.isInUse = true
        #expect(lines(containing: "une app commence à utiliser la caméra ; lecture dans 3 s").count == 1)
        scheduler.advance(by: StuckCameraGuard.useStartDelay - 0.1)
        #expect(runner.statusReads == 0)
        scheduler.advance(by: 0.1)
        #expect(runner.statusReads == 1)
        #expect(runner.inFlight == .privacy(false))
    }

    @Test("Réveillée encore tête baissée, suivi coupé : recentrage après le réveil")
    func wakesThenRecenters() {
        asleep()
        runner.autoReads = true
        runner.wakeReturn = PanTiltPosition(pan: 0, tilt: -85)
        _ = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(runner.inFlight == .recenter)
        runner.answer(.recenter)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(lines(containing: "toujours dans la pose de veille ; recentrage").count == 1)
        #expect(lines(containing: "recentrage réussi, relu état run, inclinaison 0,0°").count == 1)
        #expect(hooks.moved == 1)
        #expect(!hooks.errors.contains { _ in true })
    }

    // MARK: - Coincée éveillée

    @Test("Éveillée dans la pose de veille, suivi coupé : recentrage, relu ; position et zoom relus")
    func recentersStuckAwake() {
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.inFlight == .recenter)
        runner.answer(.recenter)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(runner.privacyOrders.isEmpty)
        #expect(camera.position == PanTiltPosition(pan: 0, tilt: 0))
        #expect(lines(containing: "caméra éveillée dans la pose de veille (état run, inclinaison 85,0°) ; recentrage").count == 1)
        #expect(lines(containing: "recentrage réussi").count == 1)
        #expect(hooks.moved == 1)
    }

    @Test("Éveillée à 80° tout juste : dans la pose de veille, recentrage")
    func thresholdIsInclusive() {
        camera.position = PanTiltPosition(pan: 0, tilt: -80)
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.inFlight == .recenter)
    }

    @Test("Éveillée à 79° : hors de la pose de veille, rien")
    func belowThresholdIsLeftAlone() {
        camera.position = PanTiltPosition(pan: 0, tilt: -79)
        runner.autoReads = true
        _ = makeGuard(inUse: true)
        scheduler.advance(by: 30)
        #expect(runner.recenters == 0)
        #expect(runner.privacyOrders.isEmpty)
    }

    @Test("Éveillée hors de la pose de veille : chaque relecture fait relire la position publiée (bouton Recentrer de l'iPhone)")
    func awakeReadRefreshesPosition() {
        camera.position = PanTiltPosition(pan: 12, tilt: -3)
        runner.autoReads = true
        _ = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval * 3)
        #expect(hooks.awakeReads == 3)
        #expect(hooks.moved == 0)
    }

    @Test("Endormie, personne ne s'en sert : aucune relecture de position")
    func asleepReadDoesNotRefreshPosition() {
        asleep()
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval * 3)
        #expect(hooks.awakeReads == 0)
    }

    @Test("Éveillée dans la pose de veille, suivi voulu : la réapplication du suivi, jamais de recentrage")
    func trackingWantedReappliesTracking() {
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        runner.autoReads = true
        hooks.trackingWanted = true
        _ = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(hooks.trackingStuck == ["caméra coincée tête baissée"])
        #expect(runner.recenters == 0)
        #expect(camera.absoluteCommands.isEmpty)
    }

    @Test("obsbot-ai d'avant le recentrage : repli UVC 0°/0°, vérifié ; ensuite UVC directement")
    func unknownOrderFallsBackToUVC() {
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        runner.answer(.recenter, .unknownOrder)
        #expect(camera.absoluteCommands == [PanTiltPosition(pan: 0, tilt: 0)])
        scheduler.advance(by: PTZController.settleDelay)
        #expect(lines(containing: "position UVC relue 0,0° / 0,0° : recentrée").count == 1)
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.recenters == 1)
        #expect(camera.absoluteCommands.count == 2)
    }

    @Test("Repli UVC ignoré par la caméra : renvoyé deux fois au plus, puis un échec")
    func uvcFallbackResendsThenFails() {
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        camera.ignoreAbsoluteCommands = 10
        runner.answer(.recenter, .sdkError)
        scheduler.advance(by: PTZController.settleDelay * 3)
        #expect(camera.absoluteCommands.count == 1 + PTZController.maxResends)
        #expect(lines(containing: "après 3 envois").count == 1)
    }

    // MARK: - Garde-fous

    @Test("Vie privée voulue ou en cours : aucune lecture ni aucun ordre pendant 2 minutes")
    func privacyBlocksEverything() {
        asleep()
        runner.autoReads = true
        hooks.canAct = false
        let stuck = makeGuard(inUse: true)
        stuck.check(reason: "connexion d'un client")
        stuck.remoteClients = 1
        scheduler.advance(by: 120)
        #expect(runner.received.isEmpty)
    }

    @Test("Vie privée voulue entre la mise en file et le départ : la lecture ne part pas")
    func conditionRereadAtDeparture() {
        asleep()
        runner.autoReads = true
        let queue = AIOrderQueue(runner: runner)
        runner.keepsWarm = true
        runner.nativePrivacyAvailable = true
        use.isInUse = true
        let stuck = StuckCameraGuard(camera: camera, queue: queue, scheduler: scheduler, log: log.sink)
        hooks.wire(stuck)
        stuck.cameraUse = use
        queue.run(on: false) { _ in }
        stuck.check(reason: "connexion d'un client")
        hooks.canAct = false
        runner.answer(.tracking(false))
        #expect(runner.statusReads == 0)
        #expect(lines(containing: "illisible").isEmpty)
    }

    @Test("Silence de 5 s après un ordre de position : pas de lecture ; après, l'intervention")
    func quietAfterPositionOrder() {
        asleep()
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        scheduler.advance(by: 6)
        stuck.positionOrdered()
        scheduler.advance(by: 4)
        #expect(runner.statusReads == 0)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.statusReads == 1)
        #expect(runner.inFlight == .privacy(false))
    }

    @Test("Au plus une intervention par 10 s, même relancé par une connexion")
    func oneInterventionPerPeriod() {
        asleep()
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        runner.answer(.privacy(false), effect: false)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        stuck.check(reason: "connexion d'un client")
        #expect(runner.privacyOrders == [false])
        #expect(runner.statusReads == 3)
    }

    @Test("Deux échecs de suite : la note ; le premier succès l'efface")
    func twoFailuresRaiseTheNote() {
        asleep()
        runner.autoReads = true
        runner.wakeReturn = PanTiltPosition(pan: 0, tilt: 0)
        let stuck = makeGuard(inUse: true)
        for attempt in 1...2 {
            scheduler.advance(by: StuckCameraGuard.checkInterval - (scheduler.now.truncatingRemainder(dividingBy: StuckCameraGuard.checkInterval)))
            runner.answer(.privacy(false), effect: false)
            scheduler.advance(by: StuckCameraGuard.rereadDelay)
            // Un seul échec ne montre rien : la note attend le deuxième de suite.
            #expect(stuck.wakeFailed == (attempt == 2))
        }
        #expect(stuck.wakeFailed)
        #expect(hooks.changes == 1)
        #expect(lines(containing: "réveil sans effet, relu état privacy, inclinaison 85,0°").count == 2)
        // Note affichée : l'essai suivant vient une minute après la dernière intervention (t = 20 s).
        scheduler.advance(by: 20 + StuckCameraGuard.noteRetryInterval - scheduler.now)
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(!stuck.wakeFailed)
        #expect(hooks.changes == 2)
        #expect(lines(containing: "note effacée").count == 1)
    }

    @Test("Débranchement : la note s'efface, l'intervention en cours ne vaut plus")
    func unplugClearsTheNote() {
        asleep()
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        stuck.cameraPresenceChanged(false)
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(runner.statusReads == 1)
        #expect(!stuck.wakeFailed)
    }

    // MARK: - Bouton Recentrer

    @Test("Bouton, caméra endormie et suivi voulu : réveil puis recentrage quand même")
    func buttonWakesThenRecenters() {
        asleep()
        runner.autoReads = true
        runner.wakeReturn = PanTiltPosition(pan: 0, tilt: -70)
        hooks.trackingWanted = true
        let stuck = makeGuard(inUse: false)
        #expect(stuck.requestRecenter(from: 7) == nil)
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        runner.answer(.recenter)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(runner.privacyOrders == [false])
        #expect(runner.recenters == 1)
        #expect(hooks.trackingStuck.isEmpty)
        #expect(hooks.errors.isEmpty)
        #expect(lines(containing: "Recentrer : recentrage réussi").count == 1)
    }

    @Test("Bouton, caméra éveillée : recentrage direct, même hors de la pose de veille")
    func buttonRecentersAwakeCamera() {
        camera.position = PanTiltPosition(pan: 30, tilt: -20)
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        _ = stuck.requestRecenter(from: 7)
        #expect(runner.inFlight == .recenter)
        runner.answer(.recenter)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(camera.position == PanTiltPosition(pan: 0, tilt: 0))
        #expect(runner.privacyOrders.isEmpty)
    }

    @Test("Bouton sans SDK : position absolue UVC 0°/0°, vérifiée, sans aucun ordre à obsbot-ai")
    func buttonWithoutSDKUsesUVC() {
        camera.position = PanTiltPosition(pan: 30, tilt: -20)
        let stuck = StuckCameraGuard(camera: camera, queue: AIOrderQueue(runner: runner), scheduler: scheduler, log: log.sink)
        hooks.wire(stuck)
        _ = stuck.requestRecenter(from: 7)
        scheduler.advance(by: PTZController.settleDelay)
        #expect(camera.absoluteCommands == [PanTiltPosition(pan: 0, tilt: 0)])
        #expect(runner.received.isEmpty)
        #expect(lines(containing: "Recentrer : position UVC relue 0,0° / 0,0° : recentrée").count == 1)
    }

    @Test("Bouton en échec : l'erreur au client, sans la note du gardien")
    func buttonFailureGoesToClient() {
        camera.position = PanTiltPosition(pan: 30, tilt: -20)
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        _ = stuck.requestRecenter(from: 7)
        camera.failNextWrite = .ioKit(-1)
        runner.answer(.recenter, .sdkError)
        #expect(hooks.errors == ["7 uvcFailed \(RecenterFailureText.failed)"])
        #expect(!stuck.wakeFailed)
    }

    @Test("Deux échecs du bouton de suite : deux erreurs au client, jamais la note du gardien")
    func buttonFailuresNeverRaiseTheNote() {
        camera.position = PanTiltPosition(pan: 30, tilt: -20)
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        for _ in 0..<2 {
            _ = stuck.requestRecenter(from: 7)
            camera.failNextWrite = .ioKit(-1)
            runner.answer(.recenter, .sdkError)
        }
        #expect(hooks.errors.count == 2)
        #expect(!stuck.wakeFailed)
        #expect(hooks.changes == 0)
    }

    @Test("Bouton pendant une intervention du gardien : elle est abandonnée, le bouton passe")
    func buttonAbandonsGuardian() {
        asleep()
        runner.autoReads = true
        runner.wakeReturn = PanTiltPosition(pan: 0, tilt: -85)
        let stuck = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        runner.answer(.privacy(false))
        // Le bouton relit : la caméra bascule encore (état 3 jusqu'à 1,7 s), il réveille donc à son tour.
        _ = stuck.requestRecenter(from: 7)
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        runner.answer(.recenter)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(runner.privacyOrders == [false, false])
        #expect(runner.recenters == 1)
        #expect(lines(containing: "Gardien caméra : réveil réussi").isEmpty)
        #expect(lines(containing: "Recentrer : recentrage réussi").count == 1)
    }

    // MARK: - Corrections de la relecture du prototype

    @Test("I1 : une app ouvre la caméra pendant la relecture d'un réveil ; la relecture a lieu, le gardien reste vivant")
    func useStartDuringRereadKeepsGuardAlive() {
        asleep()
        runner.autoReads = true
        runner.wakeReturn = PanTiltPosition(pan: 0, tilt: 0)
        _ = makeGuard(inUse: false)
        hooksStartWithIPhone()
        runner.answer(.privacy(false))
        // go2rtc rouvre la caméra qui se réveille, pendant les 3 s de la relecture.
        use.isInUse = true
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(lines(containing: "réveil réussi").count == 1)
        // La caméra se rendort plus tard : le gardien relit et réveille encore.
        runner.state = .privacy
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.privacyOrders == [false, false])
    }

    /// Un iPhone connecté déclenche la première intervention à l'instant zéro.
    private func hooksStartWithIPhone() {
        hooks.held?.remoteClients = 1
    }

    @Test("I1 : une intervention sans réponse est relâchée après 30 s, le gardien relit de nouveau")
    func stuckInterventionIsReleased() {
        asleep()
        let stuck = makeGuard(inUse: true)
        stuck.check(reason: "connexion d'un client")
        // La lecture ne répond jamais.
        #expect(runner.inFlight == .status)
        scheduler.advance(by: StuckCameraGuard.busyLimit)
        runner.finish(.timeout)
        runner.autoReads = true
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(lines(containing: "intervention sans réponse depuis").count == 1)
        #expect(runner.statusReads >= 2)
    }

    @Test("I2 : vie privée demandée pendant le repli UVC ; aucun renvoi de 0°/0°")
    func privacyStopsUVCResends() {
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        runner.autoReads = true
        let stuck = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        camera.ignoreAbsoluteCommands = 10
        runner.answer(.recenter, .unknownOrder)
        #expect(camera.absoluteCommands.count == 1)
        hooks.canAct = false
        stuck.privacyRequested()
        scheduler.advance(by: PTZController.settleDelay * 3)
        #expect(camera.absoluteCommands.count == 1)
        #expect(lines(containing: "vie privée demandée, intervention en cours arrêtée").count == 1)
    }

    @Test("I2 : vie privée voulue entre l'envoi UVC et sa relecture, sans signal du contrôleur : pas de renvoi")
    func uvcResendRechecksPrivacy() {
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        runner.autoReads = true
        _ = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        camera.ignoreAbsoluteCommands = 10
        runner.answer(.recenter, .sdkError)
        hooks.canAct = false
        scheduler.advance(by: PTZController.settleDelay * 3)
        #expect(camera.absoluteCommands.count == 1)
    }

    @Test("I2 : bouton sans SDK pendant que le gardien n'a pas le droit d'agir : aucun ordre UVC, une erreur au client")
    func buttonWithoutSDKRespectsPrivacy() {
        let stuck = StuckCameraGuard(camera: camera, queue: AIOrderQueue(runner: runner), scheduler: scheduler, log: log.sink)
        hooks.wire(stuck)
        hooks.canAct = false
        _ = stuck.requestRecenter(from: 7)
        #expect(camera.absoluteCommands.isEmpty)
        #expect(hooks.errors == ["7 privacyActive Vie privée active : commande refusée."])
    }

    @Test("M1 : une lecture de 50 ms puis une de 10 ms ne repoussent pas le réessai à 20 s")
    func readLatencyKeepsTenSecondCadence() {
        asleep()
        let stuck = makeGuard(inUse: true)
        _ = stuck
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        scheduler.advance(by: 0.05)
        runner.answer(.status)
        runner.answer(.privacy(false), effect: false)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        runner.answer(.status)
        // Deuxième tick, 10 s après le premier : cette lecture-ci répond en 10 ms, puis le réveil.
        scheduler.advance(by: StuckCameraGuard.checkInterval - StuckCameraGuard.rereadDelay - 0.05)
        scheduler.advance(by: 0.01)
        runner.answer(.status)
        #expect(runner.privacyOrders == [false, false])
    }

    @Test("M2 : suivi voulu, caméra encore tête baissée au tick suivant : recentrage quand même")
    func trackingThatDoesNotHelpEscalates() {
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        runner.autoReads = true
        hooks.trackingWanted = true
        _ = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(hooks.trackingStuck.count == 1)
        #expect(runner.recenters == 0)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.inFlight == .recenter)
        #expect(hooks.trackingStuck.count == 1)
        #expect(lines(containing: "après la réapplication du suivi ; recentrage quand même").count == 1)
    }

    @Test("M2 : le suivi a relevé la caméra entre deux ticks : pas de recentrage, et l'épisode suivant repart du suivi")
    func trackingThatHelpsResetsEscalation() {
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        runner.autoReads = true
        hooks.trackingWanted = true
        _ = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        camera.position = PanTiltPosition(pan: 5, tilt: -10)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.recenters == 0)
        #expect(hooks.trackingStuck.count == 2)
    }

    @Test("Premier relevé de l'usage (branchement) : l'état, jamais « plus aucune » ni « commence »")
    func firstUseReadingStatesTheState() {
        _ = makeGuard(inUse: nil)
        use.isInUse = false
        use.isInUse = nil
        use.isInUse = true
        use.isInUse = false
        #expect(lines(containing: "Gardien caméra : aucune app n'utilise la caméra.").count == 1)
        #expect(lines(containing: "Gardien caméra : une app utilise la caméra ; lecture dans 3 s.").count == 1)
        #expect(lines(containing: "plus aucune app n'utilise la caméra").count == 1)
        #expect(lines(containing: "commence à utiliser").isEmpty)
    }

    @Test("Sortie de veille du Mac : l'intervention en cours est abandonnée, et une lecture part tout de suite")
    func systemWokeAbandonsThenReads() {
        asleep()
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.inFlight == .privacy(false))
        stuck.systemWoke()
        // Le réveil d'avant la veille répond : sa réponse est écartée, aucune relecture ne le suit.
        runner.answer(.privacy(false), effect: false)
        #expect(lines(containing: "sortie de veille du Mac) : caméra endormie").count == 1)
        #expect(runner.inFlight == .privacy(false))
        #expect(runner.statusReads == 2)
    }

    @Test("obsbot-ai mis à jour : le recentrage par l'utilitaire est retenté après un « ordre inconnu »")
    func utilityUpdatedRetriesRecenter() {
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        runner.autoReads = true
        let stuck = makeGuard(inUse: false)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        runner.answer(.recenter, .unknownOrder)
        scheduler.advance(by: PTZController.settleDelay)
        stuck.utilityUpdated()
        camera.position = PanTiltPosition(pan: 12, tilt: -85)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.recenters == 2)
        #expect(camera.absoluteCommands.count == 1)
    }

    @Test("Bouton avec le SDK, état illisible : aucun ordre UVC à l'aveugle, une erreur au client")
    func buttonUnreadableStateSendsNothing() {
        camera.position = PanTiltPosition(pan: 30, tilt: -20)
        runner.stateUnreadable = true
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        _ = stuck.requestRecenter(from: 7)
        #expect(camera.absoluteCommands.isEmpty)
        #expect(runner.recenters == 0)
        #expect(hooks.errors == ["7 uvcFailed \(RecenterFailureText.failed)"])
    }

    @Test("Note affichée : un essai par minute seulement, une seule ligne de journal par essai")
    func noteSlowsRetries() {
        asleep()
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        for _ in 1...2 {
            scheduler.advance(by: StuckCameraGuard.checkInterval - (scheduler.now.truncatingRemainder(dividingBy: StuckCameraGuard.checkInterval)))
            runner.answer(.privacy(false), effect: false)
            scheduler.advance(by: StuckCameraGuard.rereadDelay)
        }
        #expect(stuck.wakeFailed)
        let linesBefore = log.lines.count
        // Note posée à t = 23 s, dernière intervention à t = 20 s : rien avant t = 80 s.
        scheduler.advance(by: 80 - 0.1 - scheduler.now)
        #expect(runner.privacyOrders.count == 2)
        scheduler.advance(by: 0.1)
        #expect(runner.privacyOrders.count == 3)
        runner.answer(.privacy(false), effect: false)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(log.lines.count == linesBefore + 1)
        #expect(log.lines.last?.contains("réveil sans effet") == true)
    }

    @Test("m1 : la note s'efface quand plus personne ne se sert de la caméra")
    func noteClearsWhenUnused() {
        asleep()
        runner.autoReads = true
        let stuck = makeGuard(inUse: true)
        for _ in 1...2 {
            scheduler.advance(by: StuckCameraGuard.checkInterval - (scheduler.now.truncatingRemainder(dividingBy: StuckCameraGuard.checkInterval)))
            runner.answer(.privacy(false), effect: false)
            scheduler.advance(by: StuckCameraGuard.rereadDelay)
        }
        #expect(stuck.wakeFailed)
        use.isInUse = false
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(!stuck.wakeFailed)
        #expect(lines(containing: "plus personne ne se sert de la caméra, note effacée").count == 1)
    }
}

@Suite("Heure du journal")
struct LogTimestampTests {
    @Test("Heure locale à la seconde, en tête de ligne")
    func format() {
        let date = Date(timeIntervalSince1970: 1_796_589_051.75)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        #expect(LogTimestamp.format(date) == formatter.string(from: date))
        #expect(LogTimestamp.line("ptzd démarre.", at: date) == formatter.string(from: date) + " ptzd démarre.")
        #expect(LogTimestamp.format(date).count == 19)
    }
}
