import Foundation
import NacelleProtocol
import Testing
@testable import PTZCore

/// Mise au point au toucher vue du contrôleur (spec mise au point § 4 à § 6) : la caméra et le lecteur vidéo sont simulés
/// (`FakeCamera`, `FakeFocusVideo` : netteté d'un pic gaussien, retard de 330 ms), le temps est celui de `FakeScheduler`.
/// Chaque scénario nomme le fait qui arrive en dernier.
@MainActor
@Suite("Mise au point au toucher : contrôleur")
struct FocusControllerTests {
    let camera = FakeCamera()
    let scheduler = FakeScheduler()
    let runner = FakeAIRunner()
    let store = MemoryStateStore()
    let log = LogRecorder()
    let errors = ClientErrorBox()
    let video: FakeFocusVideo

    init() {
        runner.attach(camera: camera, scheduler: scheduler)
        runner.nativePrivacyAvailable = true
        video = FakeFocusVideo(camera: camera, scheduler: scheduler)
    }

    /// Caméra branchée, ptzd démarré, suivi IA déjà coupé (la vie privée ne commence par aucune coupure).
    private func ready(clients: Int = 1) -> PTZController {
        camera.position = PanTiltPosition(pan: 12, tilt: 4)
        let controller = PTZController(
            camera: camera,
            scheduler: scheduler,
            ai: runner,
            store: store,
            settings: MotionSettings(),
            isObsbotCenterRunning: { false },
            focusVideo: video,
            log: log.sink
        )
        controller.onClientError = { [errors] in errors.values.append(($0, $1, $2)) }
        controller.start()
        controller.cameraPresenceChanged(true)
        if camera.isPresent {
            _ = controller.handle(.aiTracking(on: false), from: 1)
            runner.answer(.tracking(false))
        }
        if clients > 0 {
            controller.remoteClientsChanged(clients)
            // Le lecteur est ouvert et livre ses images.
            scheduler.advance(by: 1)
        }
        return controller
    }

    private func orders(since start: Int) -> [FocusCommand] {
        Array(camera.focusCommands.dropFirst(start))
    }

    private func valueOrders(since start: Int) -> [Int] {
        orders(since: start).compactMap { if case let .value(value) = $0 { value } else { nil } }
    }

    private func lockedValue(_ controller: PTZController) throws -> Double {
        guard case let .locked(value)? = controller.snapshot.focus else {
            Issue.record("mise au point non verrouillée : \(String(describing: controller.snapshot.focus))")
            throw CancellationError()
        }
        return value
    }

    /// Un appui au point donné, puis le temps d'un balayage complet.
    private func lock(_ controller: PTZController) throws {
        #expect(controller.handle(.focusAt(x: 0.3, y: 0.7), from: 1) == nil)
        scheduler.advance(by: 3)
        _ = try lockedValue(controller)
    }

    private func enterPrivacy(_ controller: PTZController) {
        runner.autoReads = true
        _ = controller.handle(.privacy(on: true), from: 1)
        runner.answer(.privacy(true))
        scheduler.advance(by: FakeAIRunner.descentTime + 0.1)
    }

    // MARK: - Démarrage, recherche, verrou

    @Test("Au démarrage de ptzd, l'autofocus est remis : l'ordre part, état auto")
    func startupSetsAuto() {
        camera.focusAuto = false
        camera.focusValue = 60
        let controller = ready(clients: 0)
        #expect(camera.focusCommands.first == .auto(true))
        #expect(camera.focusAuto)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("Au démarrage sans caméra : aucun ordre, indisponible (noCamera)")
    func startupWithoutCamera() {
        camera.isPresent = false
        let controller = ready(clients: 0)
        #expect(camera.focusCommands.isEmpty)
        #expect(controller.snapshot.focus == .unavailable(.noCamera))
    }

    @Test("Un appui : searching, puis locked(0.40) ; ordres auto(false) puis value(40) en dernier ; une ligne de journal")
    func focusAtLocks() throws {
        let controller = ready()
        let start = camera.focusCommands.count
        #expect(controller.handle(.focusAt(x: 0.3, y: 0.7), from: 1) == nil)
        #expect(controller.snapshot.focus == .searching)
        #expect(video.point == FocusPoint(x: 0.3, y: 0.7))
        scheduler.advance(by: 3)
        let value = try lockedValue(controller)
        // En réglages entiers, à ±3 comme le balayage (un écart de 0,02 en flottant peut dépasser 0,02).
        #expect((37...43).contains(Int((value * 100).rounded())))
        let final = Int((value * 100).rounded())
        #expect(Array(orders(since: start).suffix(2)) == [.auto(false), .value(final)])
        #expect(camera.focusValue == final)
        #expect(!camera.focusAuto)
        #expect(errors.values.isEmpty)
        #expect(log.lines.filter { $0.contains("Mise au point au toucher") }.count == 1)
    }

    @Test("Lecteur fermé : il s'ouvre, et le balayage ne part qu'à la première image")
    func focusAtColdOpensReader() throws {
        let controller = ready(clients: 0)
        let start = camera.focusCommands.count
        #expect(!video.isOpen)
        #expect(controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1) == nil)
        #expect(video.isOpen)
        #expect(video.openCount == 1)
        scheduler.advance(by: 0.5)
        #expect(controller.snapshot.focus == .searching)
        #expect(orders(since: start).isEmpty)
        scheduler.advance(by: 0.3)
        #expect(valueOrders(since: start).first == 0)
        scheduler.advance(by: 3)
        _ = try lockedValue(controller)
    }

    @Test("Aucune image en 3 s : unavailable(videoStopped), autofocus remis, uvcFailed avec le texte partagé")
    func noFrames() {
        video.delivers = false
        let controller = ready(clients: 0)
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 7)
        scheduler.advance(by: 2.9)
        #expect(controller.snapshot.focus == .searching)
        #expect(errors.values.isEmpty)
        scheduler.advance(by: 0.2)
        #expect(controller.snapshot.focus == .unavailable(.videoStopped))
        #expect(camera.focusCommands.last == .auto(true))
        #expect(camera.focusAuto)
        #expect(errors.values.count == 1)
        #expect(errors.values.first?.0 == 7)
        #expect(errors.values.first?.1 == .uvcFailed)
        #expect(errors.values.first?.2 == FocusFailureText.videoStopped)
    }

    @Test("Zone sans détail : unavailable(noDetail), autofocus remis, texte partagé")
    func flatZone() {
        video.constantSharpness = 30
        let controller = ready()
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 3)
        #expect(controller.snapshot.focus == .unavailable(.noDetail))
        #expect(camera.focusCommands.last == .auto(true))
        #expect(errors.values.map(\.2) == [FocusFailureText.noDetail])
        #expect(errors.values.first?.1 == .uvcFailed)
    }

    @Test("Un second appui à mi-balayage gagne : aucun ordre de la première recherche ensuite, résultat de la seconde")
    func newPointWins() throws {
        let controller = ready()
        let start = camera.focusCommands.count
        _ = controller.handle(.focusAt(x: 0.2, y: 0.2), from: 1)
        scheduler.advance(by: 0.5)
        let before = valueOrders(since: start).count
        #expect(before > 3)
        video.peak = 60
        _ = controller.handle(.focusAt(x: 0.8, y: 0.8), from: 2)
        #expect(video.point == FocusPoint(x: 0.8, y: 0.8))
        scheduler.advance(by: 3)
        let all = valueOrders(since: start)
        let second = Array(all.dropFirst(before))
        let value = try lockedValue(controller)
        let final = Int((value * 100).rounded())
        // La seconde recherche repart de 0 sans qu'aucun ordre de la première ne s'y glisse.
        #expect(second == Array(stride(from: 0, through: 100, by: FocusSweep.step)) + [final])
        #expect((57...63).contains(Int((value * 100).rounded())))
        #expect(errors.values.isEmpty)
    }

    // MARK: - Manuel, auto

    @Test("Le manuel remplace le verrou : auto(false) puis value(25), état manual(0.25)")
    func manualReplacesLock() throws {
        let controller = ready()
        try lock(controller)
        let start = camera.focusCommands.count
        #expect(controller.handle(.focusManual(value: 0.25), from: 1) == nil)
        #expect(orders(since: start) == [.auto(false), .value(25)])
        #expect(controller.snapshot.focus == .manual(0.25))
    }

    @Test("Le manuel annule la recherche en cours : plus aucun ordre du balayage")
    func manualCancelsSearch() {
        let controller = ready()
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 0.5)
        _ = controller.handle(.focusManual(value: 0.8), from: 1)
        let count = camera.focusCommands.count
        scheduler.advance(by: 3)
        #expect(camera.focusCommands.count == count)
        #expect(camera.focusCommands.last == .value(80))
        #expect(controller.snapshot.focus == .manual(0.8))
    }

    @Test("L'autofocus efface le verrou : auto(true) en dernier, état auto")
    func autoClearsLock() throws {
        let controller = ready()
        try lock(controller)
        #expect(controller.handle(.focusAuto, from: 1) == nil)
        #expect(camera.focusCommands.last == .auto(true))
        #expect(camera.focusAuto)
        #expect(controller.snapshot.focus == .auto)
    }

    // MARK: - Refus, vie privée

    @Test("Caméra absente : cameraAbsent, aucun ordre")
    func refusedWithoutCamera() {
        camera.isPresent = false
        let controller = ready()
        #expect(controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)?.code == .cameraAbsent)
        #expect(controller.handle(.focusManual(value: 0.5), from: 1)?.code == .cameraAbsent)
        #expect(controller.handle(.focusAuto, from: 1)?.code == .cameraAbsent)
        #expect(camera.focusCommands.isEmpty)
    }

    @Test("Vie privée en cours : privacyActive, aucun ordre à la caméra")
    func refusedDuringPrivacy() {
        let controller = ready()
        enterPrivacy(controller)
        let count = camera.focusCommands.count
        #expect(controller.snapshot.focus == .unavailable(.privacy))
        #expect(controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)?.code == .privacyActive)
        #expect(controller.handle(.focusManual(value: 0.5), from: 1)?.code == .privacyActive)
        #expect(controller.handle(.focusAuto, from: 1)?.code == .privacyActive)
        scheduler.advance(by: 12)
        #expect(camera.focusCommands.count == count)
        #expect(controller.snapshot.focus == .unavailable(.privacy))
    }

    @Test("Entrée en vie privée en plein balayage : recherche annulée, auto(true) avant tout ordre de vie privée")
    func privacyDuringSearch() {
        let controller = ready()
        runner.autoReads = true
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 0.5)
        #expect(controller.snapshot.focus == .searching)
        #expect(runner.privacyOrders.isEmpty)
        _ = controller.handle(.privacy(on: true), from: 1)
        // L'ordre de vie privée est parti ; l'autofocus avait été remis avant lui.
        #expect(runner.privacyOrders == [true])
        #expect(camera.focusCommands.last == .auto(true))
        #expect(camera.focusAuto)
        #expect(controller.snapshot.focus == .unavailable(.privacy))
        let count = camera.focusCommands.count
        runner.answer(.privacy(true))
        scheduler.advance(by: FakeAIRunner.descentTime + 3)
        #expect(camera.focusCommands.count == count)
        #expect(errors.values.isEmpty)
    }

    @Test("Fin de la vie privée : état auto, la caméra est relue")
    func privacyEndsRereads() {
        let controller = ready()
        enterPrivacy(controller)
        #expect(controller.snapshot.focus == .unavailable(.privacy))
        runner.autoReads = true
        _ = controller.handle(.privacy(on: false), from: 1)
        runner.answer(.privacy(false))
        scheduler.advance(by: FakeAIRunner.wakeStateTime + PrivacyReconciler.pollInterval + PrivacyReconciler.riseMargin)
        scheduler.advance(by: 5)
        #expect(!controller.snapshot.privacy)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("Fin de la vie privée sur une caméra restée en manuel : manual avec la valeur lue")
    func privacyEndsFindsManual() {
        let controller = ready()
        enterPrivacy(controller)
        camera.focusAuto = false
        camera.focusValue = 30
        runner.autoReads = true
        _ = controller.handle(.privacy(on: false), from: 1)
        runner.answer(.privacy(false))
        scheduler.advance(by: FakeAIRunner.wakeStateTime + PrivacyReconciler.pollInterval + PrivacyReconciler.riseMargin)
        #expect(controller.snapshot.focus == .manual(0.30))
    }

    // MARK: - 30 s sans iPhone

    @Test("Le dernier iPhone part : au bout de 30 s, auto(true) et lecteur fermé")
    func lastIPhoneLeaves() throws {
        let controller = ready()
        try lock(controller)
        controller.remoteClientsChanged(0)
        scheduler.advance(by: 29)
        #expect(controller.snapshot.focus != .auto)
        #expect(video.isOpen)
        scheduler.advance(by: 1.1)
        #expect(controller.snapshot.focus == .auto)
        #expect(camera.focusCommands.last == .auto(true))
        #expect(camera.focusAuto)
        #expect(!video.isOpen)
    }

    @Test("Un iPhone revient en 20 s : toujours verrouillé 30 s plus tard, lecteur ouvert")
    func iphoneReturnsInTime() throws {
        let controller = ready()
        try lock(controller)
        let locked = controller.snapshot.focus
        let count = camera.focusCommands.count
        controller.remoteClientsChanged(0)
        scheduler.advance(by: 20)
        controller.remoteClientsChanged(1)
        scheduler.advance(by: 30)
        #expect(controller.snapshot.focus == locked)
        #expect(video.isOpen)
        #expect(camera.focusCommands.count == count)
    }

    @Test("Sans iPhone, en auto : le lecteur se ferme après 30 s, aucun ordre")
    func zeroAtStartWithoutLock() {
        let controller = ready()
        let count = camera.focusCommands.count
        controller.remoteClientsChanged(0)
        scheduler.advance(by: 29)
        #expect(video.isOpen)
        scheduler.advance(by: 1.1)
        #expect(!video.isOpen)
        #expect(camera.focusCommands.count == count)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("Appui sans iPhone : verrouillé, puis 30 s plus tard autofocus remis et lecteur fermé")
    func lockWithoutIPhoneExpires() throws {
        let controller = ready(clients: 0)
        try lock(controller)
        #expect(video.isOpen)
        scheduler.advance(by: 31)
        #expect(controller.snapshot.focus == .auto)
        #expect(camera.focusCommands.last == .auto(true))
        #expect(!video.isOpen)
    }

    // MARK: - Relecture

    @Test("La caméra verrouillée reprend l'autofocus d'elle-même : auto publié en 10 s au plus, journal")
    func cameraRevertedToAuto() throws {
        let controller = ready()
        try lock(controller)
        // Une caméra restée en manuel ne change rien aux relectures qui passent.
        scheduler.advance(by: 25)
        _ = try lockedValue(controller)
        camera.revertToAuto()
        scheduler.advance(by: 10.1)
        #expect(controller.snapshot.focus == .auto)
        #expect(log.lines.contains("La caméra a repris l'autofocus."))
    }

    @Test("En manuel, la relecture tombe 10 s après l'ordre, pas avant")
    func rereadIntervalIsTenSeconds() {
        let controller = ready()
        _ = controller.handle(.focusManual(value: 0.5), from: 1)
        camera.revertToAuto()
        scheduler.advance(by: 9.9)
        #expect(controller.snapshot.focus == .manual(0.5))
        scheduler.advance(by: 0.2)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("Une relecture qui échoue garde l'état ; la suivante le corrige")
    func rereadFailureKeepsState() throws {
        let controller = ready()
        try lock(controller)
        let locked = controller.snapshot.focus
        camera.revertToAuto()
        camera.failFocusReads = true
        scheduler.advance(by: 10.1)
        #expect(controller.snapshot.focus == locked)
        camera.failFocusReads = false
        scheduler.advance(by: 10)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("Débranchement : indisponible (noCamera) ; branchement : relecture, auto")
    func presenceChangeRereads() throws {
        let controller = ready()
        try lock(controller)
        camera.isPresent = false
        controller.cameraPresenceChanged(false)
        #expect(controller.snapshot.focus == .unavailable(.noCamera))
        #expect(!video.isOpen)
        camera.isPresent = true
        camera.revertToAuto()
        controller.cameraPresenceChanged(true)
        #expect(controller.snapshot.focus == .auto)
        #expect(video.isOpen)
    }

    @Test("Branchement d'une caméra restée en manuel : manual avec la valeur lue")
    func presenceFindsManual() {
        let controller = ready()
        camera.isPresent = false
        controller.cameraPresenceChanged(false)
        camera.isPresent = true
        camera.focusAuto = false
        camera.focusValue = 70
        controller.cameraPresenceChanged(true)
        #expect(controller.snapshot.focus == .manual(0.70))
    }

    @Test("Sortie de veille : la caméra est relue tout de suite")
    func wakeRereads() throws {
        let controller = ready()
        try lock(controller)
        camera.revertToAuto()
        controller.systemWoke()
        #expect(controller.snapshot.focus == .auto)
    }

    // MARK: - Arrêt

    @Test("Arrêt de ptzd en plein balayage : auto(true) en dernier ordre, plus rien ensuite, lecteur fermé")
    func shutdownSetsAuto() {
        let controller = ready()
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 0.5)
        controller.shutdown()
        #expect(camera.focusCommands.last == .auto(true))
        let count = camera.focusCommands.count
        scheduler.advance(by: 5)
        #expect(camera.focusCommands.count == count)
        #expect(!video.isOpen)
    }

    @Test("Arrêt de ptzd verrouillé : auto(true)")
    func shutdownAfterLock() throws {
        let controller = ready()
        try lock(controller)
        controller.shutdown()
        #expect(camera.focusCommands.last == .auto(true))
        #expect(camera.focusAuto)
    }

    // MARK: - Autofocus refusé : jamais publié sans que la caméra le dise, réessayé (correction 1, I1 à I3)

    /// Aucune lecture de l'état publié ne doit dire « auto » alors que la caméra est en manuel.
    private func expectNeverAutoWhileManual(_ controller: PTZController, seconds: Int) {
        for _ in 0..<seconds {
            if controller.snapshot.focus == .auto {
                #expect(camera.focusAuto, "état publié auto alors que la caméra est restée en manuel")
            }
            scheduler.advance(by: 1)
        }
    }

    @Test("Autofocus refusé après un verrou : jamais publié auto tant que la caméra est en manuel ; réessayé à 10 s, puis auto")
    func autoRefusedIsNotPublished() throws {
        let controller = ready()
        try lock(controller)
        camera.refuseAutoOn = true
        #expect(controller.handle(.focusAuto, from: 1)?.code == .uvcFailed)
        #expect(controller.snapshot.focus != .auto)
        expectNeverAutoWhileManual(controller, seconds: 9)
        #expect(!camera.focusAuto)
        camera.refuseAutoOn = false
        scheduler.advance(by: 10.1)
        #expect(camera.focusAuto)
        #expect(camera.focusCommands.last == .auto(true))
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("30 s sans iPhone, autofocus refusé : jamais publié auto sans la caméra, réessayé, puis auto")
    func idleAutoRefusedRetries() throws {
        let controller = ready(clients: 0)
        try lock(controller)
        camera.refuseAutoOn = true
        scheduler.advance(by: 31)
        #expect(!camera.focusAuto)
        #expect(controller.snapshot.focus != .auto)
        expectNeverAutoWhileManual(controller, seconds: 9)
        camera.refuseAutoOn = false
        scheduler.advance(by: 10.1)
        #expect(camera.focusAuto)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("30 s sans iPhone, verrou rendu à l'autofocus : une ligne au journal")
    func idleExpiredLogs() throws {
        let controller = ready(clients: 0)
        try lock(controller)
        scheduler.advance(by: 31)
        #expect(camera.focusAuto)
        #expect(log.lines.filter { $0 == "Mise au point : 30 s sans iPhone, autofocus remis." }.count == 1)
    }

    @Test("30 s sans iPhone, autofocus refusé : la ligne dit qu'il n'est pas remis")
    func idleExpiredRefusedLogs() throws {
        let controller = ready(clients: 0)
        try lock(controller)
        camera.refuseAutoOn = true
        scheduler.advance(by: 31)
        #expect(log.lines.contains("Mise au point : 30 s sans iPhone, autofocus non remis, nouvel essai à la relecture."))
        #expect(!log.lines.contains("Mise au point : 30 s sans iPhone, autofocus remis."))
    }

    @Test("30 s sans iPhone, état déjà auto (lecteur seul fermé) : aucune ligne")
    func idleExpiredSilentWhenAuto() {
        let controller = ready(clients: 1)
        controller.remoteClientsChanged(0)
        scheduler.advance(by: 31)
        #expect(controller.snapshot.focus == .auto)
        #expect(!video.isOpen)
        #expect(!log.lines.contains { $0.contains("30 s sans iPhone") })
    }

    @Test("Balayage raté sur une zone plate : la ligne porte le vrai nombre de mesures")
    func failedSweepLogsMeasures() throws {
        video.constantSharpness = 30
        let controller = ready()
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 3)
        let line = try #require(log.lines.first { $0.contains("échec (noDetail)") })
        let words = line.split(separator: " ")
        let index = try #require(words.firstIndex(of: "mesures,"))
        let measures = try #require(Int(words[index - 1]))
        #expect(measures > 0)
    }

    @Test("Ordre refusé en plein balayage, puis autofocus refusé : pas de auto publié avant la relecture, puis réessai")
    func abortRefusalRetries() {
        let controller = ready()
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 0.5)
        #expect(controller.snapshot.focus == .searching)
        camera.failNextWrite = .ioKit(-536870212)
        camera.refuseAutoOn = true
        scheduler.advance(by: 0.2)
        #expect(errors.values.map(\.1) == [.uvcFailed])
        #expect(!camera.focusAuto)
        #expect(controller.snapshot.focus != .auto)
        #expect(controller.snapshot.focus != .searching)
        expectNeverAutoWhileManual(controller, seconds: 9)
        camera.refuseAutoOn = false
        scheduler.advance(by: 10.1)
        #expect(camera.focusAuto)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("Démarrage avec la caméra pas encore ouverte, restée en manuel : au branchement, auto(true) part, état auto")
    func startWithCameraNotYetOpen() {
        camera.isPresent = false
        camera.focusAuto = false
        camera.focusValue = 55
        let controller = ready(clients: 0)
        #expect(camera.focusCommands.isEmpty)
        #expect(controller.snapshot.focus == .unavailable(.noCamera))
        camera.isPresent = true
        controller.cameraPresenceChanged(true)
        #expect(camera.focusCommands.contains(.auto(true)))
        #expect(camera.focusAuto)
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("Ordre refusé en plein balayage sans iPhone : 30 s plus tard, le lecteur est fermé")
    func abortWithoutIPhoneClosesReader() {
        let controller = ready(clients: 0)
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 1.0)
        #expect(controller.snapshot.focus == .searching)
        camera.failNextWrite = .ioKit(-536870212)
        scheduler.advance(by: 0.3)
        #expect(controller.snapshot.focus == .auto)
        #expect(video.isOpen)
        scheduler.advance(by: 31)
        #expect(!video.isOpen)
    }

    // MARK: - Mineurs de la relecture (M2, M3, M5)

    @Test("Lecteur ouvert mais muet : aucun ordre de balayage avant videoStopped")
    func mutedOpenReaderDoesNotSweep() {
        video.delivers = false
        let controller = ready(clients: 1)
        #expect(video.isOpen)
        let start = camera.focusCommands.count
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 2.9)
        #expect(valueOrders(since: start).isEmpty)
        #expect(controller.snapshot.focus == .searching)
        scheduler.advance(by: 0.2)
        #expect(controller.snapshot.focus == .unavailable(.videoStopped))
    }

    @Test("Après un échec où ptzd a remis l'autofocus, la relecture ne journalise pas « La caméra a repris l'autofocus »")
    func failureDoesNotLogCameraResumed() {
        video.constantSharpness = 30
        let controller = ready()
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 3)
        #expect(controller.snapshot.focus == .unavailable(.noDetail))
        scheduler.advance(by: 10.1)
        #expect(controller.snapshot.focus == .auto)
        #expect(!log.lines.contains("La caméra a repris l'autofocus."))
    }

    @Test("Vie privée : le lecteur se ferme à l'entrée et se rouvre à la sortie quand un iPhone est connecté")
    func privacyClosesAndReopensReader() {
        let controller = ready()
        #expect(video.isOpen)
        enterPrivacy(controller)
        #expect(!video.isOpen)
        runner.autoReads = true
        _ = controller.handle(.privacy(on: false), from: 1)
        runner.answer(.privacy(false))
        scheduler.advance(by: FakeAIRunner.wakeStateTime + PrivacyReconciler.pollInterval + PrivacyReconciler.riseMargin)
        scheduler.advance(by: 5)
        #expect(!controller.snapshot.privacy)
        #expect(video.isOpen)
    }

    // MARK: - Constats de la relecture finale (F1, F3, F4, F6, F7)

    private func leavePrivacy(_ controller: PTZController) {
        runner.autoReads = true
        _ = controller.handle(.privacy(on: false), from: 1)
        runner.answer(.privacy(false))
        scheduler.advance(by: FakeAIRunner.wakeStateTime + PrivacyReconciler.pollInterval + PrivacyReconciler.riseMargin)
    }

    @Test("F1 : démarrage, auto(true) refusé et lecture en échec : 10 s plus tard l'état suit la caméra, puis auto(true) repart")
    func startRefusedAndUnreadableRetries() {
        camera.focusAuto = false
        camera.focusValue = 55
        camera.refuseAutoOn = true
        camera.failFocusReads = true
        let controller = ready(clients: 0)
        #expect(!camera.focusAuto)
        scheduler.advance(by: 5)
        #expect(!camera.focusAuto)
        // La lecture revient, l'ordre reste refusé : l'état dit ce que la caméra fait, jamais « auto ».
        camera.failFocusReads = false
        scheduler.advance(by: 5.1)
        #expect(controller.snapshot.focus == .manual(0.55))
        expectNeverAutoWhileManual(controller, seconds: 9)
        // L'ordre repart une fois accepté.
        camera.refuseAutoOn = false
        scheduler.advance(by: 10.1)
        #expect(camera.focusAuto)
        #expect(camera.focusCommands.last == .auto(true))
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("F1 : sortie de vie privée, auto(true) refusé à l'entrée et lecture en échec : 10 s plus tard auto(true) repart")
    func privacyEndUnreadableRetries() throws {
        let controller = ready()
        try lock(controller)
        camera.refuseAutoOn = true
        enterPrivacy(controller)
        #expect(controller.snapshot.focus == .unavailable(.privacy))
        #expect(!camera.focusAuto)
        camera.failFocusReads = true
        leavePrivacy(controller)
        scheduler.advance(by: 5)
        #expect(!controller.snapshot.privacy)
        #expect(!camera.focusAuto)
        camera.failFocusReads = false
        camera.refuseAutoOn = false
        scheduler.advance(by: 10.1)
        #expect(camera.focusAuto)
        #expect(camera.focusCommands.last == .auto(true))
        #expect(controller.snapshot.focus == .auto)
    }

    @Test("F1 : entrée en vie privée alors que l'état est auto mais l'ordre encore en attente : auto(true) repart à l'entrée")
    func privacyRequestedSendsPendingAuto() {
        camera.focusAuto = false
        camera.focusValue = 40
        camera.refuseAutoOn = true
        camera.failFocusReads = true
        let controller = ready(clients: 0)
        // L'état publié est resté « auto » (rien n'a pu être lu), l'ordre est toujours attendu.
        #expect(!camera.focusAuto)
        camera.refuseAutoOn = false
        let start = camera.focusCommands.count
        enterPrivacy(controller)
        #expect(orders(since: start).first == .auto(true))
        #expect(camera.focusAuto)
    }

    @Test("F3 : un iPhone qui se connecte pendant la vie privée ne rouvre pas le lecteur ; à la sortie, il s'ouvre")
    func readerStaysClosedDuringPrivacy() {
        let controller = ready(clients: 0)
        enterPrivacy(controller)
        #expect(!video.isOpen)
        controller.remoteClientsChanged(1)
        #expect(!video.isOpen)
        leavePrivacy(controller)
        scheduler.advance(by: 5)
        #expect(!controller.snapshot.privacy)
        #expect(video.isOpen)
    }

    @Test("F4 : entrée en vie privée annulée (sans SDK, inclinaison refusée) : la mise au point ne reste pas « privacy »")
    func cancelledPrivacyEntryFreesFocus() {
        let controller = ready()
        runner.nativePrivacyAvailable = false
        camera.failNextWrite = .ioKit(-536870212)
        #expect(controller.handle(.privacy(on: true), from: 1) != nil)
        #expect(!controller.snapshot.privacy)
        #expect(controller.snapshot.focus != .unavailable(.privacy))
        #expect(video.isOpen)
        // Le prochain appui part : la mise au point répond de nouveau.
        #expect(controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1) == nil)
    }

    @Test("F6 : une valeur relue hors de 0…100 est bornée : manual(1.0)")
    func rereadValueIsClamped() {
        camera.focusAuto = false
        camera.focusValue = 127
        camera.refuseAutoOn = true
        let controller = ready(clients: 0)
        #expect(controller.snapshot.focus == .manual(1.0))
    }

    @Test("F7 : débranchement en pleine recherche : une ligne d'issue « échec (caméra débranchée) »")
    func unplugDuringSearchLogs() {
        let controller = ready()
        _ = controller.handle(.focusAt(x: 0.5, y: 0.5), from: 1)
        scheduler.advance(by: 0.5)
        #expect(controller.snapshot.focus == .searching)
        camera.isPresent = false
        controller.cameraPresenceChanged(false)
        let lines = log.lines.filter { $0.hasPrefix("Mise au point au toucher : point") }
        #expect(lines.count == 1)
        #expect(lines.first?.contains("échec (caméra débranchée)") == true)
    }

    @Test("F7 : débranchement sans recherche : aucune ligne de recherche")
    func unplugWithoutSearchLogsNothing() {
        let controller = ready()
        camera.isPresent = false
        controller.cameraPresenceChanged(false)
        #expect(log.lines.filter { $0.hasPrefix("Mise au point au toucher : point") }.isEmpty)
    }
}
