import Foundation
import NacelleProtocol
import Testing
@testable import PTZCore

/// Le gardien et le bouton Recentrer vus par le contrôleur (spec caméra coincée § 4 et § 5) : refus, vie privée, silence
/// après le joystick, note publiée, iPhone connectés.
@MainActor
@Suite("Contrôleur : gardien et bouton Recentrer")
struct StuckCameraControllerTests {
    let camera = FakeCamera()
    let scheduler = FakeScheduler()
    let runner = FakeAIRunner()
    let store = MemoryStateStore()
    let log = LogRecorder()
    let use = FakeCameraUse()

    /// ptzd lancé avec le SDK (utilitaire gardé chaud), caméra liée, lectures servies tout de suite ; le gardien armé par
    /// le signal d'usage, comme le fait le démon.
    private func makeController(inUse: Bool = true) -> PTZController {
        runner.keepsWarm = true
        runner.nativePrivacyAvailable = true
        runner.autoReads = true
        runner.autoTrackingReads = true
        runner.attach(camera: camera, scheduler: scheduler)
        use.isInUse = inUse
        let controller = PTZController(
            camera: camera,
            scheduler: scheduler,
            ai: runner,
            store: store,
            settings: MotionSettings(),
            isObsbotCenterRunning: { false },
            focusVideo: FakeFocusVideo(camera: camera, scheduler: scheduler),
            log: log.sink
        )
        controller.setCameraUse(use)
        return controller
    }

    private func guardLines() -> [String] {
        log.lines.filter { $0.hasPrefix("Gardien caméra") }
    }

    @Test("recenter : refusé caméra absente et pendant la vie privée, sans aucun ordre")
    func recenterRefusals() {
        let controller = makeController()
        camera.isPresent = false
        #expect(controller.handle(.recenter, from: 1)?.code == .cameraAbsent)
        camera.isPresent = true
        store.state = PersistedState(privacy: true, saved: nil)
        let inPrivacy = makeController()
        #expect(inPrivacy.handle(.recenter, from: 1)?.code == .privacyActive)
        #expect(runner.recenters == 0)
        #expect(camera.absoluteCommands.isEmpty)
    }

    @Test("Vie privée native en cours, caméra endormie et utilisée : aucune intervention pendant 2 minutes")
    func privacyIsLeftAlone() {
        store.state = PersistedState(privacy: true, saved: nil, native: true)
        runner.state = .privacy
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        let controller = makeController(inUse: true)
        controller.cameraPresenceChanged(true)
        controller.clientConnected()
        controller.remoteClientsChanged(1)
        scheduler.advance(by: 120)
        #expect(!runner.privacyOrders.contains(false))
        #expect(runner.recenters == 0)
        #expect(guardLines().isEmpty)
        #expect(controller.snapshot.privacy)
    }

    @Test("Joystick vers le bas : le gardien se tait 5 s, puis recentre une caméra restée tête baissée")
    func joystickSilencesTheGuard() {
        camera.position = PanTiltPosition(pan: 0, tilt: -20)
        let controller = makeController(inUse: true)
        controller.cameraPresenceChanged(true)
        scheduler.advance(by: 6)
        #expect(controller.handle(.move(pan: 0, tilt: -1), from: 1) == nil)
        // Le geste a mené la nacelle tout en bas.
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        _ = controller.handle(.move(pan: 0, tilt: 0), from: 1)
        let reads = runner.statusReads
        scheduler.advance(by: 4)
        #expect(runner.statusReads == reads)
        #expect(runner.recenters == 0)
        scheduler.advance(by: StuckCameraGuard.checkInterval)
        #expect(runner.recenters == 1)
    }

    @Test("Deux réveils sans effet : wakeFailed publié ; un réveil réussi l'efface")
    func wakeFailedIsPublished() {
        runner.state = .privacy
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        runner.wakeReturn = PanTiltPosition(pan: 0, tilt: 0)
        let controller = makeController(inUse: true)
        var published: [Bool] = []
        controller.onStateChange = { published.append($0.wakeFailed) }
        for _ in 0..<2 {
            scheduler.advance(by: StuckCameraGuard.checkInterval - scheduler.now.truncatingRemainder(dividingBy: StuckCameraGuard.checkInterval))
            runner.answer(.privacy(false), effect: false)
            scheduler.advance(by: StuckCameraGuard.rereadDelay)
        }
        #expect(controller.snapshot.wakeFailed)
        #expect(published.last == true)
        scheduler.advance(by: 20 + StuckCameraGuard.noteRetryInterval - scheduler.now)
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(!controller.snapshot.wakeFailed)
    }

    @Test("M4 : bouton pendant la vérification de la position rétablie (vie privée finie, pas encore « libre ») : refusé")
    func recenterRefusedWhileGuardMayNotAct() {
        // Caméra peut-être en mode natif au démarrage, sans vie privée voulue : allowsTracking est faux, isActive aussi
        // vrai ; le contrôleur refuse par la vie privée, jamais en silence.
        store.state = PersistedState(privacy: false, saved: nil, native: true)
        let controller = makeController()
        #expect(controller.handle(.recenter, from: 1)?.code == .privacyActive)
        #expect(runner.recenters == 0)
    }

    @Test("I2 et M5 : vie privée demandée pendant un réveil du gardien : l'intervention s'arrête, l'entrée attend le réveil puis passe par l'ordre natif, sans UVC pendant la remontée")
    func privacyRequestStopsGuard() {
        runner.state = .privacy
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        let controller = makeController(inUse: true)
        controller.remoteClientsChanged(1)
        #expect(runner.inFlight == .privacy(false))
        _ = controller.handle(.privacy(on: true), from: 1)
        #expect(log.lines.contains { $0.contains("vie privée demandée, intervention en cours arrêtée") })
        runner.answer(.privacy(false))
        // La coupure du suivi passe, puis l'ordre natif (chemin rapide), jamais un repli −70° par UVC : l'invariant
        // « un seul pilote » de FakeCamera fait échouer le test si un ordre UVC part pendant la remontée.
        runner.answer(.tracking(false))
        #expect(runner.inFlight == .privacy(true))
        #expect(log.lines.contains { $0.contains("chemin rapide") })
        #expect(camera.absoluteCommands.isEmpty)
    }

    @Test("Un iPhone se connecte (remoteClientsChanged) : lecture tout de suite, réveil d'une caméra endormie")
    func remoteClientWakes() {
        runner.state = .privacy
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        let controller = makeController(inUse: false)
        controller.remoteClientsChanged(1)
        #expect(runner.inFlight == .privacy(false))
    }

    @Test("Bouton Recentrer par le contrôleur : réveil puis recentrage, la position relue publiée")
    func buttonThroughController() {
        runner.state = .privacy
        camera.position = PanTiltPosition(pan: 0, tilt: -85)
        runner.wakeReturn = PanTiltPosition(pan: 20, tilt: -40)
        let controller = makeController(inUse: false)
        #expect(controller.handle(.recenter, from: 3) == nil)
        runner.answer(.privacy(false))
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        runner.answer(.recenter)
        scheduler.advance(by: StuckCameraGuard.rereadDelay)
        #expect(controller.snapshot.tilt == 0)
        #expect(controller.snapshot.pan == 0)
    }
}
