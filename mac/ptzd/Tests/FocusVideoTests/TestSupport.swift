import Foundation
import os
import Testing
@testable import FocusVideo

/// Octets de boîtes mp4 fabriqués à la main, pour les cas que la fixture ne couvre pas.
enum Box {
    static func u32(_ value: Int) -> [UInt8] {
        let v = UInt32(truncatingIfNeeded: value)
        return [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }

    static func u16(_ value: Int) -> [UInt8] {
        [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    static func make(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        u32(8 + payload.count) + Array(type.utf8) + payload
    }

    static let sps: [UInt8] = [0x67, 0x42, 0xC0, 0x28, 0xDA, 0x01, 0x40, 0x16, 0xE8]
    static let pps: [UInt8] = [0x68, 0xCE, 0x3C, 0x80]

    static func avcC() -> [UInt8] {
        [1, 66, 0xC0, 40, 0xFF, 0xE1] + u16(sps.count) + sps + [1] + u16(pps.count) + pps
    }

    /// `moov` à la forme de go2rtc : un `trak` vidéo (avc1 + avcC) d'identifiant 1, un `trak` audio (mp4a) d'identifiant 2.
    static func moov(videoTrack: Int = 1, audioTrack: Int? = 2) -> [UInt8] {
        func trak(id: Int, entry: [UInt8]) -> [UInt8] {
            let tkhd = make("tkhd", [0, 0, 0, 7] + u32(0) + u32(0) + u32(id) + [UInt8](repeating: 0, count: 68))
            let stsd = make("stsd", [0, 0, 0, 0] + u32(1) + entry)
            return make("trak", tkhd + make("mdia", make("minf", make("stbl", stsd))))
        }
        let avc1 = make("avc1", [UInt8](repeating: 0, count: 78) + make("avcC", avcC()))
        let mp4a = make("mp4a", [UInt8](repeating: 0, count: 28))
        func trex(_ id: Int) -> [UInt8] {
            make("trex", [0, 0, 0, 0] + u32(id) + u32(1) + u32(0) + u32(0) + u32(0))
        }
        var body = make("mvhd", [UInt8](repeating: 0, count: 100)) + trak(id: videoTrack, entry: avc1)
        var mvex = trex(videoTrack)
        if let audioTrack {
            body += trak(id: audioTrack, entry: mp4a)
            mvex += trex(audioTrack)
        }
        return make("moov", body + make("mvex", mvex))
    }

    /// `moof` + `mdat` à la forme de go2rtc : un échantillon, taille et drapeaux dans `tfhd` (0x020038), `trun` réduit au
    /// décalage des données (0x000001). `sizeInTrun` fabrique la forme d'ffmpeg (taille dans `trun`) pour comparer.
    static func fragment(track: Int = 1, sequence: Int = 1, sample: [UInt8], keyframe: Bool, sizeInTrun: Bool = false) -> [UInt8] {
        let flags = keyframe ? 0x0200_0000 : 0x0101_0000
        let tfhd = make("tfhd", [0, 0x02, 0x00, 0x38] + u32(track) + u32(3000) + u32(sizeInTrun ? 0 : sample.count) + u32(flags))
        let tfdt = make("tfdt", [1, 0, 0, 0] + [UInt8](repeating: 0, count: 8))
        func trun(offset: Int) -> [UInt8] {
            if sizeInTrun {
                return make("trun", [0, 0, 0x02, 0x01] + u32(1) + u32(offset) + u32(sample.count))
            }
            return make("trun", [0, 0, 0, 0x01] + u32(1) + u32(offset))
        }
        let mfhd = make("mfhd", [0, 0, 0, 0] + u32(sequence))
        let trafSize = 8 + tfhd.count + tfdt.count + trun(offset: 0).count
        let moofSize = 8 + mfhd.count + trafSize
        let moof = make("moof", mfhd + make("traf", tfhd + tfdt + trun(offset: moofSize + 8)))
        return moof + make("mdat", sample)
    }

    /// Les boîtes de premier niveau d'un fichier : type et plage d'octets.
    static func topLevel(_ bytes: [UInt8]) -> [(type: String, range: Range<Int>)] {
        var result: [(String, Range<Int>)] = []
        var offset = 0
        while offset + 8 <= bytes.count {
            let size = bytes[offset..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) }
            let type = String(decoding: bytes[(offset + 4)..<(offset + 8)], as: UTF8.self)
            guard size >= 8, offset + size <= bytes.count else { break }
            result.append((type, offset..<(offset + size)))
            offset += size
        }
        return result
    }
}

enum Fixture {
    /// La mire synthétique (`testsrc2`), mp4 fragmenté par ffmpeg : 60 images de 640 × 360, une image clé par seconde.
    static func data() throws -> Data {
        let bundle = Bundle.module
        let url = try #require(bundle.url(forResource: "mire", withExtension: "mp4"))
        return try Data(contentsOf: url)
    }

    /// Les événements de la fixture entière.
    static func events() throws -> [FMP4Event] {
        var demuxer = FMP4Demuxer()
        return try demuxer.append(try data())
    }

    static func samples() throws -> [FMP4Sample] {
        try events().compactMap { if case .sample(let sample) = $0 { sample } else { nil } }
    }

    /// La fixture remise à la forme de go2rtc : `ftyp`, `moov` d'ffmpeg, puis un `moof` + `mdat` par échantillon, la
    /// taille dans `tfhd`.
    static func go2rtcShaped() throws -> Data {
        let file = [UInt8](try data())
        let boxes = Box.topLevel(file)
        var out: [UInt8] = []
        for box in boxes where box.type == "ftyp" || box.type == "moov" {
            out += file[box.range]
        }
        for (index, sample) in try samples().enumerated() {
            out += Box.fragment(sequence: index + 1, sample: [UInt8](sample.data), keyframe: sample.isKeyframe)
        }
        return Data(out)
    }
}

/// Attente bornée (5 s au plus) d'une condition sur le fil principal.
@MainActor
func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > end { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// Faux réseau : sert ce qu'on lui dit, sans socket. La forme de la réponse est celle de go2rtc (200, `video/mp4`,
/// corps sans longueur, envoyé en morceaux).
final class StubProtocol: URLProtocol {
    enum Behavior: Sendable {
        /// Sert tout, puis termine proprement.
        case serve(Data)
        /// Sert `bytes` octets, puis ne dit plus rien jusqu'à l'annulation.
        case hang(Data, bytes: Int)
        case status(Int)
    }

    struct State {
        var behavior: Behavior = .status(404)
        var requests: [URL] = []
        var stopped = 0
    }

    static let state = OSAllocatedUnfairLock(initialState: State())

    static func reset(_ behavior: Behavior) {
        state.withLock { $0 = State(behavior: behavior) }
    }

    static var requestCount: Int { state.withLock { $0.requests.count } }
    static var stoppedCount: Int { state.withLock { $0.stopped } }
    static var requests: [URL] { state.withLock { $0.requests } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let behavior = Self.state.withLock { state -> Behavior in
            state.requests.append(url)
            return state.behavior
        }
        let code: Int
        if case .status(let value) = behavior { code = value } else { code = 200 }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "video/mp4"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        switch behavior {
        case .status:
            client?.urlProtocolDidFinishLoading(self)
        case .serve(let data):
            send(data)
            client?.urlProtocolDidFinishLoading(self)
        case .hang(let data, let bytes):
            send(data.prefix(bytes))
        }
    }

    override func stopLoading() {
        Self.state.withLock { $0.stopped += 1 }
    }

    private func send(_ data: Data) {
        var offset = 0
        while offset < data.count {
            let end = min(offset + 4096, data.count)
            client?.urlProtocol(self, didLoad: Data(data[offset..<end]))
            offset = end
        }
    }
}
