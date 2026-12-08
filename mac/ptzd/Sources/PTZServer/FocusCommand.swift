import Foundation
import NacelleProtocol

/// `ptzd focus …` : pilote la mise au point au toucher d'un ptzd en service par 127.0.0.1, puis imprime chaque changement
/// de l'état `focus` avec l'heure locale. Se lance au banc, par Djoko : l'ordre part à la vraie caméra.
public enum FocusCommand {
    public static let timeout: TimeInterval = 10
    public static let usage = """
    usage : ptzd focus at <x> <y>      (point 0…1 depuis le coin haut gauche)
            ptzd focus manual <0-1>    (0 = loin, 1 = proche)
            ptzd focus auto
            ptzd focus watch           (observe l'état pendant 10 s, sans ordre)
    """

    public enum Request: Equatable, Sendable {
        case at(x: Double, y: Double)
        case manual(Double)
        case auto
        case watch
    }

    /// Les arguments qui suivent `focus` ; nil si la ligne est invalide.
    public static func parse(_ arguments: [String]) -> Request? {
        let numbers = arguments.dropFirst().map(Double.init)
        guard !numbers.contains(where: { $0 == nil || !($0!.isFinite) }) else { return nil }
        let values = numbers.compactMap { $0 }
        switch (arguments.first, values.count) {
        case ("at", 2) where values.allSatisfy { (0...1).contains($0) }:
            return .at(x: values[0], y: values[1])
        case ("manual", 1) where (0...1).contains(values[0]):
            return .manual(values[0])
        case ("auto", 0):
            return .auto
        case ("watch", 0):
            return .watch
        default:
            return nil
        }
    }

    public static func describe(_ state: FocusState?) -> String {
        switch state {
        case nil: "absent (ptzd d'avant la mise au point)"
        case .auto?: "auto"
        case .searching?: "recherche en cours"
        case let .locked(value)?: "verrouillée à \(String(format: "%.2f", value))"
        case let .manual(value)?: "manuelle à \(String(format: "%.2f", value))"
        case let .unavailable(reason)?: "indisponible (\(reason.rawValue))"
        }
    }

    /// La commande a fini : l'état voulu est atteint, ou la mise au point est indisponible.
    static func isFinal(_ state: FocusState?, for request: Request) -> Bool {
        switch (state, request) {
        case (.unavailable?, _):
            return true
        case (.locked?, .at), (.manual?, .manual), (.auto?, .auto):
            return true
        default:
            return false
        }
    }

    /// Succès de la commande d'après le dernier état vu.
    static func succeeded(_ state: FocusState?, for request: Request) -> Bool {
        switch (state, request) {
        case (_, .watch): true
        case (.locked?, .at), (.manual?, .manual), (.auto?, .auto): true
        default: false
        }
    }

    /// Envoie l'ordre, imprime les changements de `focus` jusqu'au résultat ou à `timeout` secondes. Code de sortie.
    public static func run(_ request: Request, port: Int, timeout: TimeInterval = timeout) async -> Int32 {
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
        let outcome = await withTaskGroup(of: Int32?.self) { group in
            group.addTask { await exchange(task, request) }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let first = await group.next() ?? nil
            task.cancel(with: .normalClosure, reason: nil)
            group.cancelAll()
            return first
        }
        guard let status = outcome else {
            print("Délai de \(Int(timeout)) s écoulé.")
            return request == .watch ? 0 : 1
        }
        return status
    }

    private static func exchange(_ task: URLSessionWebSocketTask, _ request: Request) async -> Int32? {
        do {
            switch request {
            case let .at(x, y): try await task.send(.string(try NacelleCodec.encode(.focusAt(x: x, y: y))))
            case let .manual(value): try await task.send(.string(try NacelleCodec.encode(.focusManual(value: value))))
            case .auto: try await task.send(.string(try NacelleCodec.encode(.focusAuto)))
            case .watch: break
            }
            let time = DateFormatter()
            time.dateFormat = "HH:mm:ss.SSS"
            // Le premier état reçu est celui d'avant l'ordre : imprimé, jamais final.
            var baseline = true
            var last: FocusState?
            while true {
                guard case let .string(text) = try await task.receive() else { continue }
                switch try NacelleCodec.decodeServer(text) {
                case let .state(snapshot):
                    guard baseline || snapshot.focus != last else { continue }
                    print("\(time.string(from: Date()))  focus : \(describe(snapshot.focus))")
                    last = snapshot.focus
                    if !baseline, isFinal(last, for: request) {
                        return succeeded(last, for: request) ? 0 : 1
                    }
                    baseline = false
                case let .error(_, message):
                    print("\(time.string(from: Date()))  ptzd refuse : \(message)")
                    return 1
                default:
                    continue
                }
            }
        } catch {
            print("ptzd ne répond pas : le service est-il lancé ?")
            return 1
        }
    }
}
