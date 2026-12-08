import Foundation

/// Paramètres H.264 lus dans `avcC` : de quoi créer le décodeur.
public struct FMP4Parameters: Equatable, Sendable {
    public var sps: [Data]
    public var pps: [Data]
    /// Longueur des préfixes de taille des NAL dans les échantillons (1, 2 ou 4).
    public var nalLengthSize: Int
}

/// Un échantillon vidéo : octets AVCC (NAL précédés de leur longueur).
public struct FMP4Sample: Equatable, Sendable {
    public var data: Data
    public var isKeyframe: Bool
}

public enum FMP4Event: Equatable, Sendable {
    case parameters(FMP4Parameters)
    case sample(FMP4Sample)
}

public enum FMP4Error: Error, Equatable, Sendable {
    case boxTooLarge(Int)
    case malformed(String)
}

/// Démultiplexeur du mp4 fragmenté que sert go2rtc : octets en entrée, dans n'importe quel découpage ; paramètres et
/// échantillons de la piste `avc1` en sortie. Sans état partagé, `Sendable`, et jamais de plantage sur un flux
/// corrompu ou hostile : une erreur, après quoi le démultiplexeur reste en erreur (le lecteur rouvre le flux).
///
/// Forme de go2rtc : `ftyp`, `moov` (avcC, trex), puis des paires `moof` + `mdat` d'un échantillon, dont la taille et
/// les drapeaux sont dans `tfhd` (`trun` ne porte que le décalage des données). ffmpeg écrit plutôt les tailles dans
/// `trun`, par groupes : les deux sont lues.
public struct FMP4Demuxer: Sendable {
    /// Plus grande boîte acceptée : une image de la caméra tient très en dessous.
    static let maxBoxSize = 8 * 1024 * 1024
    /// Garde contre un `trun` qui annonce des milliards d'échantillons.
    static let maxSamplesPerRun = 100_000

    private struct Video {
        var id: UInt32
        var defaultSize: Int
        var defaultFlags: UInt32
    }

    private var buffer: [UInt8] = []
    private var failure: FMP4Error?
    private var video: Video?
    /// Le dernier `moof`, complet, en attente de son `mdat` (les décalages de données le prennent pour origine).
    private var pendingMoof: [UInt8]?

    public init() {}

    public mutating func append(_ chunk: Data) throws -> [FMP4Event] {
        if let failure { throw failure }
        buffer.append(contentsOf: chunk)
        var events: [FMP4Event] = []
        // Le tampon est lu par indice et compacté une seule fois : pas de `removeFirst` par boîte (quadratique sur un gros
        // morceau rempli de petites boîtes).
        var offset = 0
        do {
            while let box = try nextBox(at: offset) {
                offset += box.bytes.count
                try handle(box, into: &events)
            }
            buffer.removeFirst(offset)
        } catch let error as FMP4Error {
            failure = error
            buffer = []
            pendingMoof = nil
            throw error
        }
        return events
    }

    // MARK: Boîtes de premier niveau

    private struct TopBox {
        var type: String
        /// La boîte entière, en-tête compris.
        var bytes: [UInt8]
        var headerLength: Int
    }

    /// La prochaine boîte entière du tampon, ou nil tant qu'elle n'est pas arrivée. Refuse dès l'en-tête une boîte trop
    /// grande, sans attendre ses octets.
    private func nextBox(at start: Int) throws -> TopBox? {
        guard buffer.count - start >= 8 else { return nil }
        var size = Int(Self.u32(buffer, start))
        let type = Self.fourCC(buffer, start + 4)
        var header = 8
        if size == 1 {
            guard buffer.count - start >= 16 else { return nil }
            let large = Self.u64(buffer, start + 8)
            guard large <= UInt64(Self.maxBoxSize) else {
                throw FMP4Error.boxTooLarge(Int(clamping: large))
            }
            size = Int(large)
            header = 16
        } else if size == 0 {
            throw FMP4Error.malformed("boîte sans taille")
        }
        guard size >= header else { throw FMP4Error.malformed("boîte \(type) plus petite que son en-tête") }
        guard size <= Self.maxBoxSize else { throw FMP4Error.boxTooLarge(size) }
        guard buffer.count - start >= size else { return nil }
        let bytes = Array(buffer[start..<(start + size)])
        return TopBox(type: type, bytes: bytes, headerLength: header)
    }

    private mutating func handle(_ box: TopBox, into events: inout [FMP4Event]) throws {
        switch box.type {
        case "moov":
            pendingMoof = nil
            let (parameters, track) = try Self.parseMoov(box.bytes, from: box.headerLength)
            video = track
            events.append(.parameters(parameters))
        case "moof":
            guard video != nil else { throw FMP4Error.malformed("moof avant moov") }
            pendingMoof = box.bytes
        case "mdat":
            guard let moof = pendingMoof, let video else { return }
            pendingMoof = nil
            for sample in try Self.samples(moof: moof, mdat: box.bytes, video: video) {
                events.append(.sample(sample))
            }
        default:
            // `ftyp`, `styp`, `free`, `mfra`… : sans intérêt, et ils coupent le lien entre un `moof` et son `mdat`.
            pendingMoof = nil
        }
    }

    // MARK: moov

    private struct Child {
        var type: String
        var body: Range<Int>
    }

    /// Les boîtes filles dans `range` ; une boîte qui déborde est une erreur.
    private static func children(_ bytes: [UInt8], in range: Range<Int>) throws -> [Child] {
        var result: [Child] = []
        var offset = range.lowerBound
        while offset < range.upperBound {
            guard range.upperBound - offset >= 8 else { throw FMP4Error.malformed("boîte fille tronquée") }
            var size = Int(u32(bytes, offset))
            let type = fourCC(bytes, offset + 4)
            var header = 8
            if size == 1 {
                guard range.upperBound - offset >= 16 else { throw FMP4Error.malformed("boîte fille tronquée") }
                let large = u64(bytes, offset + 8)
                guard large <= UInt64(maxBoxSize) else { throw FMP4Error.boxTooLarge(Int(clamping: large)) }
                size = Int(large)
                header = 16
            } else if size == 0 {
                size = range.upperBound - offset
            }
            guard size >= header, offset + size <= range.upperBound else {
                throw FMP4Error.malformed("boîte \(type) déborde")
            }
            result.append(Child(type: type, body: (offset + header)..<(offset + size)))
            offset += size
        }
        return result
    }

    private static func child(_ bytes: [UInt8], in range: Range<Int>, _ type: String) throws -> Child? {
        try children(bytes, in: range).first { $0.type == type }
    }

    private static func parseMoov(_ bytes: [UInt8], from header: Int) throws -> (FMP4Parameters, Video) {
        var found: (id: UInt32, parameters: FMP4Parameters)?
        var trex: [UInt32: (size: Int, flags: UInt32)] = [:]
        for part in try children(bytes, in: header..<bytes.count) {
            if part.type == "trak", found == nil {
                found = try parseTrak(bytes, in: part.body)
            } else if part.type == "mvex" {
                for entry in try children(bytes, in: part.body) where entry.type == "trex" {
                    // version et drapeaux, track_ID, description, durée, taille, drapeaux : 6 mots de 4 octets
                    guard entry.body.count >= 24 else { throw FMP4Error.malformed("trex tronquée") }
                    let base = entry.body.lowerBound
                    trex[u32(bytes, base + 4)] = (Int(u32(bytes, base + 16)), u32(bytes, base + 20))
                }
            }
        }
        guard let found else { throw FMP4Error.malformed("aucune piste avc1 dans moov") }
        let defaults = trex[found.id]
        return (
            found.parameters,
            Video(id: found.id, defaultSize: defaults?.size ?? 0, defaultFlags: defaults?.flags ?? 0)
        )
    }

    /// La piste si elle est vidéo `avc1` : son identifiant (tkhd) et les paramètres de son `avcC`.
    private static func parseTrak(_ bytes: [UInt8], in range: Range<Int>) throws -> (id: UInt32, parameters: FMP4Parameters)? {
        guard let tkhd = try child(bytes, in: range, "tkhd"), tkhd.body.count >= 24 else { return nil }
        let version = bytes[tkhd.body.lowerBound]
        let idOffset = tkhd.body.lowerBound + (version == 1 ? 20 : 12)
        guard idOffset + 4 <= tkhd.body.upperBound else { throw FMP4Error.malformed("tkhd tronquée") }
        let id = u32(bytes, idOffset)
        guard let mdia = try child(bytes, in: range, "mdia"),
              let minf = try child(bytes, in: mdia.body, "minf"),
              let stbl = try child(bytes, in: minf.body, "stbl"),
              let stsd = try child(bytes, in: stbl.body, "stsd"),
              stsd.body.count >= 8
        else { return nil }
        let entries = (stsd.body.lowerBound + 8)..<stsd.body.upperBound
        guard let avc1 = try child(bytes, in: entries, "avc1") else { return nil }
        // VisualSampleEntry : 78 octets avant les boîtes filles.
        guard avc1.body.count >= 78 else { throw FMP4Error.malformed("avc1 tronquée") }
        let inner = (avc1.body.lowerBound + 78)..<avc1.body.upperBound
        guard let avcC = try child(bytes, in: inner, "avcC") else { throw FMP4Error.malformed("avc1 sans avcC") }
        return (id, try parseAvcC(bytes, in: avcC.body))
    }

    private static func parseAvcC(_ bytes: [UInt8], in range: Range<Int>) throws -> FMP4Parameters {
        var cursor = range.lowerBound
        func take(_ count: Int) throws -> Range<Int> {
            guard count >= 0, cursor + count <= range.upperBound else { throw FMP4Error.malformed("avcC tronquée") }
            defer { cursor += count }
            return cursor..<(cursor + count)
        }
        let head = try take(6)
        guard bytes[head.lowerBound] == 1 else { throw FMP4Error.malformed("version d'avcC inconnue") }
        let nalLength = Int(bytes[head.lowerBound + 4] & 0x03) + 1
        guard [1, 2, 4].contains(nalLength) else { throw FMP4Error.malformed("longueur de NAL \(nalLength)") }
        var sps: [Data] = []
        for _ in 0..<Int(bytes[head.lowerBound + 5] & 0x1F) {
            let length = try take(2)
            sps.append(Data(bytes[try take(Int(u16(bytes, length.lowerBound)))]))
        }
        var pps: [Data] = []
        let count = try take(1)
        for _ in 0..<Int(bytes[count.lowerBound]) {
            let length = try take(2)
            pps.append(Data(bytes[try take(Int(u16(bytes, length.lowerBound)))]))
        }
        guard !sps.isEmpty, !pps.isEmpty, !sps.contains(where: \.isEmpty), !pps.contains(where: \.isEmpty) else {
            throw FMP4Error.malformed("avcC sans SPS ou PPS")
        }
        return FMP4Parameters(sps: sps, pps: pps, nalLengthSize: nalLength)
    }

    // MARK: moof + mdat

    private static func samples(moof: [UInt8], mdat: [UInt8], video: Video) throws -> [FMP4Sample] {
        // Les décalages de données ont le début du `moof` pour origine (default-base-is-moof) : on les lit dans le
        // `moof` et le `mdat` mis bout à bout.
        let combined = moof + mdat
        let moofHeader = u32(moof, 0) == 1 ? 16 : 8
        var result: [FMP4Sample] = []
        // Octets d'échantillons produits pour ce fragment : plusieurs `trun` peuvent pointer le même `mdat`, et la somme ne
        // doit pas le dépasser (sinon un petit fragment fait copier des téraoctets).
        var produced = 0
        // Échantillons annoncés pour ce fragment, tous `trun` confondus : la boucle ne tourne jamais plus que le plafond.
        var announced = 0
        for traf in try children(moof, in: moofHeader..<moof.count) where traf.type == "traf" {
            let parts = try children(moof, in: traf.body)
            guard let tfhd = parts.first(where: { $0.type == "tfhd" }), tfhd.body.count >= 8 else {
                throw FMP4Error.malformed("traf sans tfhd")
            }
            let flags = u32(moof, tfhd.body.lowerBound) & 0x00FF_FFFF
            guard u32(moof, tfhd.body.lowerBound + 4) == video.id else { continue }
            var cursor = tfhd.body.lowerBound + 8
            func field(_ present: Bool, _ width: Int) throws -> UInt64? {
                guard present else { return nil }
                guard cursor + width <= tfhd.body.upperBound else { throw FMP4Error.malformed("tfhd tronquée") }
                defer { cursor += width }
                return width == 8 ? u64(moof, cursor) : UInt64(u32(moof, cursor))
            }
            if try field(flags & 0x1 != 0, 8) != nil {
                throw FMP4Error.malformed("base-data-offset non pris en charge")
            }
            _ = try field(flags & 0x2 != 0, 4)
            _ = try field(flags & 0x8 != 0, 4)
            let defaultSize = try field(flags & 0x10 != 0, 4).map { Int($0) } ?? video.defaultSize
            let defaultFlags = try field(flags & 0x20 != 0, 4).map { UInt32($0) } ?? video.defaultFlags

            var next = moof.count + 8
            for run in parts where run.type == "trun" {
                guard run.body.count >= 8 else { throw FMP4Error.malformed("trun tronquée") }
                let runFlags = u32(moof, run.body.lowerBound) & 0x00FF_FFFF
                let count = Int(u32(moof, run.body.lowerBound + 4))
                guard count <= maxSamplesPerRun else { throw FMP4Error.malformed("trun de \(count) échantillons") }
                announced += count
                guard announced <= maxSamplesPerRun else {
                    throw FMP4Error.malformed("fragment de plus de \(maxSamplesPerRun) échantillons")
                }
                var position = run.body.lowerBound + 8
                if runFlags & 0x1 != 0 {
                    guard position + 4 <= run.body.upperBound else { throw FMP4Error.malformed("trun tronquée") }
                    next = Int(Int32(bitPattern: u32(moof, position)))
                    position += 4
                }
                var firstFlags: UInt32?
                if runFlags & 0x4 != 0 {
                    guard position + 4 <= run.body.upperBound else { throw FMP4Error.malformed("trun tronquée") }
                    firstFlags = u32(moof, position)
                    position += 4
                }
                let entry = [0x100, 0x200, 0x400, 0x800].filter { runFlags & $0 != 0 }.count * 4
                guard position + count * entry <= run.body.upperBound else { throw FMP4Error.malformed("trun tronquée") }
                for index in 0..<count {
                    var at = position + index * entry
                    if runFlags & 0x100 != 0 { at += 4 }
                    var size = defaultSize
                    if runFlags & 0x200 != 0 {
                        size = Int(u32(moof, at))
                        at += 4
                    }
                    var sampleFlags = defaultFlags
                    if runFlags & 0x400 != 0 {
                        sampleFlags = u32(moof, at)
                    } else if index == 0, let firstFlags {
                        sampleFlags = firstFlags
                    }
                    guard size >= 0, size <= maxBoxSize else { throw FMP4Error.boxTooLarge(size) }
                    // Un échantillon vide n'existe pas dans un flux vidéo sain : il ne sert qu'à faire tourner la boucle.
                    guard size > 0 else { throw FMP4Error.malformed("échantillon de taille nulle") }
                    guard next >= 0, next + size <= combined.count else {
                        throw FMP4Error.malformed("échantillon hors du mdat")
                    }
                    produced += size
                    guard produced <= mdat.count else {
                        throw FMP4Error.malformed("échantillons plus gros que le mdat")
                    }
                    // sample_is_non_sync_sample : bit 16.
                    result.append(
                        FMP4Sample(data: Data(combined[next..<(next + size)]), isKeyframe: sampleFlags & 0x0001_0000 == 0)
                    )
                    next += size
                }
            }
        }
        return result
    }

    // MARK: Lecture d'entiers (grand-boutiste)

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }

    private static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        UInt64(u32(bytes, offset)) << 32 | UInt64(u32(bytes, offset + 4))
    }

    private static func fourCC(_ bytes: [UInt8], _ offset: Int) -> String {
        String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self)
    }
}
