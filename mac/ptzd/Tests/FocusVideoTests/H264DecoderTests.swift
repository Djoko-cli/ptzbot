import CoreVideo
import Foundation
import os
import PTZCore
import Testing
@testable import FocusVideo

@Suite("Décodeur H.264")
struct H264DecoderTests {
    /// Décode la fixture ; rend les netteté de la zone centrale et les dimensions vues.
    private func decodeFixture() throws -> (sharpness: [Double], sizes: [[Int]], lumaRange: [UInt8]) {
        let events = try Fixture.events()
        guard case .parameters(let parameters) = try #require(events.first) else { return ([], [], []) }
        let results = OSAllocatedUnfairLock(initialState: (sharpness: [Double](), sizes: [[Int]](), range: [UInt8]()))
        let decoder = try H264Decoder(parameters: parameters) { frame in
            frame.withLuma { luma, width, height, bytesPerRow in
                let zone = Sharpness.zone(center: FocusPoint(x: 0.5, y: 0.5), frameWidth: width, frameHeight: height)
                let value = Sharpness.measure(luma: luma, width: width, height: height, bytesPerRow: bytesPerRow, zone: zone)
                let low = luma.bindMemory(to: UInt8.self).min() ?? 0
                let high = luma.bindMemory(to: UInt8.self).max() ?? 0
                results.withLock {
                    $0.sharpness.append(value)
                    $0.sizes.append([width, height])
                    $0.range = [low, high]
                }
            }
        }
        for case .sample(let sample) in events {
            try decoder.decode(sample)
        }
        decoder.finish()
        decoder.invalidate()
        return results.withLock { ($0.sharpness, $0.sizes, $0.range) }
    }

    @Test func decodesSixtyFramesOfTheTestPattern() throws {
        let result = try decodeFixture()
        #expect(result.sharpness.count == 60)
        #expect(result.sizes.allSatisfy { $0 == [640, 360] })
        // La mire n'est pas uniforme : de vraies luminances, et une netteté non nulle.
        let low = try #require(result.lumaRange.first)
        let high = try #require(result.lumaRange.last)
        #expect(low < high)
        #expect(result.sharpness.contains { $0 > 0 })
    }

    @Test func garbageSampleIsAnErrorOrDropped() throws {
        let events = try Fixture.events()
        guard case .parameters(let parameters) = try #require(events.first) else { return }
        let decoder = try H264Decoder(parameters: parameters) { _ in }
        // Un échantillon dont la longueur de NAL dépasse les données : pas de plantage.
        _ = try? decoder.decode(FMP4Sample(data: Data([0, 0, 0xFF, 0xFF, 0x65, 1, 2]), isKeyframe: true))
        decoder.finish()
        decoder.invalidate()
    }

    @Test func invalidParametersAreRefused() {
        let bad = FMP4Parameters(sps: [Data([0x67])], pps: [], nalLengthSize: 4)
        #expect(throws: H264DecoderError.self) { try H264Decoder(parameters: bad) { _ in } }
    }

    @Test func emptyParameterSetsAreRefusedWithoutCrashing() {
        let empty = FMP4Parameters(sps: [Data()], pps: [Data()], nalLengthSize: 4)
        #expect(throws: H264DecoderError.self) { try H264Decoder(parameters: empty) { _ in } }
        let half = FMP4Parameters(sps: [Data([0x67, 0x42]), Data()], pps: [Data([0x68])], nalLengthSize: 4)
        #expect(throws: H264DecoderError.self) { try H264Decoder(parameters: half) { _ in } }
    }
}
