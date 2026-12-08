import Foundation
import FocusVideo
import PTZCore
import UVCCamera

/// `ptzd focus-video [secondes] [x y]` : ouvre le lecteur du flux local seul, sans le service, et imprime le délai de
/// la première image, la cadence, la netteté médiane de la zone et le processeur du processus. Se lance au banc, par
/// Djoko : il lit le vrai flux de go2rtc. Avec `--retard`, il envoie en plus des ordres de mise au point directs à la
/// caméra (comme `ptzd uvc focus`) et mesure le délai entre l'ordre et son effet sur l'image : à lancer au banc seulement.
@MainActor
enum FocusVideoCommand {
    static let usage = "usage : ptzd focus-video [secondes] [x y] [--retard]   (point 0…1 depuis le coin haut gauche ; 10 s et le centre par défaut ; --retard : six sauts de mise au point 0 ↔ 50 sur la vraie caméra, sans durée)"

    static func run(_ arguments: [String], config: PTZConfig, log: @escaping LogSink) -> Int32 {
        let delayTest = arguments.contains("--retard")
        let arguments = arguments.filter { $0 != "--retard" }
        let values = arguments.compactMap(Double.init)
        guard values.count == arguments.count, [0, 1, 3].contains(values.count) else {
            log(usage)
            return 2
        }
        let seconds = values.first ?? 10
        let point = values.count == 3 ? FocusPoint(x: values[1], y: values[2]) : FocusPoint(x: 0.5, y: 0.5)
        guard seconds > 0, seconds <= 600 else {
            log(usage)
            return 2
        }

        let reader = Go2rtcVideoReader(
            api: config.go2rtcAPI, stream: config.streamName, configuration: .ephemeral,
            scheduler: DispatchScheduler(), log: log
        )
        reader.point = point
        if delayTest {
            return DelayTest.run(reader: reader, point: point, log: log)
        }
        var measures: [(time: TimeInterval, value: Double)] = []
        var firstFrameDelay: TimeInterval?
        reader.onMeasure = { measures.append(($0, $1)) }
        reader.onStatus = { status in
            switch status {
            case .streaming(let delay): firstFrameDelay = firstFrameDelay ?? delay
            case .interrupted(let reason): log("Flux interrompu : \(reason)")
            default: break
            }
        }

        let cpuStart = cpuSeconds()
        let wallStart = ProcessInfo.processInfo.systemUptime
        reader.open()
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.1)))
        }
        reader.close()
        let wall = ProcessInfo.processInfo.systemUptime - wallStart
        let cpu = cpuSeconds() - cpuStart

        guard let firstFrameDelay else {
            log("Aucune image reçue en \(Int(seconds)) s.")
            return 1
        }
        let sorted = measures.map(\.value).sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        log("Première image après \(String(format: "%.2f", firstFrameDelay)) s.")
        log("\(measures.count) mesures en \(String(format: "%.1f", wall)) s : \(String(format: "%.1f", Double(measures.count) / wall)) im/s.")
        log("Netteté médiane de la zone (\(point.x), \(point.y)) : \(String(format: "%.1f", median)).")
        log("Processeur : \(String(format: "%.0f", 100 * cpu / wall)) % d'un cœur.")
        return 0
    }

    /// Temps processeur du processus (utilisateur + système), en secondes.
    private static func cpuSeconds() -> TimeInterval {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> TimeInterval { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}

/// `--retard` : le délai entre un ordre de mise au point et son effet sur la netteté mesurée, pour six sauts 0 ↔ 50 espacés de
/// 3 s. L'autofocus est remis à la fin, y compris en erreur et sur Ctrl-C.
@MainActor
private enum DelayTest {
    static let jumps = 6
    static let spacing: TimeInterval = 3
    /// Part de l'écart de netteté à franchir, sur deux images de suite.
    static let threshold = 0.1

    @MainActor
    final class Flag {
        var raised = false
    }

    /// Délai entre l'ordre (`orderTime`) et la première des deux images de suite qui franchissent 10 % de l'écart entre la
    /// netteté d'avant (`before`) et celle d'après (`after`) ; nil sans écart ou sans franchissement.
    static func crossingDelay(_ measures: [(time: TimeInterval, value: Double)], orderTime: TimeInterval, before: Double, after: Double) -> TimeInterval? {
        let gap = after - before
        guard abs(gap) > 1e-9 else { return nil }
        let level = before + threshold * gap
        let frames = measures.filter { $0.time >= orderTime }
        let crossed = frames.map { gap > 0 ? $0.value >= level : $0.value <= level }
        for index in 0..<max(0, crossed.count - 1) where crossed[index] && crossed[index + 1] {
            return frames[index].time - orderTime
        }
        return nil
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    private static func pump(_ seconds: TimeInterval, until stop: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !stop() {
            RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.05)))
        }
    }

    static func run(reader: Go2rtcVideoReader, point: FocusPoint, log: @escaping LogSink) -> Int32 {
        let camera = UVCCamera(log: log)
        camera.startWatching()
        guard camera.isPresent else {
            log("Tiny 2 introuvable ou inaccessible.")
            return 1
        }
        // Ctrl-C : la séquence s'arrête, l'autofocus est remis ensuite comme à la fin normale.
        let interrupted = Flag()
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { interrupted.raised = true } }
        source.resume()

        reader.point = point
        var measures: [(time: TimeInterval, value: Double)] = []
        reader.onMeasure = { measures.append(($0, $1)) }
        reader.open()
        var status: Int32 = 0
        do {
            try camera.setFocusAuto(false)
            try camera.setFocus(0)
            pump(spacing) { interrupted.raised }
            guard !measures.isEmpty else {
                log("Aucune image reçue : mesure impossible.")
                throw CancellationError()
            }
            for jump in 0..<jumps where !interrupted.raised {
                let target = jump % 2 == 0 ? 50 : 0
                let orderTime = ProcessInfo.processInfo.systemUptime
                try camera.setFocus(target)
                pump(spacing) { interrupted.raised }
                let window = measures.filter { $0.time >= orderTime - 1 }
                let before = median(window.filter { $0.time < orderTime }.map(\.value))
                let after = median(window.filter { $0.time >= orderTime + spacing - 1 }.map(\.value))
                let name = "Saut \(jump + 1) (\(50 - target) → \(target))"
                guard let before, let after else {
                    log("\(name) : pas assez d'images.")
                    continue
                }
                if let delay = crossingDelay(window, orderTime: orderTime, before: before, after: after) {
                    log("\(name) : \(String(format: "%.0f", delay * 1000)) ms (netteté \(String(format: "%.1f", before)) → \(String(format: "%.1f", after))).")
                } else {
                    log("\(name) : écart de netteté trop faible ou sans franchissement (\(String(format: "%.1f", before)) → \(String(format: "%.1f", after))).")
                }
            }
            if interrupted.raised { status = 1 }
        } catch {
            log("Essai interrompu : \(error)")
            status = 1
        }
        reader.close()
        source.cancel()
        do {
            try camera.setFocusAuto(true)
            log("Autofocus remis.")
        } catch {
            log("Autofocus non remis : \(error)")
            status = 1
        }
        return status
    }
}
