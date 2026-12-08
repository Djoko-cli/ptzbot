import Foundation
@testable import PTZCore

/// Lecteur vidéo simulé : une fois ouvert, il livre une mesure toutes les 33 ms (après le délai de la première image) d'un
/// modèle de caméra fabriqué : pic gaussien de netteté à `peak`, retard de la caméra `delay` entre l'ordre de réglage reçu
/// par `FakeCamera` et l'image qui le montre (mesuré le 07/12 avec le lecteur de ptzd : 325 à 339 ms).
@MainActor
final class FakeFocusVideo: FocusVideoSource {
    var point: FocusPoint?
    var onMeasure: ((TimeInterval, Double) -> Void)?
    var onStatus: ((FocusVideoStatus) -> Void)?
    private(set) var isOpen = false
    private(set) var openCount = 0
    private(set) var closeCount = 0

    var peak = 40.0
    var sigma = 4.0
    var base = 20.0
    var height = 100.0
    var delay: TimeInterval = 0.33
    var initialFocus = 90.0
    var firstFrameDelay: TimeInterval = 0.67
    var frameInterval: TimeInterval = 0.033
    /// Remplace la netteté par une valeur constante (zone sans détail).
    var constantSharpness: Double?
    /// Tant que c'est faux, le lecteur s'ouvre mais ne livre aucune image (flux muet).
    var delivers = true

    private let camera: FakeCamera
    private let scheduler: FakeScheduler
    private var ticker: (any Cancellable)?

    init(camera: FakeCamera, scheduler: FakeScheduler) {
        self.camera = camera
        self.scheduler = scheduler
        camera.now = { [scheduler] in scheduler.now }
    }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        openCount += 1
        guard delivers else { return }
        ticker = scheduler.schedule(after: firstFrameDelay) { [weak self] in self?.tick() }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        closeCount += 1
        ticker?.cancel()
        ticker = nil
    }

    private func tick() {
        guard isOpen else { return }
        onMeasure?(scheduler.now, sharpness(at: scheduler.now))
        ticker = scheduler.schedule(after: frameInterval) { [weak self] in self?.tick() }
    }

    private func focus(at time: TimeInterval) -> Double {
        var current = initialFocus
        for order in camera.focusOrderLog where order.time + delay <= time + 1e-9 {
            current = Double(order.value)
        }
        return current
    }

    private func sharpness(at time: TimeInterval) -> Double {
        if let constantSharpness { return constantSharpness }
        let offset = focus(at: time) - peak
        return base + height * exp(-(offset * offset) / (2 * sigma * sigma))
    }
}
