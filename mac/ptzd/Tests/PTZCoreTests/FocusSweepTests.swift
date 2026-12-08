import Foundation
import Testing
@testable import PTZCore

/// Caméra fabriquée : un pic gaussien connu, un retard réel entre l'ordre et l'image, une image toutes les 33 ms.
@MainActor
final class FocusCameraModel {
    let scheduler = FakeScheduler()
    var peak = 42.0
    var sigma = 4.0
    var base = 20.0
    var height = 100.0
    /// Retard fixe ; sinon il varie de 320 à 350 ms d'un ordre à l'autre (325 à 339 ms mesurés au banc).
    var fixedDelay: TimeInterval?
    /// Réglage de l'objectif avant le premier ordre.
    var initialFocus = 90.0
    /// Remplace la netteté par une valeur constante (zone sans détail).
    var constantSharpness: Double?
    /// Images trop anciennes : netteté démesurée tant que `time` est sous cette date.
    var staleUntil: TimeInterval = 0
    /// Une image isolée très nette à cette date (valeur aberrante).
    var spikeAt: TimeInterval?
    private(set) var orders: [(time: TimeInterval, value: Int)] = []
    private var running = false

    func delay(forOrder index: Int) -> TimeInterval {
        fixedDelay ?? (0.32 + 0.03 * Double((index * 7) % 11) / 10)
    }

    func receive(_ value: Int) {
        orders.append((scheduler.now, value))
    }

    func focus(at time: TimeInterval) -> Double {
        var current = initialFocus
        for (index, order) in orders.enumerated() where order.time + delay(forOrder: index) <= time + 1e-9 {
            current = Double(order.value)
        }
        return current
    }

    func sharpness(at time: TimeInterval) -> Double {
        if time < staleUntil { return 1000 }
        if let spike = spikeAt, abs(time - spike) < 0.004 { return 1000 }
        if let constant = constantSharpness { return constant }
        let offset = focus(at: time) - peak
        return base + height * exp(-(offset * offset) / (2 * sigma * sigma))
    }

    /// Une image toutes les `interval` secondes, rendue au balayage.
    func startFrames(every interval: TimeInterval = 0.033, to sweep: FocusSweep) {
        running = true
        tick(interval, sweep)
    }

    func stopFrames() {
        running = false
    }

    private func tick(_ interval: TimeInterval, _ sweep: FocusSweep) {
        guard running else { return }
        sweep.measure(time: scheduler.now, sharpness: sharpness(at: scheduler.now))
        scheduler.schedule(after: interval) { [weak self] in self?.tick(interval, sweep) }
    }
}

@MainActor
final class SweepRecorder {
    var results: [FocusSweep.Result] = []
}

@MainActor
@Suite("Balayage enchaîné de la mise au point")
struct FocusSweepTests {
    let model = FocusCameraModel()
    let recorder = SweepRecorder()
    let sweep: FocusSweep

    init() {
        let model = model
        let recorder = recorder
        sweep = FocusSweep(
            scheduler: model.scheduler,
            setFocus: { model.receive($0) },
            onResult: { recorder.results.append($0) }
        )
    }

    private func lockedValue() throws -> Int {
        let result = try #require(recorder.results.first)
        guard case .locked(let value, _, _) = result else {
            Issue.record("balayage non verrouillé : \(result)")
            return -1
        }
        return value
    }

    @Test("Un pic proche et étroit (42, largeur 4) est trouvé")
    func findsNearPeak() throws {
        model.peak = 42
        model.sigma = 4
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        #expect((40...44).contains(try lockedValue()))
        #expect(recorder.results.count == 1)
    }

    @Test("Un pic lointain et large (11, largeur 12) est trouvé")
    func findsFarPeak() throws {
        model.peak = 11
        model.sigma = 12
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        #expect((8...14).contains(try lockedValue()))
    }

    @Test("21 ordres, de 0 à 100, espacés de 66 ms")
    func orderCadence() {
        sweep.start()
        model.scheduler.advance(by: 3)
        #expect(model.orders.map(\.value) == Array(stride(from: 0, through: 100, by: 5)))
        #expect(model.orders.count == 21)
        for (previous, next) in zip(model.orders, model.orders.dropFirst()) {
            #expect(abs(next.time - previous.time - 0.066) < 1e-6)
        }
    }

    @Test("Des images d'avant le balayage ne déplacent pas le pic")
    func discardsOldFrames() throws {
        model.peak = 42
        model.staleUntil = FocusSweep.chainDelay
        model.scheduler.advance(by: 0.5)
        model.staleUntil = model.scheduler.now + FocusSweep.chainDelay
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        #expect((40...44).contains(try lockedValue()))

        #expect(recorder.results.count == 1)
    }

    @Test("Un pic entre deux réglages est affiné par la parabole")
    func refinesBetweenSettings() throws {
        model.peak = 47.5
        model.sigma = 8
        model.fixedDelay = FocusSweep.chainDelay
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        #expect((46...49).contains(try lockedValue()))
    }

    @Test("Une zone sans détail échoue en noDetail, avec le nombre de mesures reçues")
    func flatZoneFails() throws {
        model.constantSharpness = 50
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        guard case let .failed(failure, measures)? = recorder.results.first, recorder.results.count == 1 else {
            Issue.record("résultat inattendu : \(recorder.results)")
            return
        }
        #expect(failure == .noDetail)
        #expect(measures > 0)
    }

    @Test("Un pic sous le minimum échoue en noDetail")
    func tinyPeakFails() throws {
        model.constantSharpness = 4
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        guard case let .failed(failure, _)? = recorder.results.first, recorder.results.count == 1 else {
            Issue.record("résultat inattendu : \(recorder.results)")
            return
        }
        #expect(failure == .noDetail)
    }

    @Test("Sans image, videoStopped")
    func noFramesFails() throws {
        sweep.start()
        model.scheduler.advance(by: 3)
        #expect(recorder.results == [.failed(.videoStopped, measures: 0)])
    }

    @Test("Après cancel, plus aucun ordre ni résultat")
    func cancelStopsOrders() {
        sweep.start()
        model.scheduler.advance(by: 0.2)
        let sent = model.orders.count
        #expect(sent > 0 && sent < 21)
        sweep.cancel()
        #expect(model.scheduler.pendingCount == 0)
        model.scheduler.advance(by: 3)
        #expect(model.orders.count == sent)
        #expect(recorder.results.isEmpty)
        sweep.measure(time: model.scheduler.now, sharpness: 50)
        #expect(recorder.results.isEmpty)
    }

    @Test("Du premier ordre au résultat, moins de 2,0 s")
    func durationUnderTarget() throws {
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        let result = try #require(recorder.results.first)
        guard case .locked(_, let measures, let duration) = result else {
            Issue.record("balayage non verrouillé : \(result)")
            return
        }
        #expect(duration < 2.0)
        #expect(measures > 0)
    }

    /// Retards réels de part et d'autre de `chainDelay` (325 à 339 ms mesurés, plus de la marge), et décalages des images
    /// par rapport aux ordres : une image qui tombe près d'une frontière entre deux ordres ne doit pas décaler le pic.
    @Test(
        "Images près d'une frontière entre deux ordres : écartées, le pic étroit reste à ±3",
        arguments: [-0.012, -0.005, 0.005, 0.012], [0.0, 0.011, 0.022]
    )
    func frontierFramesIgnored(offset: TimeInterval, phase: TimeInterval) throws {
        model.peak = 42
        model.sigma = 4
        model.fixedDelay = FocusSweep.chainDelay + offset
        sweep.start()
        model.scheduler.advance(by: phase)
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        #expect((39...45).contains(try lockedValue()), "retard \(offset), phase \(phase)")
    }

    @Test("Un retard réel de 30 ms de plus que supposé (moins d'un demi-pas de 66 ms) : le pic reste à ±3")
    func latencyMismatch() throws {
        model.peak = 42
        model.fixedDelay = FocusSweep.chainDelay + 0.03
        sweep.start()
        model.startFrames(to: sweep)
        model.scheduler.advance(by: 3)
        #expect((39...45).contains(try lockedValue()))
    }

    @Test("La médiane par réglage ignore une image aberrante")
    func medianIgnoresOutlier() throws {
        model.peak = 42
        model.sigma = 4
        // Un pic de netteté parasite sur un réglage éloigné du pic.
        model.spikeAt = 0.05 + FocusSweep.chainDelay + 12 * FocusSweep.orderInterval + 0.02
        sweep.start()
        model.startFrames(every: 0.011, to: sweep)
        model.scheduler.advance(by: 3)
        #expect((40...44).contains(try lockedValue()))
    }
}
