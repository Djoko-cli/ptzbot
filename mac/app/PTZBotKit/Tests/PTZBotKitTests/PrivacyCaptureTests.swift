import AppKit
import NacelleProtocol
import Synchronization
import Testing
@testable import PTZBotKit

/// La table des processus simulée : chaque relevé rend la suivante, la dernière se répète ; nil : `ps` a échoué.
final class FakeProcessTable: ProcessListing {
    private let state: Mutex<(outputs: [String?], reads: Int)>

    init(_ outputs: [String?]) {
        state = Mutex((outputs, 0))
    }

    var reads: Int { state.withLock { $0.reads } }

    func psOutput() -> String? {
        state.withLock { state in
            state.reads += 1
            return state.outputs.count > 1 ? state.outputs.removeFirst() : state.outputs[0]
        }
    }
}

/// La caméra et le micro fermés pendant la vie privée (spec B3 § 18).
@MainActor
@Suite("Caméra fermée en vie privée", .french)
struct PrivacyCaptureTests {
    @MainActor
    final class Calls {
        var terminated: [pid_t] = []
        var lines: [String] = []
    }

    let scheduler = FakeScheduler()
    let calls = Calls()
    /// Le gardien 100, go2rtc 101, ses ffmpeg ; 900 est celui d'un autre programme, sur la même caméra.
    static let camera = """
    100 1 /x/gardien --parent 1
    101 100 /x/go2rtc -config /x/go2rtc.yaml
    102 101 /opt/homebrew/bin/ffmpeg -hide_banner -f avfoundation -framerate 30 -i Caméra -an
    103 101 /opt/homebrew/bin/ffmpeg -hide_banner -f avfoundation -i :Micro -vn
    104 101 /opt/homebrew/bin/ffmpeg -hide_banner -i rtsp://127.0.0.1:8554/obsbot -c:a libopus
    900 1 /opt/homebrew/bin/ffmpeg -f avfoundation -i Caméra autre.mov
    """
    static let hidden = """
    100 1 /x/gardien --parent 1
    101 100 /x/go2rtc -config /x/go2rtc.yaml
    202 101 /opt/homebrew/bin/ffmpeg -hide_banner -re -f lavfi -i color=black -vf null[v];movie='/x/vie-privee.png'[c] -an
    203 101 /opt/homebrew/bin/ffmpeg -hide_banner -re -f lavfi -i anullsrc -vn
    104 101 /opt/homebrew/bin/ffmpeg -hide_banner -i rtsp://127.0.0.1:8554/obsbot -c:a libopus
    900 1 /opt/homebrew/bin/ffmpeg -f lavfi -i testsrc autre.mov
    """

    private func make(_ directory: URL, isPrivate: Bool = false, processes: any ProcessListing = FakeProcessTable([""])) -> PrivacyCapture {
        let capture = PrivacyCapture(directory: directory, isPrivate: isPrivate, processes: processes, scheduler: scheduler,
                                     terminate: { [calls] in calls.terminated.append($0) }, log: { [calls] in calls.lines.append($0) })
        capture.gardien = { 100 }
        return capture
    }

    private func withDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = try Go2RTCFixtures.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory.appending(path: "dossier neuf"))
    }

    /// Laisse passer `delay` secondes, puis le relevé qu'elles déclenchent.
    private func advance(_ capture: PrivacyCapture, by delay: TimeInterval) async {
        scheduler.advance(by: delay)
        await capture.waitForPass()
    }

    // MARK: - Le lanceur, avec le vrai /bin/sh

    /// La commande du yaml, découpée comme go2rtc, lancée pour de vrai ; un faux ffmpeg écrit ses arguments.
    private func run(_ entry: String) throws -> [String] {
        let command = try #require(quoteSplit(String(entry.split(separator: "#")[0].dropFirst("exec:".count))))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    @Test("Lanceur : autorisé, la commande d'avant au mot près ; sinon l'image et le silence, sans jamais nommer la caméra ni le micro")
    func launcher() async throws {
        try await withDirectory { directory in
            let capture = make(directory)
            let choice = try capture.prepare(videoHeight: 1080)
            let ffmpeg = directory.appending(path: "ffmpeg")
            try Data("#!/bin/sh\nprintf '%s\\n' \"$@\"\n".utf8).write(to: ffmpeg)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffmpeg.path)
            let entries = foldedEntries(try Go2RTCConfig.yaml(settings: Go2RTCFixtures.settings(), ffmpeg: ffmpeg.path, camera: "Caméra d'essai $HOME *",
                                                              microphone: Go2RTCFixtures.microphone, capture: choice))
            let common = ["-c:v", "h264_videotoolbox", "-realtime", "1", "-g", "30", "-bf", "0", "-level", "4.0", "-color_range", "mpeg", "-r", "30",
                          "-b:v", "4M", "-maxrate", "6M", "-bufsize", "2M", "-bsf:v", "dump_extra=freq=keyframe", "-an",
                          "-rtsp_transport", "tcp", "-f", "rtsp", "{output}"]
            #expect(try run(entries[0]) == ["-hide_banner", "-fflags", "nobuffer", "-flags", "low_delay", "-thread_queue_size", "1024",
                                            "-f", "avfoundation", "-framerate", "30", "-video_size", "1920x1080", "-pixel_format", "nv12",
                                            "-probesize", "32M", "-i", "Caméra d'essai $HOME *"] + common)
            #expect(try run(entries[1]).contains(":" + Go2RTCFixtures.microphone))
            capture.setPrivate(true)
            let video = try run(entries[0])
            #expect(Array(video.prefix(6)) == ["-hide_banner", "-re", "-f", "lavfi", "-i", "color=black:size=1920x1080:rate=30,format=nv12"])
            #expect(Array(video.suffix(common.count)) == common)
            #expect(video.contains { $0.contains("movie='\(choice.card ?? "?")'") })
            let audio = try run(entries[1])
            #expect(audio.contains("anullsrc=r=48000:cl=stereo"))
            for argument in video + audio {
                #expect(!argument.contains("avfoundation") && !argument.contains("Caméra") && !argument.contains("OBSBOT"))
            }
            capture.setPrivate(false)
            #expect(try run(entries[0]).contains("avfoundation"))
        }
    }

    // MARK: - Autorisation et image

    @Test("Au lancement en vie privée : pas d'autorisation, même restée d'une session précédente ; l'image est là, à la taille de la vidéo")
    func startsPrivate() async throws {
        try await withDirectory { directory in
            #expect(FileManager.default.fileExists(atPath: try make(directory).prepare(videoHeight: 1080).permit))
            let choice = try make(directory, isPrivate: true).prepare(videoHeight: 720)
            #expect(!FileManager.default.fileExists(atPath: choice.permit))
            let image = try #require(NSBitmapImageRep(data: Data(contentsOf: URL(fileURLWithPath: choice.card ?? ""))))
            #expect(image.pixelsWide == 480 && image.pixelsHigh == 200)
            var visible = 0
            for y in stride(from: 0, to: 200, by: 4) {
                for x in stride(from: 0, to: 480, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { visible += 1 }
            }
            #expect(visible > 200)
        }
    }

    @Test("Script impossible à écrire : erreur ; image impossible à écrire : fond noir seul")
    func unwritable() async throws {
        try await withDirectory { directory in
            try FileManager.default.createDirectory(at: directory.appending(path: "vie-privee.png"), withIntermediateDirectories: true)
            #expect(try make(directory).prepare(videoHeight: 1080).card == nil)
            let file = directory.appending(path: "fichier")
            try Data().write(to: file)
            #expect(throws: (any Error).self) { try make(file).prepare(videoHeight: 1080) }
            // Le dossier est là, mais pas le script.
            let other = directory.appending(path: "autre")
            try FileManager.default.createDirectory(at: other.appending(path: "capture.sh"), withIntermediateDirectories: true)
            #expect(throws: (any Error).self) { try make(other).prepare(videoHeight: 1080) }
        }
    }

    @Test("Vie privée retenue par ptzd : lue avant sa première réponse ; sans fichier, non ; illisible, oui par précaution")
    func retained() async throws {
        try await withDirectory { directory in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: "state.json")
            #expect(!PrivacyCapture.retainedPrivacy(at: url))
            for (text, expected) in [(#"{"privacy":true,"native":true}"#, true), (#"{"privacy":false}"#, false), (#"{"privacy":false,"native":true}"#, true), ("{", true), ("{}", true)] {
                try Data(text.utf8).write(to: url)
                #expect(PrivacyCapture.retainedPrivacy(at: url) == expected, "\(text)")
            }
        }
    }

    // MARK: - Bascule

    @Test("Entrée : autorisation retirée tout de suite, ffmpeg de la caméra et du micro arrêtés, puis une fois le convertisseur Opus ; deux relevés propres suffisent")
    func entering() async throws {
        try await withDirectory { directory in
            let table = FakeProcessTable([Self.camera, Self.hidden])
            let capture = make(directory, processes: table)
            let choice = try capture.prepare(videoHeight: 1080)
            capture.setPrivate(true)
            #expect(!FileManager.default.fileExists(atPath: choice.permit))
            await advance(capture, by: 0)
            #expect(calls.terminated == [102, 103])
            await advance(capture, by: 1)
            #expect(calls.terminated == [102, 103, 104])
            await advance(capture, by: 1)
            #expect(calls.terminated == [102, 103, 104])
            #expect(table.reads == 3)
            // Le même état répété par ptzd ne relance rien ; la veille passe toutes les 30 s.
            capture.setPrivate(true)
            await advance(capture, by: 29)
            #expect(table.reads == 3)
            await advance(capture, by: 1)
            #expect(table.reads == 4)
            #expect(calls.terminated == [102, 103, 104])
            #expect(calls.lines.count == 1)
        }
    }

    @Test("Un ffmpeg parti juste avant la bascule, vu au relevé suivant ; un relevé raté n'est pas un relevé propre")
    func lateCapture() async throws {
        try await withDirectory { directory in
            let table = FakeProcessTable([Self.hidden, nil, Self.camera, Self.hidden])
            let capture = make(directory, processes: table)
            _ = try capture.prepare(videoHeight: 1080)
            capture.setPrivate(true)
            for _ in 0..<8 { await advance(capture, by: 1) }
            // Le convertisseur est relancé après chaque changement de source, le tardif compris.
            #expect(calls.terminated == [104, 102, 103, 104])
            #expect(table.reads == 5)
        }
    }

    @Test("Un lanceur pas encore devenu ffmpeg a pu lire l'ancienne autorisation : relevé non propre, sa caméra est arrêtée dès qu'elle paraît")
    func launchingCapture() async throws {
        try await withDirectory { directory in
            let launching = "100 1 /x/gardien\n101 100 /x/go2rtc\n105 101 /bin/sh \(directory.path)/capture.sh \(directory.path)/camera-autorisee /opt/homebrew/bin/ffmpeg -f avfoundation"
            let late = "100 1 /x/gardien\n101 100 /x/go2rtc\n105 101 /opt/homebrew/bin/ffmpeg -hide_banner -f avfoundation -i Caméra"
            let capture = make(directory, processes: FakeProcessTable([launching, launching, launching, late, Self.hidden]))
            _ = try capture.prepare(videoHeight: 1080)
            capture.setPrivate(true)
            for _ in 0..<3 { await advance(capture, by: 1) }
            #expect(calls.terminated.isEmpty)
            await advance(capture, by: 1)
            #expect(calls.terminated == [105])
        }
    }

    @Test("Caméra retrouvée ouverte bien après l'entrée, ou dans une session commencée en vie privée : refermée, puis suivie de près")
    func reopened() async throws {
        try await withDirectory { directory in
            let table = FakeProcessTable([Self.hidden, Self.camera, Self.hidden])
            let capture = make(directory, isPrivate: true, processes: table)
            let choice = try capture.prepare(videoHeight: 1080)
            await advance(capture, by: 30)
            #expect(calls.terminated.isEmpty)
            await advance(capture, by: 30)
            #expect(calls.terminated == [102, 103])
            await advance(capture, by: 1)
            #expect(calls.terminated == [102, 103, 104])
            // go2rtc relancé pendant la vie privée : toujours pas d'autorisation, une seule veille.
            _ = try capture.prepare(videoHeight: 1080)
            #expect(!FileManager.default.fileExists(atPath: choice.permit))
            await advance(capture, by: 1)
            let reads = table.reads
            await advance(capture, by: 30)
            #expect(table.reads == reads + 1)
            // Sortie, puis plus aucun relevé une fois la caméra rendue.
            capture.setPrivate(false)
            for _ in 0..<40 { await advance(capture, by: 1) }
            let last = table.reads
            await advance(capture, by: 300)
            #expect(table.reads == last)
        }
    }

    @Test("Un ffmpeg figé : redemandé à chaque relevé, au moins quatre fois en 5 s ; toujours là, le journal le dit")
    func stuckCapture() async throws {
        try await withDirectory { directory in
            let capture = make(directory, processes: FakeProcessTable([Self.camera]))
            _ = try capture.prepare(videoHeight: 1080)
            capture.setPrivate(true)
            for _ in 0..<5 { await advance(capture, by: 1) }
            #expect(calls.terminated.filter { $0 == 102 }.count >= 4)
            for _ in 0..<28 { await advance(capture, by: 1) }
            #expect(calls.terminated.filter { $0 == 102 }.count == PrivacyCapture.passDelays.count)
            #expect(calls.lines.last?.contains("peut-être encore ouverts") == true)
            // Jamais abandonné.
            await advance(capture, by: 30)
            #expect(calls.terminated.filter { $0 == 102 }.count == PrivacyCapture.passDelays.count + 1)
        }
    }

    @Test("Sortie : autorisation rendue, puis l'image et le silence arrêtés ; une bascule contraire annule les arrêts de la précédente")
    func leaving() async throws {
        try await withDirectory { directory in
            let table = FakeProcessTable([Self.hidden])
            let capture = make(directory, isPrivate: true, processes: table)
            let choice = try capture.prepare(videoHeight: 1080)
            capture.setPrivate(false)
            #expect(FileManager.default.fileExists(atPath: choice.permit))
            capture.setPrivate(true)
            #expect(!FileManager.default.fileExists(atPath: choice.permit))
            for _ in 0..<5 { await advance(capture, by: 1) }
            #expect(calls.terminated == [104])
            // Les deux relevés de la seconde bascule, aucun de la première.
            #expect(table.reads == 2)
            capture.setPrivate(false)
            await advance(capture, by: 0)
            #expect(calls.terminated == [104, 202, 203])
        }
    }

    @Test("go2rtc arrêté ou fichier personnalisé (pas de gardien) : aucun processus lu ni arrêté, l'autorisation suit quand même")
    func withoutGardien() async throws {
        try await withDirectory { directory in
            let table = FakeProcessTable([Self.camera])
            let capture = make(directory, processes: table)
            capture.gardien = { nil }
            let choice = try capture.prepare(videoHeight: 1080)
            capture.setPrivate(true)
            await advance(capture, by: 30)
            capture.languageChanged()
            await capture.waitForPass()
            #expect(table.reads == 0)
            #expect(calls.terminated.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: choice.permit))
        }
    }

    @Test("Langue changée en vie privée : image réécrite et relue, le silence n'est pas interrompu ; hors vie privée, rien n'est arrêté")
    func language() async throws {
        try await withDirectory { directory in
            let capture = make(directory, isPrivate: true, processes: FakeProcessTable([Self.hidden]))
            let card = URL(fileURLWithPath: try capture.prepare(videoHeight: 1080).card ?? "")
            let french = try Data(contentsOf: card)
            Localization.$languageOverride.withValue("en") {
                #expect(Labels.privacyCard == "Privacy is on")
                capture.languageChanged()
            }
            await capture.waitForPass()
            #expect(try Data(contentsOf: card) != french)
            #expect(calls.terminated == [202])
            let open = make(directory, processes: FakeProcessTable([Self.hidden]))
            _ = try open.prepare(videoHeight: 1080)
            open.languageChanged()
            await open.waitForPass()
            #expect(calls.terminated == [202])
        }
    }

    // MARK: - Ce qui l'alimente

    @Test("Le modèle du panneau annonce chaque état reçu de ptzd ; les écrans qui changent ne sont signalés qu'en vie privée")
    func panel() throws {
        let transport = FakeAdminTransport()
        let model = PanelModel(config: PTZDConfig(port: 1985, isFallback: false), transport: transport, scheduler: FakeScheduler())
        var told: [Bool] = []
        model.onPrivacy = { told.append($0) }
        func signaled() -> Int { transport.sent.filter { $0.contains("screensChanged") }.count }
        func receive(_ message: ServerMessage) throws { transport.emit(.message(try NacelleCodec.encode(message))) }
        model.start()
        transport.emit(.opened)
        try receive(.authenticated)
        model.screensChanged()
        #expect(signaled() == 0)
        var state = StateSnapshot(camera: .connected, control: .idle, privacy: true, pan: 0, tilt: 0, zoom: 0, moving: false)
        try receive(.state(state))
        model.screensChanged()
        #expect(signaled() == 1)
        state.privacy = false
        try receive(.state(state))
        model.screensChanged()
        transport.emit(.closed)
        model.screensChanged()
        #expect(signaled() == 1)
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
