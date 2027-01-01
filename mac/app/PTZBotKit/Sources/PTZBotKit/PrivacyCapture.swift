import Foundation

/// Ce que le yaml de go2rtc cite pour choisir entre la caméra et la vie privée (`PrivacyCapture`).
public struct CaptureSwitch: Equatable, Sendable {
    /// Le lanceur, un script pour `/bin/sh`.
    public var script: String
    /// Le fichier dont l'existence autorise à ouvrir la caméra et le micro.
    public var permit: String
    /// L'image « Vie privée activée » ; nil si elle n'a pas pu être écrite : fond noir seul.
    public var card: String?

    public init(script: String, permit: String, card: String?) {
        self.script = script
        self.permit = permit
        self.card = card
    }
}

/// La caméra et son micro fermés pendant la vie privée (spec B3 § 18). Un flux ouvert réveille la caméra dès que macOS le
/// relance, ce qu'il fait à chaque réorganisation des écrans : l'objectif se redressait, image et micro actifs, jusqu'à la
/// relecture de ptzd (constat du 01/01/2027).
///
/// go2rtc lance ses deux captures par un script, qui choisit : la caméra (ou le micro) si le fichier d'autorisation existe,
/// sinon une image fixe (ou du silence), au même format. À chaque bascule, PTZBot pose ou retire l'autorisation, puis arrête
/// en douceur les ffmpeg de l'autre sorte ; go2rtc relance aussitôt une source qui s'arrête, sans couper ses clients. Sans
/// autorisation, rien n'ouvre la caméra ; une autorisation impossible à retirer se voit dans le journal. Tant que dure la vie
/// privée, les processus sont relus de loin en loin : une caméra rouverte malgré tout est refermée.
@MainActor
public final class PrivacyCapture {
    /// Les arrêts demandés : un relevé des processus à chaque délai, jusqu'à deux relevés de suite sans ffmpeg à arrêter (le
    /// script a pu lire l'autorisation juste avant la bascule). Un ffmpeg figé ne sort qu'au quatrième SIGTERM.
    static let passDelays: [TimeInterval] = [0, 1, 1, 1, 1, 1, 5, 5, 5, 10]
    static let cleanPasses = 2
    /// Ensuite, tant que dure la vie privée.
    static let watchInterval: TimeInterval = 30

    /// La vie privée est demandée : caméra et micro fermés.
    public private(set) var isPrivate: Bool
    /// Le gardien du go2rtc en cours ; nil : arrêté, ou fichier personnalisé, dont les ffmpeg ne sont pas à PTZBot.
    public var gardien: @MainActor () -> pid_t? = { nil }

    private let script: URL
    private let permit: URL
    private let card: URL
    private let processes: any ProcessListing
    private let scheduler: any Scheduler
    private let terminate: @MainActor (pid_t) -> Void
    private let log: @MainActor (String) -> Void
    /// La hauteur de la vidéo du dernier lancement.
    private var videoHeight: Int?
    private var pending: (any Cancellable)?
    private var pass: Task<Void, Never>?
    /// Change à chaque bascule : un relevé demandé pour la précédente n'arrête plus rien.
    private var ticket = 0

    public init(directory: URL, isPrivate: Bool, processes: any ProcessListing, scheduler: any Scheduler,
                terminate: @escaping @MainActor (pid_t) -> Void, log: @escaping @MainActor (String) -> Void) {
        script = directory.appending(path: "capture.sh")
        permit = directory.appending(path: "camera-autorisee")
        card = directory.appending(path: "vie-privee.png")
        self.isPrivate = isPrivate
        self.processes = processes
        self.scheduler = scheduler
        self.terminate = terminate
        self.log = log
    }

    /// Celui de l'app. Au lancement, go2rtc peut partir avant la première réponse de ptzd : l'état que ptzd a retenu décide.
    public static func system(paths: AppPaths, scheduler: any Scheduler) -> PrivacyCapture {
        PrivacyCapture(directory: paths.support, isPrivate: retainedPrivacy(at: paths.ptzdState), processes: SystemProcessListing(),
                       scheduler: scheduler, terminate: { kill($0, SIGTERM) }, log: { Go2RTCJournal.append($0, to: paths.go2rtcLog) })
    }

    /// La vie privée retenue par ptzd (`state.json`), lue comme lui : sans fichier, non ; illisible, oui par
    /// précaution ; oui aussi si la caméra est restée dans son mode natif.
    static func retainedPrivacy(at url: URL) -> Bool {
        struct Retained: Decodable { var privacy: Bool; var native: Bool? }
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let data = try? Data(contentsOf: url), let state = try? JSONDecoder().decode(Retained.self, from: data) else { return true }
        return state.privacy || state.native == true
    }

    // MARK: - Fichiers

    /// Avant chaque lancement de go2rtc : le script, l'image et l'autorisation. Échoue si le script ne peut pas être écrit.
    public func prepare(videoHeight: Int) throws -> CaptureSwitch {
        self.videoHeight = videoHeight
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.scriptText.utf8).write(to: script, options: .atomic)
        let hasCard = writeCard()
        applyPermit()
        if isPrivate {
            // La veille repart pour ce go2rtc-là, une seule à la fois.
            ticket += 1
            pending?.cancel()
            schedulePass(Self.passDelays.count, clean: Self.cleanPasses, ticket: ticket)
        }
        return CaptureSwitch(script: script.path, permit: permit.path, card: hasCard ? card.path : nil)
    }

    private func writeCard() -> Bool {
        guard let videoHeight, let data = PrivacyCard.png(text: Labels.privacyCard, videoHeight: videoHeight) else { return false }
        return (try? data.write(to: card, options: .atomic)) != nil
    }

    private func applyPermit() {
        let files = FileManager.default
        if isPrivate {
            try? files.removeItem(at: permit)
            if files.fileExists(atPath: permit.path) {
                log("vie privée : l'autorisation d'ouvrir la caméra n'a pas pu être retirée")
            }
        } else if !files.createFile(atPath: permit.path, contents: nil) {
            log("l'autorisation d'ouvrir la caméra n'a pas pu être écrite : le flux reste sur l'image de la vie privée")
        }
    }

    /// Le lanceur : `capture.sh <autorisation> <ffmpeg> <caméra…> -- <vie privée…> -- <commun…>`. Il garde les arguments de
    /// la partie choisie et ceux communs, puis devient ffmpeg (`exec`) : même processus, même nom.
    static let scriptText = """
    #!/bin/sh
    # Écrit par PTZBot : ne pas modifier, PTZBot le réécrit. / Written by PTZBot: do not edit, PTZBot rewrites it.
    permit=$1
    ffmpeg=$2
    shift 2
    wanted=private
    [ -e "$permit" ] && wanted=camera
    part=camera
    left=$#
    while [ "$left" -gt 0 ]; do
      word=$1
      shift
      left=$((left - 1))
      if [ "$word" = "--" ]; then
        case $part in
          camera) part=private ;;
          private) part=common ;;
        esac
        continue
      fi
      if [ "$part" = common ] || [ "$part" = "$wanted" ]; then
        set -- "$@" "$word"
      fi
    done
    exec "$ffmpeg" "$@"

    """

    // MARK: - Bascule

    /// L'état de la vie privée vient de ptzd, à chaque état reçu. Hors connexion, le dernier état connu tient.
    public func setPrivate(_ value: Bool) {
        guard value != isPrivate else { return }
        isPrivate = value
        applyPermit()
        ticket += 1
        pending?.cancel()
        pending = nil
        guard gardien() != nil else { return }
        log(value ? "vie privée : caméra et micro fermés, le flux montre l'image fixe" : "fin de la vie privée : caméra et micro rouverts")
        schedulePass(0, clean: 0, ticket: ticket)
    }

    /// La langue de l'app a changé : l'image est réécrite, et relue si elle est à l'écran.
    public func languageChanged() {
        guard writeCard(), isPrivate, let root = gardien() else { return }
        let processes = processes
        let current = ticket
        pass = Task { [weak self] in
            let output = await Task.detached { processes.psOutput() }.value
            guard let self, current == ticket, let output else { return }
            Self.captures(psOutput: output, root: root, marker: "movie=").forEach(terminate)
        }
    }

    /// Un relevé : aux délais de `passDelays`, puis tous les `watchInterval`.
    private func schedulePass(_ index: Int, clean: Int, ticket current: Int) {
        let delay = index < Self.passDelays.count ? Self.passDelays[index] : Self.watchInterval
        pending = scheduler.schedule(after: delay) { [weak self] in
            guard let self else { return }
            pending = nil
            let processes = processes
            pass = Task { [weak self] in
                let output = await Task.detached { processes.psOutput() }.value
                self?.read(output, index: index, clean: clean, ticket: current)
            }
        }
    }

    private func read(_ output: String?, index: Int, clean: Int, ticket current: Int) {
        guard current == ticket else { return }
        guard let root = gardien() else {
            // go2rtc arrêté ou en relance : la veille continue pour le suivant.
            if isPrivate {
                schedulePass(Self.passDelays.count, clean: Self.cleanPasses, ticket: current)
            }
            return
        }
        let wrong = output.map { Self.captures(psOutput: $0, root: root, marker: isPrivate ? "-f avfoundation" : "-f lavfi") }
        wrong?.forEach(terminate)
        // Propre : rien à arrêter, ni lanceur qui a peut-être déjà lu l'autorisation d'avant. Un relevé raté n'apprend rien.
        let isClean = wrong?.isEmpty == true && output.map { Self.isLaunching(psOutput: $0, root: root, script: script.path) } == false
        let clean = isClean ? clean + 1 : 0
        if clean == 1, let output {
            // La source du son vient de changer : go2rtc relance aussi le convertisseur Opus de l'iPhone, que le saut des
            // horodatages laisserait muet (constaté : quatre retours de son sur cinq perdus).
            Self.captures(psOutput: output, root: root, marker: "libopus").forEach(terminate)
        }
        if index == Self.passDelays.count - 1, clean < Self.cleanPasses {
            log(isPrivate ? "vie privée : la caméra ou le micro sont peut-être encore ouverts, ffmpeg ne s'arrête pas"
                : "fin de la vie privée : l'image fixe ne s'arrête pas")
        }
        if clean >= Self.cleanPasses || index + 1 >= Self.passDelays.count {
            guard isPrivate else { return }
            // Une caméra retrouvée ouverte pendant la veille : les relevés rapprochés reprennent.
            let reopened = index >= Self.passDelays.count && !(wrong?.isEmpty ?? true)
            schedulePass(reopened ? 1 : Self.passDelays.count, clean: clean, ticket: current)
        } else {
            schedulePass(index + 1, clean: clean, ticket: current)
        }
    }

    /// Un lanceur n'est pas encore devenu ffmpeg.
    static func isLaunching(psOutput: String, root: pid_t, script: String) -> Bool {
        CoreAudioDetector.descendants(psOutput: psOutput, root: root).contains { $0.command.hasPrefix("/bin/sh \(script) ") }
    }

    /// Les ffmpeg descendants de `root` dont la commande contient `marker`.
    static func captures(psOutput: String, root: pid_t, marker: String) -> [pid_t] {
        CoreAudioDetector.ffmpegs(psOutput: psOutput, root: root).filter { $0.command.contains(marker) }.map(\.pid)
    }

    /// Attend le relevé en cours (tests).
    func waitForPass() async {
        await pass?.value
    }
}
