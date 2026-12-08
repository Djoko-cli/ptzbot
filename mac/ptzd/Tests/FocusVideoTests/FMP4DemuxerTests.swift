import Foundation
import Testing
@testable import FocusVideo

@Suite("Démultiplexeur mp4 fragmenté")
struct FMP4DemuxerTests {
    /// Fixture : `ffmpeg -f lavfi -i testsrc2=size=640x360:rate=30 -t 2 -c:v h264_videotoolbox -realtime 1 -g 30 -bf 0
    /// -b:v 150k -an -map_metadata -1 -fflags +bitexact -flags:v +bitexact
    /// -movflags frag_keyframe+empty_moov+default_base_moof mire.mp4`. ffmpeg écrit les tailles dans `trun` (deux
    /// fragments de 30 échantillons) ; go2rtc les écrit dans `tfhd` (un échantillon par fragment) : les deux formes
    /// sont testées.
    private func run(_ data: Data, chunk: Int) throws -> [FMP4Event] {
        var demuxer = FMP4Demuxer()
        var events: [FMP4Event] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            events += try demuxer.append(data[offset..<end])
            offset = end
        }
        return events
    }

    @Test func wholeFixture() throws {
        let events = try Fixture.events()
        guard case .parameters(let parameters) = try #require(events.first) else {
            Issue.record("les paramètres doivent venir en premier")
            return
        }
        #expect(parameters.nalLengthSize == 4)
        #expect(parameters.sps.count == 1 && parameters.pps.count == 1)
        #expect(parameters.sps[0].first.map { $0 & 0x1F } == 7)
        #expect(parameters.pps[0].first.map { $0 & 0x1F } == 8)
        let samples = try Fixture.samples()
        #expect(samples.count == 60)
        #expect(samples[0].isKeyframe)
        #expect(samples.filter(\.isKeyframe).count == 2)
        #expect(samples[30].isKeyframe)
        #expect(samples.allSatisfy { !$0.data.isEmpty })
    }

    @Test(arguments: [1, 7, 4096])
    func chunkingDoesNotChangeTheResult(chunk: Int) throws {
        let reference = try Fixture.events()
        #expect(try run(Fixture.data(), chunk: chunk) == reference)
    }

    @Test func go2rtcShapeSizeInTfhd() throws {
        let key: [UInt8] = [0, 0, 0, 2, 0x65, 0xAA]
        let delta: [UInt8] = [0, 0, 0, 3, 0x41, 0xBB, 0xCC]
        var stream = Box.make("ftyp", Array("isom".utf8) + Box.u32(0)) + Box.moov()
        stream += Box.fragment(sequence: 1, sample: key, keyframe: true)
        stream += Box.fragment(sequence: 2, sample: delta, keyframe: false)
        let expected: [FMP4Event] = [
            .parameters(FMP4Parameters(sps: [Data(Box.sps)], pps: [Data(Box.pps)], nalLengthSize: 4)),
            .sample(FMP4Sample(data: Data(key), isKeyframe: true)),
            .sample(FMP4Sample(data: Data(delta), isKeyframe: false)),
        ]
        #expect(try run(Data(stream), chunk: stream.count) == expected)
        #expect(try run(Data(stream), chunk: 1) == expected)
    }

    @Test func sizeInTrunShapeGivesTheSameSamples() throws {
        let key: [UInt8] = [0, 0, 0, 2, 0x65, 0xAA]
        var stream = Box.moov()
        stream += Box.fragment(sample: key, keyframe: true, sizeInTrun: true)
        let events = try run(Data(stream), chunk: 5)
        #expect(events.last == .sample(FMP4Sample(data: Data(key), isKeyframe: true)))
    }

    @Test func go2rtcShapedFixtureKeepsTheSixtySamples() throws {
        let shaped = try Fixture.go2rtcShaped()
        let samples = try run(shaped, chunk: 4096).compactMap { event -> FMP4Sample? in
            if case .sample(let sample) = event { sample } else { nil }
        }
        #expect(samples == (try Fixture.samples()))
    }

    @Test func onlyTheVideoTrackIsKept() throws {
        let audio: [UInt8] = [0xDE, 0xAD, 0xBE, 0xEF]
        let video: [UInt8] = [0, 0, 0, 2, 0x65, 0x01]
        var stream = Box.moov()
        stream += Box.fragment(track: 2, sample: audio, keyframe: true)
        stream += Box.fragment(track: 1, sequence: 2, sample: video, keyframe: true)
        let samples = try run(Data(stream), chunk: 3).compactMap { event -> FMP4Sample? in
            if case .sample(let sample) = event { sample } else { nil }
        }
        #expect(samples == [FMP4Sample(data: Data(video), isKeyframe: true)])
    }

    /// Un fragment hostile : deux `trun` dont les décalages pointent le même octet du `mdat`, chacun pour un échantillon de
    /// la taille entière du `mdat`. Pris un à un, ils sont valides ; ensemble, ils dépassent le `mdat`.
    @Test func runsReadingTheSameMdatTwiceAreRefused() throws {
        let payload = [UInt8](repeating: 0xAB, count: 64)
        func fragment(offset: Int) -> [UInt8] {
            func trun() -> [UInt8] {
                Box.make("trun", [0, 0, 0x02, 0x01] + Box.u32(1) + Box.u32(offset) + Box.u32(payload.count))
            }
            let tfhd = Box.make("tfhd", [0, 0x02, 0x00, 0x38] + Box.u32(1) + Box.u32(3000) + Box.u32(0) + Box.u32(0x0200_0000))
            let mfhd = Box.make("mfhd", [0, 0, 0, 0] + Box.u32(1))
            return Box.make("moof", mfhd + Box.make("traf", tfhd + trun() + trun())) + Box.make("mdat", payload)
        }
        let moofSize = fragment(offset: 0).count - (8 + payload.count)
        var stream = Box.moov()
        stream += fragment(offset: moofSize + 8)
        var demuxer = FMP4Demuxer()
        #expect(throws: FMP4Error.self) { _ = try demuxer.append(Data(stream)) }
    }

    /// Un fragment hostile : des centaines de `trun` sans champ par échantillon, taille par défaut nulle. Chaque échantillon
    /// ne produit rien, donc la garde sur les octets ne joue pas : seul un refus de la taille nulle ou un plafond par
    /// fragment évite des milliards de tours de boucle.
    @Test func zeroSizeSamplesAreRefusedQuickly() throws {
        let trun = Box.make("trun", [0, 0, 0, 0] + Box.u32(100_000))
        let tfhd = Box.make("tfhd", [0, 0x02, 0x00, 0x38] + Box.u32(1) + Box.u32(3000) + Box.u32(0) + Box.u32(0x0200_0000))
        let mfhd = Box.make("mfhd", [0, 0, 0, 0] + Box.u32(1))
        let runs = [UInt8](Array(repeating: trun, count: 1000).joined())
        var stream = Box.moov()
        stream += Box.make("moof", mfhd + Box.make("traf", tfhd + runs)) + Box.make("mdat", [UInt8](repeating: 0xAB, count: 64))
        var demuxer = FMP4Demuxer()
        let start = Date()
        #expect(throws: FMP4Error.self) { _ = try demuxer.append(Data(stream)) }
        #expect(Date().timeIntervalSince(start) < 1)
    }

    @Test func truncatedBoxGivesNothingFalse() throws {
        let shaped = try Fixture.go2rtcShaped()
        let cut = shaped.prefix(shaped.count - 3)
        let samples = try run(Data(cut), chunk: 4096).compactMap { event -> FMP4Sample? in
            if case .sample(let sample) = event { sample } else { nil }
        }
        #expect(samples.count == 59)
        // Coupé au milieu du `moov` : rien du tout, pas d'erreur.
        let early = Data(try Fixture.data().prefix(300))
        #expect(try run(early, chunk: 100).isEmpty)
    }

    @Test(arguments: [9 * 1024 * 1024, 8 * 1024 * 1024 + 1])
    func oversizedBoxIsRefused(size: Int) throws {
        var demuxer = FMP4Demuxer()
        let header = Data(Box.u32(size) + Array("mdat".utf8))
        #expect(throws: FMP4Error.boxTooLarge(size)) { try demuxer.append(header) }
    }

    @Test func oversizedLargeSizeBoxIsRefused() throws {
        var demuxer = FMP4Demuxer()
        let header = Data(Box.u32(1) + Array("mdat".utf8) + Box.u32(0) + Box.u32(9 * 1024 * 1024))
        #expect(throws: FMP4Error.self) { try demuxer.append(header) }
    }

    @Test func boxOfEightMegabytesIsAccepted() throws {
        var demuxer = FMP4Demuxer()
        let header = Data(Box.u32(8 * 1024 * 1024) + Array("free".utf8))
        #expect(try demuxer.append(header).isEmpty)
    }

    @Test func hostileStreamsGiveErrorsNotCrashes() throws {
        // Taille de boîte plus petite que son en-tête.
        var tiny = FMP4Demuxer()
        #expect(throws: FMP4Error.self) { try tiny.append(Data(Box.u32(4) + Array("moov".utf8))) }
        // `moof` avant tout `moov`.
        var early = FMP4Demuxer()
        #expect(throws: FMP4Error.self) {
            try early.append(Data(Box.fragment(sample: [1, 2, 3, 4], keyframe: true)))
        }
        // `trun` qui annonce deux milliards d'échantillons.
        var greedy = FMP4Demuxer()
        var fragment = Box.fragment(sample: [1, 2, 3, 4], keyframe: true)
        let trun = try #require(fragment.firstRange(of: Array("trun".utf8)))
        fragment.replaceSubrange((trun.upperBound + 4)..<(trun.upperBound + 8), with: [0x7F, 0xFF, 0xFF, 0xFF])
        _ = try greedy.append(Data(Box.moov()))
        #expect(throws: FMP4Error.self) { try greedy.append(Data(fragment)) }
        // Données hors du `mdat`.
        var outside = FMP4Demuxer()
        var far = Box.fragment(sample: [1, 2, 3, 4], keyframe: true)
        let trun2 = try #require(far.firstRange(of: Array("trun".utf8)))
        far.replaceSubrange((trun2.upperBound + 8)..<(trun2.upperBound + 12), with: Box.u32(100_000))
        _ = try outside.append(Data(Box.moov()))
        #expect(throws: FMP4Error.self) { try outside.append(Data(far)) }
    }

    @Test func aFailedDemuxerStaysFailed() throws {
        var demuxer = FMP4Demuxer()
        #expect(throws: FMP4Error.self) { try demuxer.append(Data(Box.u32(4) + Array("moov".utf8))) }
        #expect(throws: FMP4Error.self) { try demuxer.append(Data(Box.moov())) }
    }

    @Test func randomBytesNeverCrash() throws {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var demuxer = FMP4Demuxer()
            let bytes = (0..<64).map { _ in UInt8.random(in: 0...255, using: &generator) }
            _ = try? demuxer.append(Data(bytes))
        }
    }
}

private extension Array where Element == UInt8 {
    func firstRange(of pattern: [UInt8]) -> Range<Int>? {
        guard pattern.count <= count else { return nil }
        for start in 0...(count - pattern.count) where Array(self[start..<(start + pattern.count)]) == pattern {
            return start..<(start + pattern.count)
        }
        return nil
    }
}
