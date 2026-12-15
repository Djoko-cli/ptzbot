import CryptoKit
import Foundation
import NacelleProtocol
import Testing
@testable import Nacelle

@MainActor
@Suite("Modèle de l'app")
struct AppModelTests {
    let transports = FakeTransports()
    let scheduler = FakeScheduler()
    let defaults = UserDefaults(suiteName: "nacelle-appmodel-\(UUID().uuidString)")!
    let complete = ConnectionSettings(host: "mac.exemple.ts.net")

    private func makeModel() -> AppModel {
        let transports = transports
        let keys = FakeKeyStore()
        keys.key = SoftwareDeviceKey(key: P256.Signing.PrivateKey())
        return AppModel(
            store: SettingsStore(defaults: defaults),
            ptz: PTZClient(
                makeTransport: { _ in transports.make() },
                browser: FakeBrowser(),
                keys: keys,
                pairingRecord: PairingRecord(defaults: defaults),
                scheduler: scheduler
            ),
            video: VideoSession(scheduler: scheduler, audioDevice: PlayoutAudioDevice()),
            scheduler: scheduler,
            recording: RecordingServices(
                makeRecorder: { FakeClipRecorder() },
                photos: FakePhotoSaver(),
                files: RecordingFiles(directory: FileManager.default.temporaryDirectory.appendingPathComponent("nacelle-none-\(UUID().uuidString)")) { _ in false },
                freeSpace: { .max },
                background: FakeBackgroundTasks(),
                now: { Date() }
            ),
            speech: .fake()
        )
    }

    /// Ports des connexions ouvertes vers le nom Tailscale.
    private var openedPorts: [Int?] {
        transports.all.flatMap(\.opened).compactMap { if case let .url(url) = $0 { url.port } else { nil } }
    }

    @Test("Champ vide : connexion lancée quand même (Bonjour) ; une adresse saisie reconnecte tout de suite")
    func emptyField() {
        let model = makeModel()
        model.activate()
        #expect(model.isActive)
        #expect(openedPorts.isEmpty)
        #expect(model.bannerText == "Connexion…")
        model.settings = complete
        #expect(openedPorts.count == 1)
        model.deactivate()
    }

    @Test("Appairage par QR : l'adresse du Mac va dans le champ vide, sans reconnexion")
    func addressRemembered() throws {
        let model = makeModel()
        model.activate()
        let link = try #require(PairingLink(string: "nacelle://pair?v=1&id=1a2b3c4d&k=BQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQU&h=192.168.0.10&p=1990"))
        model.pair(with: link)
        let transport = try #require(transports.last)
        transport.remoteAddress = "192.0.2.30"
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.challenge(nonce: Data(count: 32)))))
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.paired(deviceID: "x", lanKey: Data(count: 32)))))
        #expect(model.settings.host == "192.0.2.30")
        #expect(model.settings.ptzdPort == 1990)
        #expect(SettingsStore(defaults: defaults).load() == ConnectionSettings(host: "192.0.2.30", ptzdPort: 1990))
        #expect(transport.closeCount == 0)
        #expect(transports.all.count == 1)
        model.deactivate()
    }

    @Test("Écran d'appairage : tant que l'iPhone n'est pas appairé ; « Appairage… », puis « QR code refusé »")
    func pairingScreen() throws {
        let model = makeModel()
        model.activate()
        #expect(model.needsPairing)
        #expect(model.pairingStatus == nil)
        let link = try #require(PairingLink(string: "nacelle://pair?v=1&id=1a2b3c4d&k=BQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQU&h=192.168.0.10&p=1985"))
        model.pair(with: link)
        #expect(model.pairingStatus == "Appairage…")
        let transport = try #require(transports.last)
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.challenge(nonce: Data(count: 32)))))
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.error(code: .pairingClosed, message: "x"))))
        #expect(model.pairingStatus == "QR code refusé : relancez l'appairage sur le Mac")
        #expect(model.needsPairing)
        model.pair(with: link)
        let second = try #require(transports.last)
        second.emit(.message(try NacelleCodec.encode(ServerMessage.challenge(nonce: Data(count: 32)))))
        second.emit(.message(try NacelleCodec.encode(ServerMessage.paired(deviceID: "x", lanKey: Data(count: 32)))))
        #expect(!model.needsPairing)
        #expect(model.pairingStatus == nil)
        model.deactivate()
    }

    @Test("Appairage par QR : un champ déjà rempli n'est pas modifié")
    func addressKept() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let link = try #require(PairingLink(string: "nacelle://pair?v=1&id=1a2b3c4d&k=BQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQU&h=192.168.0.10&p=1985"))
        model.pair(with: link)
        let transport = try #require(transports.last)
        transport.remoteAddress = "192.0.2.30"
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.challenge(nonce: Data(count: 32)))))
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.paired(deviceID: "x", lanKey: Data(count: 32)))))
        #expect(model.settings == complete)
        model.deactivate()
    }

    @Test("Déjà actif : un nouveau passage au premier plan ne relance rien")
    func activateIsIdempotent() {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        model.activate()
        #expect(openedPorts.count == 1)
        model.deactivate()
    }

    @Test("En arrière-plan, de nouveaux réglages sont enregistrés sans connecter")
    func settingsInBackground() {
        let model = makeModel()
        model.activate()
        model.deactivate()
        model.settings = complete
        #expect(openedPorts.isEmpty)
        #expect(SettingsStore(defaults: defaults).load() == complete)
    }

    @Test("Réglages modifiés une fois connecté : reconnexion à la nouvelle adresse")
    func settingsChangeReconnects() {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        model.settings = ConnectionSettings(host: "mac.exemple.ts.net", ptzdPort: 1999)
        #expect(openedPorts == [1985, 1999])
        model.deactivate()
    }

    /// Connexion authentifiée par la dernière connexion ouverte, puis cet état de ptzd.
    private func connect(privacy: Bool) throws -> FakeTransport {
        let transport = try #require(transports.last)
        transport.emit(.opened)
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.challenge(nonce: Data(count: 32)))))
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.authenticated)))
        try send(privacy: privacy, on: transport)
        return transport
    }

    private func send(
        privacy: Bool,
        aiTracking: AITracking = .unknown,
        control: ControlState = .ready,
        autoExposure: AutoExposure? = nil,
        camera: CameraPresence = .connected,
        focus: FocusState? = nil,
        pan: Double? = 0,
        tilt: Double? = 0,
        on transport: FakeTransport
    ) throws {
        let snapshot = StateSnapshot(
            camera: camera, control: control, privacy: privacy, pan: pan, tilt: tilt, zoom: 0, moving: false,
            aiTracking: aiTracking, autoExposure: autoExposure, focus: focus
        )
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.state(snapshot))))
    }

    @Test("QR refusé alors que l'iPhone est appairé : avis 5 s dans le bandeau, puis le bandeau normal")
    func refusedQRNotice() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        _ = try connect(privacy: false)
        let link = try #require(PairingLink(string: "nacelle://pair?v=1&id=1a2b3c4d&k=BQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQU&h=192.168.0.10&p=1985"))
        model.pair(with: link)
        let qr = try #require(transports.all.last { $0.opened.contains { if case .tls = $0 { true } else { false } } })
        qr.emit(.message(try NacelleCodec.encode(ServerMessage.challenge(nonce: Data(count: 32)))))
        qr.emit(.message(try NacelleCodec.encode(ServerMessage.error(code: .pairingClosed, message: "x"))))
        #expect(model.bannerText == "QR code refusé : relancez l'appairage sur le Mac")
        #expect(!model.needsPairing)
        scheduler.advance(by: AppModel.noticeDuration)
        #expect(model.bannerText != "QR code refusé : relancez l'appairage sur le Mac")
        model.deactivate()
    }

    @Test("Suivi IA : bouton selon le dernier ordre, grisé en vie privée ; il envoie l'ordre inverse")
    func aiTrackingButton() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        #expect(!model.aiToggleEnabled)
        let transport = try connect(privacy: false)
        #expect(model.aiToggleEnabled)
        #expect(!model.aiTrackingOn)
        model.toggleAITracking()
        try send(privacy: false, aiTracking: .on, on: transport)
        #expect(model.aiTrackingOn)
        model.toggleAITracking()
        let sent = transport.sent.compactMap { try? NacelleCodec.decodeClient($0) }
        #expect(sent.filter { if case .aiTracking = $0 { true } else { false } } == [.aiTracking(on: true), .aiTracking(on: false)])
        try send(privacy: true, aiTracking: .off, on: transport)
        #expect(!model.aiToggleEnabled)
        model.deactivate()
    }

    @Test("Recentrer : caché quand la caméra est droite à 3° près, suivi coupé ; visible sinon, angle inconnu compris")
    func recenterShown() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        #expect(model.recenterShown)
        let transport = try connect(privacy: false)
        try send(privacy: false, aiTracking: .off, pan: 0.4, tilt: -0.6, on: transport)
        #expect(!model.recenterShown)
        // 2,0° : relu après un recentrage réussi (journal de ptzd du 15/12), donc tenu pour droit.
        try send(privacy: false, aiTracking: .off, pan: 0, tilt: 2.0, on: transport)
        #expect(!model.recenterShown)
        try send(privacy: false, aiTracking: .off, pan: 3.5, tilt: 0, on: transport)
        #expect(model.recenterShown)
        try send(privacy: false, aiTracking: .off, pan: 0, tilt: -4, on: transport)
        #expect(model.recenterShown)
        try send(privacy: false, aiTracking: .on, pan: 0, tilt: 0, on: transport)
        #expect(model.recenterShown)
        try send(privacy: false, aiTracking: .off, pan: nil, tilt: nil, on: transport)
        #expect(model.recenterShown)
        model.deactivate()
    }

    @Test("Recentrer touché : caché aussitôt, l'angle d'avant ignoré pendant le recentrage ; ensuite l'angle publié décide")
    func recenterTapHidesAtOnce() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        try send(privacy: false, aiTracking: .off, pan: 20, tilt: -35, on: transport)
        #expect(model.recenterShown)
        model.recenter()
        #expect(!model.recenterShown)
        let sent = transport.sent.compactMap { try? NacelleCodec.decodeClient($0) }
        #expect(sent.last == .recenter)
        // Une publication de l'ancien angle pendant le recentrage ne le fait pas revenir.
        try send(privacy: false, aiTracking: .off, pan: 20, tilt: -35, on: transport)
        #expect(!model.recenterShown)
        try send(privacy: false, aiTracking: .off, pan: 0, tilt: 0.1, on: transport)
        scheduler.advance(by: AppModel.recenterGrace)
        #expect(!model.recenterShown)
        // Recentrage raté : après le délai, l'angle publié le fait revenir.
        model.recenter()
        try send(privacy: false, aiTracking: .off, pan: 20, tilt: -35, on: transport)
        scheduler.advance(by: AppModel.recenterGrace)
        #expect(model.recenterShown)
        model.deactivate()
    }

    @Test("Joystick bougé, même d'un rien : Recentrer revient aussitôt, sans attendre l'angle de ptzd ; le relâcher ne le cache pas")
    func joystickShowsRecenterAtOnce() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        try send(privacy: false, aiTracking: .off, pan: 0, tilt: 0, on: transport)
        #expect(!model.recenterShown)
        model.joystickChanged(JoystickVector(pan: 0.01, tilt: 0))
        #expect(model.recenterShown)
        model.joystickChanged(.zero)
        #expect(model.recenterShown)
        model.recenter()
        #expect(!model.recenterShown)
        model.deactivate()
    }

    @Test("Exposition auto : bouton selon l'état publié, utilisable en vie privée, grisé sans SDK ou avec un ptzd ancien ; il envoie l'ordre inverse")
    func autoExposureButton() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        #expect(!model.autoExposureToggleEnabled)
        let transport = try connect(privacy: false)
        // Un ptzd d'avant l'exposition automatique ne publie rien : grisé.
        #expect(!model.autoExposureToggleEnabled)
        try send(privacy: false, autoExposure: .off, on: transport)
        #expect(model.autoExposureToggleEnabled)
        #expect(!model.autoExposureOn)
        model.toggleAutoExposure()
        try send(privacy: false, autoExposure: .on, on: transport)
        #expect(model.autoExposureOn)
        model.toggleAutoExposure()
        let sent = transport.sent.compactMap { try? NacelleCodec.decodeClient($0) }
        #expect(sent.filter { if case .autoExposure = $0 { true } else { false } } == [.autoExposure(on: true), .autoExposure(on: false)])
        // Vie privée : l'interrupteur reste utilisable.
        try send(privacy: true, autoExposure: .on, on: transport)
        #expect(model.autoExposureToggleEnabled)
        // Pas de SDK sur le Mac (ou obsbot-ai à mettre à jour) : grisé.
        try send(privacy: false, autoExposure: .unavailable, on: transport)
        #expect(!model.autoExposureToggleEnabled)
        #expect(!model.autoExposureOn)
        model.deactivate()
    }

    @Test("Suivi IA : bouton grisé et occupé tant qu'un ordre est en cours (control == taking), puis rendu")
    func aiTrackingBusy() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        #expect(!model.aiTrackingBusy)
        let transport = try connect(privacy: false)
        #expect(model.aiToggleEnabled)
        #expect(!model.aiTrackingBusy)
        try send(privacy: false, control: .taking, on: transport)
        #expect(model.aiTrackingBusy)
        #expect(!model.aiToggleEnabled)
        try send(privacy: false, aiTracking: .on, control: .ready, on: transport)
        #expect(!model.aiTrackingBusy)
        #expect(model.aiToggleEnabled)
        model.deactivate()
    }

    @Test("Son : coupé au premier lancement ; le choix est retenu et joué une fois l'état de ptzd connu")
    func soundPreference() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        #expect(!model.soundWanted)
        model.activate()
        _ = try connect(privacy: false)
        #expect(!model.video.playsAudio)
        model.soundWanted = true
        #expect(model.video.playsAudio)
        #expect(SettingsStore(defaults: defaults).soundOn)
        model.deactivate()
        let again = makeModel()
        #expect(again.soundWanted)
        again.activate()
        #expect(!again.video.playsAudio)
        _ = try connect(privacy: false)
        #expect(again.video.playsAudio)
        again.deactivate()
    }

    @Test("Vie privée : son coupé et bouton grisé sans autre action ; à la sortie, le choix revient")
    func soundInPrivacy() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.soundWanted = true
        model.activate()
        let transport = try connect(privacy: true)
        #expect(!model.soundPlaying)
        #expect(!model.soundToggleEnabled)
        #expect(!model.video.playsAudio)
        #expect(model.soundWanted)
        try send(privacy: false, on: transport)
        #expect(model.soundPlaying)
        #expect(model.soundToggleEnabled)
        #expect(model.video.playsAudio)
        model.deactivate()
    }

    @Test("Connexion à ptzd perdue pendant que le son joue : coupé, car la vie privée n'est plus connue")
    func soundCutWhenStateLost() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.soundWanted = true
        model.activate()
        let transport = try connect(privacy: false)
        #expect(model.video.playsAudio)
        transport.emit(.closed)
        #expect(!model.video.playsAudio)
        #expect(!model.soundToggleEnabled)
        model.deactivate()
    }

    @Test("Connexion à ptzd perdue en vie privée : le son reste coupé, la vidéo continuant sans ptzd")
    func soundWhenStateLost() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.soundWanted = true
        model.activate()
        let transport = try connect(privacy: true)
        transport.emit(.closed)
        #expect(model.ptz.state == nil)
        #expect(!model.soundPlaying)
        #expect(!model.soundToggleEnabled)
        #expect(!model.video.playsAudio)
        model.deactivate()
    }

    @Test("Expulsé en session : le son se coupe (l'état de ptzd est effacé)")
    func soundCutWhenBlocked() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.soundWanted = true
        model.activate()
        let transport = try connect(privacy: false)
        #expect(model.soundPlaying)
        #expect(model.video.playsAudio)
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.error(code: .blocked, message: "x"))))
        #expect(model.ptz.state == nil)
        #expect(!model.soundPlaying)
        #expect(!model.video.playsAudio)
        model.deactivate()
    }

    @Test("Inactif (Centre de contrôle, appel) : la nacelle s'arrête, la connexion reste ouverte")
    func pauseStopsMovement() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try #require(transports.last)
        transport.emit(.opened)
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.challenge(nonce: Data(count: 32)))))
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.authenticated)))
        model.ptz.setJoystick(JoystickVector(pan: 1, tilt: 0))
        model.pause()
        let sentAtPause = transport.sent.count
        scheduler.advance(by: 1)
        let sent = transport.sent.compactMap { try? NacelleCodec.decodeClient($0) }
        #expect(sent.last == .move(pan: 0, tilt: 0))
        #expect(transport.sent.count == sentAtPause)
        #expect(transport.closeCount == 0)
        #expect(model.isActive)
        #expect(model.ptz.link == .connected)
        model.deactivate()
    }
    // MARK: - Mise au point au toucher (spec mise au point § 4 et § 6)

    private func focusOrders(_ transport: FakeTransport) -> [ClientMessage] {
        transport.sent.compactMap { try? NacelleCodec.decodeClient($0) }.filter {
            switch $0 {
            case .focusAt, .focusManual, .focusAuto: true
            default: false
            }
        }
    }

    @Test("Appui long et réglette : seulement connecté, caméra là, hors vie privée, avec un ptzd qui publie la mise au point")
    func focusAvailability() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        #expect(!model.focusTouchEnabled)
        let transport = try connect(privacy: false)
        // Un ptzd d'avant la mise au point au toucher ne publie pas `focus` : ni appui long, ni réglette.
        #expect(!model.focusSupported)
        #expect(!model.focusTouchEnabled)
        try send(privacy: false, focus: .auto, on: transport)
        #expect(model.focusSupported)
        #expect(model.focusTouchEnabled)
        try send(privacy: true, focus: .unavailable(.privacy), on: transport)
        #expect(model.focusSupported)
        #expect(!model.focusTouchEnabled)
        try send(privacy: false, camera: .absent, focus: .unavailable(.noCamera), on: transport)
        #expect(!model.focusTouchEnabled)
        model.deactivate()
        #expect(!model.focusTouchEnabled)
    }

    @Test("Appui long : focusAt au point de l'image et le carré paraît ; sans effet face à un ptzd ancien ou en vie privée")
    func focusTap() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        let point = CGPoint(x: 0.3, y: 0.6)
        model.focus(at: point)
        #expect(focusOrders(transport).isEmpty)
        #expect(model.focusTouch.square == nil)
        try send(privacy: false, focus: .auto, on: transport)
        model.focus(at: point)
        #expect(focusOrders(transport) == [.focusAt(x: 0.3, y: 0.6)])
        #expect(model.focusTouch.square?.point == point)
        // L'état publié pilote le carré : recherche, puis verrou.
        try send(privacy: false, focus: .searching, on: transport)
        #expect(model.focusTouch.square?.phase == .searching)
        try send(privacy: false, focus: .locked(0.25), on: transport)
        #expect(model.focusTouch.square?.phase == .locked)
        try send(privacy: true, focus: .unavailable(.privacy), on: transport)
        #expect(model.focusTouch.square == nil)
        model.focus(at: point)
        #expect(focusOrders(transport).count == 1)
        #expect(model.focusTouch.square == nil)
        model.deactivate()
    }

    @Test("Badge « VERROUILLAGE AF » : pour un verrou ou un réglage manuel ; jamais en auto, en recherche, en échec ni en vie privée")
    func focusLockBadge() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        #expect(!model.focusLockShown)
        let cases: [(FocusState, Bool, Bool)] = [
            (.auto, false, false), (.searching, false, false), (.locked(0.3), true, false), (.manual(0.5), true, false),
            (.unavailable(.noDetail), false, false), (.unavailable(.videoStopped), false, false),
            (.unavailable(.privacy), false, true), (.unavailable(.noCamera), false, false),
        ]
        for (focus, shown, privacy) in cases {
            try send(privacy: privacy, focus: focus, on: transport)
            #expect(model.focusLockShown == shown, "focus \(focus)")
        }
        model.deactivate()
    }

    @Test("Réglette : la valeur du verrou ou du réglage manuel, aucune sinon ; « A » entouré en autofocus, y compris après un échec (ptzd a remis l'autofocus)")
    func focusSliderValue() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        let cases: [(FocusState, Double?, Bool)] = [
            (.auto, nil, true), (.searching, nil, false), (.locked(0.3), 0.3, false), (.manual(0.75), 0.75, false),
            (.unavailable(.noDetail), nil, true), (.unavailable(.videoStopped), nil, true),
            (.unavailable(.unknown), nil, false), (.unavailable(.noCamera), nil, false),
        ]
        for (focus, value, auto) in cases {
            try send(privacy: false, focus: focus, on: transport)
            #expect(model.focusValue == value, "focus \(focus)")
            #expect(model.focusIsAuto == auto, "focus \(focus)")
        }
        model.deactivate()
    }

    @Test("Badge et « A » : focusAuto ; réglette : focusManual ; le carré s'en va ; rien en vie privée")
    func focusAutoAndManual() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        try send(privacy: false, focus: .auto, on: transport)
        model.focus(at: CGPoint(x: 0.5, y: 0.5))
        try send(privacy: false, focus: .searching, on: transport)
        model.setFocusManual(0.42)
        #expect(model.focusTouch.square == nil)
        model.focus(at: CGPoint(x: 0.5, y: 0.5))
        model.returnToAutofocus()
        #expect(model.focusTouch.square == nil)
        #expect(focusOrders(transport) == [
            .focusAt(x: 0.5, y: 0.5), .focusManual(value: 0.42), .focusAt(x: 0.5, y: 0.5), .focusAuto,
        ])
        try send(privacy: true, focus: .unavailable(.privacy), on: transport)
        model.returnToAutofocus()
        model.setFocusManual(0.1)
        #expect(focusOrders(transport).count == 4)
        model.deactivate()
    }

    @Test("Échec renvoyé par ptzd : sa ligne dans le bandeau pendant 5 s, et le carré clignote",
          arguments: [FocusFailureText.noDetail, FocusFailureText.videoStopped])
    func focusFailureBanner(text: String) throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        try send(privacy: false, focus: .auto, on: transport)
        model.focus(at: CGPoint(x: 0.2, y: 0.2))
        try send(privacy: false, focus: .searching, on: transport)
        let reason: FocusUnavailableReason = text == FocusFailureText.noDetail ? .noDetail : .videoStopped
        try send(privacy: false, focus: .unavailable(reason), on: transport)
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.error(code: .uvcFailed, message: text))))
        #expect(model.focusTouch.square?.phase == .failed)
        #expect(model.bannerText == text)
        #expect(model.cleanFeedBannerText == text)
        scheduler.advance(by: AppModel.noticeDuration)
        #expect(model.bannerText != text)
        model.deactivate()
    }

    @Test("Autre refus de la caméra (texte propre à ptzd, suivi IA, exposition) : aucune ligne de mise au point")
    func otherFailuresNoBanner() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        model.activate()
        let transport = try connect(privacy: false)
        try send(privacy: false, focus: .auto, on: transport)
        let before = model.bannerText
        for message in ["La caméra a refusé la commande (x).", AIFailureText.message(motive: AIFailureText.timeout)] {
            transport.emit(.message(try NacelleCodec.encode(ServerMessage.error(code: .uvcFailed, message: message))))
        }
        // Le texte d'un échec de mise au point, mais avec un autre code : ce n'en est pas un.
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.error(code: .badMessage, message: FocusFailureText.noDetail))))
        #expect(model.bannerText == before)
        model.deactivate()
    }

    @Test("Réglage « Réglette de mise au point » : désactivé par défaut, retenu d'un lancement à l'autre, sans reconnexion ; jamais face à un ptzd ancien")
    func focusSliderSetting() throws {
        SettingsStore(defaults: defaults).save(complete)
        let model = makeModel()
        #expect(!model.focusSliderShown)
        // Sans état de ptzd (connexion en cours ou coupée), la réglette voulue reste à sa place, grisée : rien ne saute.
        model.focusSliderShown = true
        model.activate()
        #expect(model.focusSliderVisible)
        #expect(!model.focusTouchEnabled)
        model.focusSliderShown = false
        let transport = try connect(privacy: false)
        let opened = transports.all.count
        model.focusSliderShown = true
        #expect(transports.all.count == opened)
        #expect(!model.focusSliderVisible)
        try send(privacy: false, focus: .auto, on: transport)
        #expect(model.focusSliderVisible)
        model.focusSliderShown = false
        #expect(!model.focusSliderVisible)
        model.focusSliderShown = true
        model.deactivate()
        #expect(makeModel().focusSliderShown)
    }
}
