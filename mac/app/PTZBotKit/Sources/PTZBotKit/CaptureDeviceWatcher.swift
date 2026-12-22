import AVFoundation

/// Relie « appareil de capture branché » d'AVFoundation (`AVCaptureDevice.wasConnectedNotification`) à une action, sur la
/// file principale. Pour go2rtc : une caméra ou un micro OBSBOT revenu après l'échec « absente » le relance sans geste
/// (banc du 07/12/2026 : PTZBot lancé caméra éteinte, go2rtc restait en échec jusqu'à une bascule de l'interrupteur).
/// « Débranché » (`wasDisconnectedNotification`) a sa propre action : go2rtc s'arrête si sa caméra est partie (spec B3 § 16).
@MainActor
public final class CaptureDeviceWatcher {
    private let center: NotificationCenter
    private let action: @MainActor () -> Void
    private let onDisconnected: @MainActor () -> Void
    private var observers: [any NSObjectProtocol] = []

    public init(center: NotificationCenter = .default, onDisconnected: @escaping @MainActor () -> Void = {}, action: @escaping @MainActor () -> Void) {
        self.center = center
        self.onDisconnected = onDisconnected
        self.action = action
    }

    /// Arme les deux notifications ; sans effet si elles le sont déjà.
    public func start() {
        guard observers.isEmpty else { return }
        observers = [
            center.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.action() }
            },
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onDisconnected() }
            },
        ]
    }

    public func stop() {
        observers.forEach { center.removeObserver($0) }
        observers = []
    }

    /// L'action de go2rtc : le relancer s'il attendait un appareil absent, et l'écrire dans le journal.
    public static func go2rtcAction(supervisor: Go2RTCSupervisor, log: @escaping @MainActor (String) -> Void) -> @MainActor () -> Void {
        { [weak supervisor] in
            guard let supervisor, supervisor.captureDeviceConnected() else { return }
            log("appareil de capture branché : go2rtc relancé")
        }
    }

    /// Le câblage de l'app : le superviseur de go2rtc, et son journal (`go2rtc.log`), comme la pause de veille.
    public static func system(supervisor: Go2RTCSupervisor, paths: AppPaths, center: NotificationCenter = .default) -> CaptureDeviceWatcher {
        let log: @MainActor (String) -> Void = { Go2RTCJournal.append($0, to: paths.go2rtcLog) }
        supervisor.onCameraLost = { log("caméra OBSBOT débranchée : go2rtc arrêté jusqu'à son retour") }
        return CaptureDeviceWatcher(
            center: center,
            onDisconnected: { [weak supervisor] in supervisor?.captureDeviceDisconnected() },
            action: go2rtcAction(supervisor: supervisor, log: log)
        )
    }
}
