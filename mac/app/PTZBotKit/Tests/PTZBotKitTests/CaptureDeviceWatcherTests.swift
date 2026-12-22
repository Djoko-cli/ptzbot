import AVFoundation
import Foundation
import Testing
@testable import PTZBotKit

@MainActor
@Suite("Branchement d'un appareil de capture", .french, .timeLimit(.minutes(1)))
struct CaptureDeviceWatcherTests {
    let launcher = FakeLauncher()
    let settings = FakeSettings()
    let scheduler = FakeScheduler()
    let preparer = FakePreparer()

    private func makeSupervisor() -> Go2RTCSupervisor {
        settings.values[Go2RTCSupervisor.enabledKey] = true
        return Go2RTCSupervisor(
            paths: Go2RTCSupervisor.Paths(
                gardien: URL(fileURLWithPath: "/Applications/PTZBot.app/Contents/Helpers/gardien"),
                go2rtc: URL(fileURLWithPath: "/Applications/PTZBot.app/Contents/Helpers/go2rtc"),
                log: URL(fileURLWithPath: "/logs/go2rtc.log")
            ),
            launcher: launcher, preparer: preparer, settings: settings, scheduler: scheduler, parentPID: 4242,
            configuration: Go2RTCFixtures.settings()
        )
    }

    /// La notification arrive sur la file principale : on la laisse passer.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test("« Appareil branché » d'AVFoundation déclenche l'action ; « débranché », non ; plus rien une fois arrêté")
    func notifications() async {
        let center = NotificationCenter()
        var calls = 0
        let watcher = CaptureDeviceWatcher(center: center) { calls += 1 }
        center.post(name: AVCaptureDevice.wasConnectedNotification, object: nil)
        await drainMainQueue()
        #expect(calls == 0, "pas encore armé")
        watcher.start()
        watcher.start()
        center.post(name: AVCaptureDevice.wasConnectedNotification, object: nil)
        await drainMainQueue()
        #expect(calls == 1, "armé une seule fois : \(calls) appel(s)")
        center.post(name: AVCaptureDevice.wasDisconnectedNotification, object: nil)
        await drainMainQueue()
        #expect(calls == 1)
        watcher.stop()
        center.post(name: AVCaptureDevice.wasConnectedNotification, object: nil)
        await drainMainQueue()
        #expect(calls == 1)
    }

    @Test("« Débranché » a sa propre action, sans déclencher celle du branchement ; plus rien une fois arrêté")
    func disconnection() async {
        let center = NotificationCenter()
        var connected = 0
        var disconnected = 0
        let watcher = CaptureDeviceWatcher(center: center, onDisconnected: { disconnected += 1 }) { connected += 1 }
        watcher.start()
        center.post(name: AVCaptureDevice.wasDisconnectedNotification, object: nil)
        await drainMainQueue()
        #expect(disconnected == 1)
        #expect(connected == 0)
        watcher.stop()
        center.post(name: AVCaptureDevice.wasDisconnectedNotification, object: nil)
        await drainMainQueue()
        #expect(disconnected == 1)
    }

    @Test("Câblage de l'app : caméra débranchée, go2rtc s'arrête et le journal le dit ; elle revient, il repart et le journal le dit")
    func systemWiring() async throws {
        let directory = try Go2RTCFixtures.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let paths = AppPaths(bundle: directory.appending(path: "PTZBot.app"), home: directory)
        try FileManager.default.createDirectory(at: paths.go2rtcLog.deletingLastPathComponent(), withIntermediateDirectories: true)
        let center = NotificationCenter()
        var launch = FakePreparer.readyLaunch
        launch.camera = Go2RTCFixtures.camera
        preparer.result = .ready(launch)
        let supervisor = makeSupervisor()
        let watcher = CaptureDeviceWatcher.system(supervisor: supervisor, paths: paths, center: center)
        watcher.start()
        supervisor.start()
        await supervisor.waitForPreparation()
        preparer.presentCameras = []
        center.post(name: AVCaptureDevice.wasDisconnectedNotification, object: nil)
        await drainMainQueue()
        scheduler.advance(by: Go2RTCSupervisor.absenceConfirmDelay)
        await supervisor.waitForPresence()
        #expect(supervisor.state == .failed(.blocked(.cameraMissing)))
        center.post(name: AVCaptureDevice.wasConnectedNotification, object: nil)
        await drainMainQueue()
        await supervisor.waitForPreparation()
        #expect(supervisor.state == .running)
        let lines = try String(contentsOf: paths.go2rtcLog, encoding: .utf8).split(separator: "\n").map { $0.dropFirst(9) }
        #expect(lines == ["PTZBot : caméra OBSBOT débranchée : go2rtc arrêté jusqu'à son retour",
                          "PTZBot : appareil de capture branché : go2rtc relancé"])
        for line in lines {
            #expect(Go2RTCLogPatterns.scan(String(line)) == Go2RTCLogScan(), "prise pour une panne : \(line)")
        }
    }

    /// L'en-tête d'AVFoundation ne dit pas sur quel fil la notification part : l'action, isolée au MainActor, doit tourner
    /// sur le fil principal même quand elle est publiée ailleurs (sinon `MainActor.assumeIsolated` arrête l'app).
    @Test("Notification publiée hors du fil principal : l'action tourne quand même sur le fil principal")
    func notificationFromBackgroundThread() async {
        let center = NotificationCenter()
        var onMain: [Bool] = []
        let watcher = CaptureDeviceWatcher(center: center) { onMain.append(pthread_main_np() != 0) }
        watcher.start()
        await Task.detached {
            #expect(pthread_main_np() == 0, "le témoin publie bien hors du fil principal")
            center.post(name: AVCaptureDevice.wasConnectedNotification, object: nil)
        }.value
        await drainMainQueue()
        #expect(onMain == [true])
    }

    @Test("L'action de go2rtc : échec « Caméra OBSBOT absente », un appareil se branche, go2rtc repart et le journal le dit ; sinon, aucune ligne")
    func go2rtcAction() async {
        preparer.result = .blocked(.cameraMissing)
        let supervisor = makeSupervisor()
        supervisor.start()
        await supervisor.waitForPreparation()
        for _ in 0 ..< Go2RTCSupervisor.deviceRetries {
            scheduler.advance(by: Go2RTCSupervisor.deviceRetryDelay)
            await supervisor.waitForPreparation()
        }
        #expect(supervisor.state == .failed(.blocked(.cameraMissing)))
        var lines: [String] = []
        let action = CaptureDeviceWatcher.go2rtcAction(supervisor: supervisor) { lines.append($0) }
        preparer.result = .ready(FakePreparer.readyLaunch)
        action()
        await supervisor.waitForPreparation()
        #expect(supervisor.state == .running)
        #expect(lines == ["appareil de capture branché : go2rtc relancé"])
        action()
        #expect(lines.count == 1, "go2rtc tourne : rien à relancer, rien à écrire")
    }
}
