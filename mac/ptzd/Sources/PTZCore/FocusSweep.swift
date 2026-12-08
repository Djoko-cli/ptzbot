import Foundation

/// Balayage enchaîné de la mise au point : ordres 0…100 sans attendre la réponse de la caméra.
@MainActor
public final class FocusSweep {
    public enum Failure: Equatable, Sendable {
        case noDetail
        case videoStopped
    }

    public enum Result: Equatable, Sendable {
        case locked(value: Int, measures: Int, duration: TimeInterval)
        /// `measures` : les mesures reçues avant l'échec (0 quand la vidéo n'a rien livré).
        case failed(Failure, measures: Int)
    }

    public static let step = 5
    public static let orderInterval: TimeInterval = 0.066
    /// Retard de la chaîne (caméra, encodeur, go2rtc, lecteur de ptzd) entre l'ordre et la première image changée : 325 à
    /// 339 ms mesurés le 2026-12-07 par `ptzd focus-video --retard`, à 30 im/s en 1080p.
    public static let chainDelay: TimeInterval = 0.33
    public static let tail: TimeInterval = 0.15
    public static let minPeak = 10.0
    public static let minContrast = 1.3

    private let scheduler: any Scheduler
    private let setFocus: @MainActor (Int) -> Void
    private let onResult: @MainActor (Result) -> Void

    private let settings = Array(stride(from: 0, through: 100, by: FocusSweep.step))
    /// Date (horloge du `Scheduler`) de chaque ordre parti.
    private var orderTimes: [TimeInterval] = []
    /// Mesures rattachées à chaque ordre, par indice dans `settings`.
    private var samples: [Int: [Double]] = [:]
    private var startedAt: TimeInterval = 0
    private var running = false
    private var timer: (any Cancellable)?

    public init(
        scheduler: any Scheduler,
        setFocus: @escaping @MainActor (Int) -> Void,
        onResult: @escaping @MainActor (Result) -> Void
    ) {
        self.scheduler = scheduler
        self.setFocus = setFocus
        self.onResult = onResult
    }

    /// Envoie l'ordre 0 tout de suite, puis un ordre toutes les `orderInterval` sans attendre la caméra.
    public func start() {
        cancel()
        orderTimes = []
        samples = [:]
        startedAt = scheduler.now
        running = true
        sendOrder(0)
    }

    /// Rattache une image à l'ordre qui était actif quand elle a été prise : son contenu date de `chainDelay`
    /// avant son arrivée. Avant le premier ordre, ce sont les images d'avant le balayage : écartées.
    public func measure(time: TimeInterval, sharpness: Double) {
        guard running else { return }
        let applied = time - Self.chainDelay
        guard let index = orderTimes.lastIndex(where: { $0 <= applied }) else { return }
        samples[index, default: []].append(sharpness)
    }

    /// Plus aucun ordre ni rappel : les minuteries sont annulées.
    public func cancel() {
        running = false
        timer?.cancel()
        timer = nil
    }

    private func sendOrder(_ index: Int) {
        guard running else { return }
        orderTimes.append(scheduler.now)
        setFocus(settings[index])
        if index + 1 < settings.count {
            let due = startedAt + Double(index + 1) * Self.orderInterval
            timer = scheduler.schedule(after: max(0, due - scheduler.now)) { [weak self] in
                self?.sendOrder(index + 1)
            }
        } else {
            timer = scheduler.schedule(after: Self.chainDelay + Self.tail) { [weak self] in
                self?.finish()
            }
        }
    }

    private func finish() {
        guard running else { return }
        running = false
        timer = nil
        onResult(outcome())
    }

    private func outcome() -> Result {
        let measures = samples.values.reduce(0) { $0 + $1.count }
        let curve = settings.indices.compactMap { index -> (setting: Int, value: Double)? in
            guard let values = samples[index], !values.isEmpty else { return nil }
            return (settings[index], Self.median(values))
        }
        // Moins de la moitié des réglages mesurés : la vidéo s'est arrêtée en route.
        guard curve.count * 2 >= settings.count else { return .failed(.videoStopped, measures: measures) }
        guard let top = curve.indices.max(by: { curve[$0].value < curve[$1].value }) else {
            return .failed(.videoStopped, measures: measures)
        }
        let peakValue = curve[top].value
        let typical = Self.median(curve.map(\.value))
        guard peakValue >= Self.minPeak, peakValue >= typical * Self.minContrast else {
            return .failed(.noDetail, measures: measures)
        }
        return .locked(
            value: refinedPeak(curve, top: top),
            measures: measures,
            duration: scheduler.now - startedAt
        )
    }

    /// Parabole passant par le maximum et ses deux voisins : le pic tombe entre deux réglages, sans balayage plus fin.
    private func refinedPeak(_ curve: [(setting: Int, value: Double)], top: Int) -> Int {
        var position = Double(curve[top].setting)
        if top > 0, top + 1 < curve.count,
           curve[top - 1].setting == curve[top].setting - Self.step,
           curve[top + 1].setting == curve[top].setting + Self.step {
            let left = curve[top - 1].value
            let middle = curve[top].value
            let right = curve[top + 1].value
            let curvature = left - 2 * middle + right
            if curvature < 0 {
                position += 0.5 * (left - right) / curvature * Double(Self.step)
            }
        }
        return min(max(Int(position.rounded()), 0), 100)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
