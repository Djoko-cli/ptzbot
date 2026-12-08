import Foundation
import PTZCore
import os

/// Lecteur du flux local de go2rtc (mp4 fragmenté sur HTTP, décodé par VideoToolbox) ; mesure la netteté d'une zone sur
/// chaque image décodée.
///
/// Les rappels d'`URLSession` et de VideoToolbox arrivent sur d'autres fils : ils ne passent que par des types non
/// isolés (`StreamConnection`, `StreamPipeline`), et seul `DispatchQueue.main.async` + `assumeIsolated` revient ici.
@MainActor
public final class Go2rtcVideoReader: FocusVideoSource {
    public var point: FocusPoint? {
        didSet { zone.set(point) }
    }
    public var onMeasure: ((TimeInterval, Double) -> Void)?
    public var onStatus: ((FocusVideoStatus) -> Void)?
    public private(set) var isOpen = false

    private let url: URL?
    private let configuration: URLSessionConfiguration
    private let scheduler: any Scheduler
    private let log: LogSink
    private let zone = ZoneState()
    private var connection: StreamConnection?
    private var retry: (any Cancellable)?
    private var generation = 0
    private var failures = 0
    private var lastFailureLog: TimeInterval?

    /// Intervalle minimal entre deux lignes de journal d'échec (un lecteur qui réessaie sans fin n'inonde pas le journal).
    private static let logInterval: TimeInterval = 60

    public init(
        api: String, stream: String, configuration: URLSessionConfiguration, scheduler: any Scheduler,
        log: @escaping LogSink
    ) {
        self.url = Self.streamURL(api: api, stream: stream)
        // Copie : le lecteur règle l'attente de données sans toucher à la configuration reçue.
        let copy = (configuration.copy() as? URLSessionConfiguration) ?? configuration
        copy.timeoutIntervalForRequest = 10
        copy.requestCachePolicy = .reloadIgnoringLocalCacheData
        copy.urlCache = nil
        self.configuration = copy
        self.scheduler = scheduler
        self.log = log
    }

    /// `<api>/api/stream.mp4?src=<nom>&video=h264`, sans identifiants : une seule piste vidéo, pas d'audio.
    public nonisolated static func streamURL(api: String, stream: String) -> URL? {
        guard let base = URLComponents(string: api),
              let scheme = base.scheme, scheme == "http" || scheme == "https",
              let host = base.host, !host.isEmpty
        else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let name = stream.addingPercentEncoding(withAllowedCharacters: allowed), !name.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = base.port
        components.path = "/api/stream.mp4"
        components.percentEncodedQuery = "src=\(name)&video=h264"
        return components.url
    }

    public func open() {
        guard !isOpen else { return }
        guard url != nil else {
            log("Flux local : adresse de go2rtc invalide.")
            onStatus?(.interrupted("adresse de go2rtc invalide"))
            return
        }
        isOpen = true
        failures = 0
        startConnection()
    }

    public func close() {
        guard isOpen else { return }
        isOpen = false
        generation += 1
        retry?.cancel()
        retry = nil
        connection?.cancel()
        connection = nil
        onStatus?(.closed)
    }

    private func startConnection() {
        guard isOpen, connection == nil, let url else { return }
        retry = nil
        generation += 1
        onStatus?(.opening)
        let new = StreamConnection(
            url: url, configuration: configuration, zone: zone, openedAt: ProcessInfo.processInfo.systemUptime,
            sink: Self.sink(for: self, generation: generation)
        )
        connection = new
        new.start()
    }

    /// Reçoit les événements de la connexion, sur n'importe quel fil, et les rapporte au fil principal. Écrite hors de
    /// l'isolation : une closure écrite ici, dans le type `@MainActor`, planterait si un autre fil l'appelait.
    private nonisolated static func sink(for reader: Go2rtcVideoReader, generation: Int) -> @Sendable (StreamEvent) -> Void {
        { [weak reader] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    reader?.handle(event, generation: generation)
                }
            }
        }
    }

    private func handle(_ event: StreamEvent, generation: Int) {
        guard isOpen, generation == self.generation else { return }
        switch event {
        case .firstFrame(let delay):
            failures = 0
            onStatus?(.streaming(firstFrameDelay: delay))
        case .measure(let time, let value):
            onMeasure?(time, value)
        case .ended(let reason):
            connection?.cancel()
            connection = nil
            failures += 1
            onStatus?(.interrupted(reason))
            let now = scheduler.now
            if lastFailureLog == nil || now - (lastFailureLog ?? 0) >= Self.logInterval {
                lastFailureLog = now
                log("Flux local interrompu : \(reason). Nouvel essai dans \(Int(Self.retryDelay(failures))) s.")
            }
            retry = scheduler.schedule(after: Self.retryDelay(failures)) { [weak self] in
                self?.startConnection()
            }
        }
    }

    /// 1 s après la première interruption, puis 5 s tant que les échecs se suivent.
    private static func retryDelay(_ failures: Int) -> TimeInterval {
        failures <= 1 ? 1 : 5
    }
}

/// Ce que la connexion rapporte au lecteur.
enum StreamEvent: Sendable {
    case firstFrame(delay: TimeInterval)
    case measure(time: TimeInterval, value: Double)
    /// Flux fini ou en erreur ; le texte va au journal (jamais d'URL).
    case ended(String)
}

/// Le point mesuré, lu à chaque image par le fil du décodeur et changé à tout moment par le fil principal.
final class ZoneState: Sendable {
    private let value = OSAllocatedUnfairLock<FocusPoint?>(initialState: nil)

    func set(_ point: FocusPoint?) {
        value.withLock { $0 = point }
    }

    var point: FocusPoint? {
        value.withLock { $0 }
    }
}

/// Démultiplexeur et décodeur d'une connexion : touché par un seul fil à la fois (la file du délégué).
final class StreamPipeline: @unchecked Sendable {
    private var demuxer = FMP4Demuxer()
    private var decoder: H264Decoder?
    private let onFrame: @Sendable (DecodedFrame) -> Void

    init(onFrame: @escaping @Sendable (DecodedFrame) -> Void) {
        self.onFrame = onFrame
    }

    func feed(_ data: Data) throws {
        for event in try demuxer.append(data) {
            switch event {
            case .parameters(let parameters):
                // Le décodeur se recrée quand les paramètres changent.
                guard decoder?.parameters != parameters else { continue }
                decoder?.finish()
                decoder?.invalidate()
                decoder = try H264Decoder(parameters: parameters, onFrame: onFrame)
            case .sample(let sample):
                try decoder?.decode(sample)
            }
        }
    }

    /// Fin normale : attend les images en vol, pour que toutes soient mesurées avant l'événement de fin.
    func finish() {
        decoder?.finish()
        decoder?.invalidate()
        decoder = nil
    }

    func invalidate() {
        decoder?.invalidate()
        decoder = nil
    }
}

/// Une connexion HTTP au flux : une `URLSession` et sa tâche, sur une file de délégué sérielle à elle.
final class StreamConnection: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let configuration: URLSessionConfiguration
    private let zone: ZoneState
    private let openedAt: TimeInterval
    private let sink: @Sendable (StreamEvent) -> Void
    private let queue: OperationQueue
    private var session: URLSession?
    private var pipeline: StreamPipeline?
    /// Raison de l'échec décidée ici (réponse refusée, flux illisible), avant que l'annulation ne la masque.
    private var failureReason: String?
    private let firstFrameSent = OSAllocatedUnfairLock(initialState: false)
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    init(
        url: URL, configuration: URLSessionConfiguration, zone: ZoneState, openedAt: TimeInterval,
        sink: @escaping @Sendable (StreamEvent) -> Void
    ) {
        self.url = url
        self.configuration = configuration
        self.zone = zone
        self.openedAt = openedAt
        self.sink = sink
        self.queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "ptzd.focus-video"
        queue.qualityOfService = .userInitiated
        super.init()
    }

    func start() {
        pipeline = StreamPipeline { [weak self] frame in self?.frameDecoded(frame) }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        session.dataTask(with: url).resume()
    }

    /// Annule la tâche ; plus aucun événement ne part ensuite.
    func cancel() {
        cancelled.withLock { $0 = true }
        session?.invalidateAndCancel()
        queue.addOperation { [pipeline] in pipeline?.invalidate() }
    }

    private func emit(_ event: StreamEvent) {
        guard !cancelled.withLock({ $0 }) else { return }
        sink(event)
    }

    /// Sur un fil de VideoToolbox : l'heure d'arrivée se prend ici, puis la netteté de la zone courante.
    private func frameDecoded(_ frame: DecodedFrame) {
        let arrival = ProcessInfo.processInfo.systemUptime
        let first = firstFrameSent.withLock { sent -> Bool in
            defer { sent = true }
            return !sent
        }
        if first {
            emit(.firstFrame(delay: arrival - openedAt))
        }
        guard let point = zone.point else { return }
        let value = frame.withLuma { luma, width, height, bytesPerRow in
            let area = Sharpness.zone(center: point, frameWidth: width, frameHeight: height)
            return Sharpness.measure(luma: luma, width: width, height: height, bytesPerRow: bytesPerRow, zone: area)
        }
        emit(.measure(time: arrival, value: value))
    }

    // MARK: URLSessionDataDelegate (file du délégué)

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            failureReason = "réponse HTTP \(http.statusCode)"
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failureReason == nil, let pipeline else { return }
        do {
            try pipeline.feed(data)
        } catch {
            failureReason = "flux illisible"
            pipeline.invalidate()
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if let failureReason {
            emit(.ended(failureReason))
        } else if let error {
            // Le code seul : le texte de l'erreur peut recopier l'adresse.
            emit(.ended("erreur réseau (code \((error as NSError).code))"))
            pipeline?.invalidate()
        } else {
            pipeline?.finish()
            emit(.ended("flux terminé"))
        }
    }
}
