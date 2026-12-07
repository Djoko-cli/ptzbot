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
