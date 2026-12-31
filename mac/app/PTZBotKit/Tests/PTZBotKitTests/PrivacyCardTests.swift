import AppKit
import NacelleProtocol
import Testing
@testable import PTZBotKit

/// L'image « Vie privée activée » du flux vidéo (spec B3 § 17).
@MainActor
@Suite("Image de la vie privée", .french)
struct PrivacyCardTests {
    private func bitmap(_ url: URL) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
    }

    /// Nombre de pixels visibles (un sur quatre dans chaque sens).
    private func visible(_ bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                count += 1
            }
        }
        return count
    }

    @Test("Vie privée coupée : image transparente ; activée : l'œil et le texte, à la même taille ; recoupée : transparente")
    func followsPrivacy() throws {
        let directory = try Go2RTCFixtures.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "dossier neuf/vie-privee.png")
        let card = PrivacyCard(url: url)
        #expect(card.prepare(videoHeight: 1080) == url.path)
        let off = try bitmap(url)
        #expect(visible(off) == 0)
        #expect(off.pixelsWide == 720 && off.pixelsHigh == 300)
        card.show(true)
        let on = try bitmap(url)
        #expect(visible(on) > 500)
        #expect(on.pixelsWide == 720 && on.pixelsHigh == 300)
        card.show(false)
        #expect(visible(try bitmap(url)) == 0)
    }

    @Test("Déjà en vie privée au lancement : l'image est là dès la préparation ; sa taille suit la vidéo, en pixels pairs")
    func alreadyPrivate() throws {
        let directory = try Go2RTCFixtures.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "vie-privee.png")
        let card = PrivacyCard(url: url)
        card.show(true)
        // Avant tout lancement : rien à écrire, la taille de la vidéo n'est pas connue.
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(card.prepare(videoHeight: 720) != nil)
        let small = try bitmap(url)
        #expect(small.pixelsWide == 480 && small.pixelsHigh == 200)
        #expect(visible(small) > 200)
        #expect(small.pixelsWide % 2 == 0 && small.pixelsHigh % 2 == 0)
    }

    @Test("Langue changée en vie privée : le texte change ; hors vie privée, rien n'est réécrit")
    func language() throws {
        let directory = try Go2RTCFixtures.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "vie-privee.png")
        let card = PrivacyCard(url: url)
        _ = card.prepare(videoHeight: 1080)
        card.show(true)
        let french = try Data(contentsOf: url)
        Localization.$languageOverride.withValue("en") {
            #expect(Labels.privacyCard == "Privacy is on")
            card.languageChanged()
        }
        #expect(try Data(contentsOf: url) != french)
        card.show(false)
        try FileManager.default.removeItem(at: url)
        card.languageChanged()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Image impossible à écrire : pas de chemin, donc un flux sans elle")
    func unwritable() throws {
        let directory = try Go2RTCFixtures.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "fichier")
        try Data().write(to: file)
        #expect(PrivacyCard(url: file.appending(path: "vie-privee.png")).prepare(videoHeight: 1080) == nil)
    }

    @Test("Le modèle du panneau annonce chaque état reçu de ptzd ; une coupure de la connexion n'annonce rien")
    func panelTellsPrivacy() throws {
        let transport = FakeAdminTransport()
        let model = PanelModel(config: PTZDConfig(port: 1985, isFallback: false), transport: transport, scheduler: FakeScheduler())
        var told: [Bool] = []
        model.onPrivacy = { told.append($0) }
        model.start()
        transport.emit(.opened)
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.authenticated)))
        var state = StateSnapshot(camera: .connected, control: .idle, privacy: true, pan: 0, tilt: 0, zoom: 0, moving: false)
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.state(state))))
        state.privacy = false
        transport.emit(.message(try NacelleCodec.encode(ServerMessage.state(state))))
        transport.emit(.closed)
        #expect(told == [true, false])
    }

    @Test("Changement de langue annoncé une fois appliqué")
    func languageModelTells() {
        var applied = "", told: [String] = []
        let model = AppLanguageModel(settings: FakeSettings(), systemPreferences: ["fr"], apply: { applied = $0 })
        model.onChange = { told.append(applied) }
        model.select(.english)
        #expect(told == ["en"])
    }
}
