import Foundation
import PTZCore

/// Lecteur vidéo de mise au point sans image : le serveur n'en a pas besoin.
@MainActor
final class StubFocusVideo: FocusVideoSource {
    var point: FocusPoint?
    var onMeasure: ((TimeInterval, Double) -> Void)?
    var onStatus: ((FocusVideoStatus) -> Void)?
    private(set) var isOpen = false

    func open() { isOpen = true }
    func close() { isOpen = false }
}
