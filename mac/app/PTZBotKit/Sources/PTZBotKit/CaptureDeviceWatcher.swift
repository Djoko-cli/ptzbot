import AVFoundation

/// Relie « appareil de capture branché » d'AVFoundation (`AVCaptureDevice.wasConnectedNotification`) à une action, sur la
/// file principale. Pour go2rtc : une caméra ou un micro OBSBOT revenu après l'échec « absente » le relance sans geste
/// (banc du 07/12/2026 : PTZBot lancé caméra éteinte, go2rtc restait en échec jusqu'à une bascule de l'interrupteur).
@MainActor
public final class CaptureDeviceWatcher {
    private let center: NotificationCenter
    private let action: @MainActor () -> Void
    private var observer: (any NSObjectProtocol)?

    public init(center: NotificationCenter = .default, action: @escaping @MainActor () -> Void) {
        self.center = center
        self.action = action
    }

    /// Arme la notification ; sans effet si elle l'est déjà.
    public func start() {
        guard observer == nil else { return }
        observer = center.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.action() }
        }
    }

    public func stop() {
        if let observer {
            center.removeObserver(observer)
        }
        observer = nil
    }

    /// L'action de go2rtc : le relancer s'il attendait un appareil absent, et l'écrire dans le journal.
    public static func go2rtcAction(supervisor: Go2RTCSupervisor, log: @escaping @MainActor (String) -> Void) -> @MainActor () -> Void {
        { [weak supervisor] in
            guard let supervisor, supervisor.captureDeviceConnected() else { return }
            log("appareil de capture branché : go2rtc relancé")
        }
    }

    /// Le câblage de l'app : le superviseur de go2rtc, et son journal (`go2rtc.log`), comme la pause de veille.
    public static func system(supervisor: Go2RTCSupervisor, paths: AppPaths) -> CaptureDeviceWatcher {
        CaptureDeviceWatcher(action: go2rtcAction(supervisor: supervisor) { Go2RTCJournal.append($0, to: paths.go2rtcLog) })
    }
}
