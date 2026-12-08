import Foundation
import PTZCore
import Testing
@testable import FocusVideo

@MainActor
@Suite("Lecteur du flux local de go2rtc", .serialized)
struct Go2rtcVideoReaderTests {
    private final class Recorder {
        var measures: [(time: TimeInterval, value: Double)] = []
        var statuses: [FocusVideoStatus] = []
        var logs: [String] = []
    }

    private func makeReader(
        scheduler: FakeScheduler, point: FocusPoint? = FocusPoint(x: 0.5, y: 0.5)
    ) -> (Go2rtcVideoReader, Recorder) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let recorder = Recorder()
        let reader = Go2rtcVideoReader(
            api: "http://127.0.0.1:1984", stream: "obsbot", configuration: configuration, scheduler: scheduler,
            log: { recorder.logs.append($0) }
        )
        reader.point = point
        reader.onMeasure = { recorder.measures.append(($0, $1)) }
        reader.onStatus = { recorder.statuses.append($0) }
        return (reader, recorder)
    }

    private func isStreaming(_ status: FocusVideoStatus) -> Bool {
        if case .streaming = status { true } else { false }
    }

    private func isInterrupted(_ status: FocusVideoStatus) -> Bool {
        if case .interrupted = status { true } else { false }
    }

    @Test func streams() async throws {
        StubProtocol.reset(.serve(try Fixture.go2rtcShaped()))
        let scheduler = FakeScheduler()
        let (reader, recorder) = makeReader(scheduler: scheduler)
        reader.open()
        #expect(reader.isOpen)
        #expect(await waitUntil { recorder.measures.count == 60 })
        #expect(recorder.statuses.first == .opening)
        #expect(recorder.statuses.contains(where: isStreaming))
        #expect(recorder.measures.contains { $0.value > 0 })
        // Temps monotone : croissant, sur l'horloge du système.
        let times = recorder.measures.map(\.time)
        #expect(times == times.sorted())
        #expect(abs(try #require(times.last) - ProcessInfo.processInfo.systemUptime) < 5)
        reader.close()
    }

    @Test func fixtureInFfmpegShapeStreamsToo() async throws {
        StubProtocol.reset(.serve(try Fixture.data()))
        let (reader, recorder) = makeReader(scheduler: FakeScheduler())
        reader.open()
        #expect(await waitUntil { recorder.measures.count == 60 })
        reader.close()
    }

    @Test func reopenAfterEnd() async throws {
        StubProtocol.reset(.serve(try Fixture.go2rtcShaped()))
        let scheduler = FakeScheduler()
        let (reader, recorder) = makeReader(scheduler: scheduler)
        reader.open()
        #expect(await waitUntil { recorder.measures.count == 60 && recorder.statuses.contains(where: isInterrupted) })
        #expect(StubProtocol.requestCount == 1)
        #expect(scheduler.pendingCount == 1)
        // Pas de réouverture avant l'échéance : 1 s.
        scheduler.advance(by: 0.9)
        try await Task.sleep(for: .milliseconds(100))
        #expect(StubProtocol.requestCount == 1)
        scheduler.advance(by: 0.2)
        #expect(await waitUntil { recorder.measures.count == 120 })
        #expect(StubProtocol.requestCount == 2)
        reader.close()
    }

    @Test func backoffIsOneThenFiveSecondsAndLogsOncePerMinute() async throws {
        StubProtocol.reset(.status(503))
        let scheduler = FakeScheduler()
        let (reader, recorder) = makeReader(scheduler: scheduler)
        reader.open()
        #expect(await waitUntil { StubProtocol.requestCount == 1 && scheduler.pendingCount == 1 })
        scheduler.advance(by: 1)
        #expect(await waitUntil { StubProtocol.requestCount == 2 && scheduler.pendingCount == 1 })
        scheduler.advance(by: 4.9)
        try await Task.sleep(for: .milliseconds(100))
        #expect(StubProtocol.requestCount == 2)
        scheduler.advance(by: 0.2)
        #expect(await waitUntil { StubProtocol.requestCount == 3 && scheduler.pendingCount == 1 })
        // Trois échecs en moins d'une minute : une seule ligne de journal.
        #expect(recorder.logs.count == 1)
        #expect(recorder.statuses.contains(where: isInterrupted))
        // Une minute plus tard, un nouvel échec se journalise.
        scheduler.advance(by: 5)
        #expect(await waitUntil { StubProtocol.requestCount == 4 })
        scheduler.advance(by: 60)
        #expect(await waitUntil { StubProtocol.requestCount >= 5 })
        #expect(await waitUntil { recorder.logs.count == 2 })
        reader.close()
    }

    @Test func stopCancelsTask() async throws {
        let shaped = try Fixture.go2rtcShaped()
        StubProtocol.reset(.hang(shaped, bytes: 20_000))
        let scheduler = FakeScheduler()
        let (reader, recorder) = makeReader(scheduler: scheduler)
        reader.open()
        reader.open()
        #expect(await waitUntil { recorder.measures.count > 0 })
        reader.close()
        #expect(!reader.isOpen)
        #expect(recorder.statuses.last == .closed)
        #expect(await waitUntil { StubProtocol.stoppedCount == 1 })
        let frozen = recorder.measures.count
        scheduler.advance(by: 30)
        try await Task.sleep(for: .milliseconds(300))
        #expect(recorder.measures.count == frozen)
        #expect(StubProtocol.requestCount == 1)
        #expect(scheduler.pendingCount == 0)
        // Fermer deux fois ne fait rien de plus.
        reader.close()
        #expect(recorder.statuses.filter { $0 == .closed }.count == 1)
    }

    @Test func closeWhileWaitingToRetryCancelsTheRetry() async throws {
        StubProtocol.reset(.status(503))
        let scheduler = FakeScheduler()
        let (reader, _) = makeReader(scheduler: scheduler)
        reader.open()
        #expect(await waitUntil { StubProtocol.requestCount == 1 && scheduler.pendingCount == 1 })
        reader.close()
        #expect(scheduler.pendingCount == 0)
        scheduler.advance(by: 30)
        try await Task.sleep(for: .milliseconds(200))
        #expect(StubProtocol.requestCount == 1)
    }

    @Test func urlHasNoCredentials() async throws {
        let url = try #require(Go2rtcVideoReader.streamURL(api: "http://user:secret@127.0.0.1:1984/", stream: "obs bot"))
        #expect(url.user == nil && url.password == nil)
        #expect(url.host == "127.0.0.1")
        #expect(url.port == 1984)
        #expect(url.path == "/api/stream.mp4")
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
        #expect(query == "src=obs%20bot&video=h264")

        StubProtocol.reset(.status(404))
        let (reader, _) = makeReader(scheduler: FakeScheduler())
        reader.open()
        #expect(await waitUntil { StubProtocol.requestCount == 1 })
        let sent = try #require(StubProtocol.requests.first)
        #expect(sent.host == "127.0.0.1" && sent.user == nil && sent.password == nil)
        #expect(sent.absoluteString == "http://127.0.0.1:1984/api/stream.mp4?src=obsbot&video=h264")
        reader.close()
    }

    @Test func invalidAddressIsAnInterruptionNotACrash() {
        #expect(Go2rtcVideoReader.streamURL(api: "pas une adresse", stream: "obsbot") == nil)
    }

    @Test func zoneChangeApplies() async throws {
        let shaped = try Fixture.go2rtcShaped()
        // Référence : la netteté de la première image aux deux points, calculée sans le lecteur.
        var demuxer = FMP4Demuxer()
        let events = try demuxer.append(shaped)
        guard case .parameters(let parameters) = try #require(events.first) else { return }
        let first = try #require(events.compactMap { event -> FMP4Sample? in
            if case .sample(let sample) = event { sample } else { nil }
        }.first)
        var expected: [Double] = []
        let points = [FocusPoint(x: 0.15, y: 0.15), FocusPoint(x: 0.8, y: 0.8)]
        for point in points {
            final class Box: @unchecked Sendable { var value = 0.0 }
            let box = Box()
            let decoder = try H264Decoder(parameters: parameters) { frame in
                frame.withLuma { luma, width, height, bytesPerRow in
                    let zone = Sharpness.zone(center: point, frameWidth: width, frameHeight: height)
                    box.value = Sharpness.measure(luma: luma, width: width, height: height, bytesPerRow: bytesPerRow, zone: zone)
                }
            }
            try decoder.decode(first)
            decoder.finish()
            decoder.invalidate()
            expected.append(box.value)
        }
        #expect(expected[0] != expected[1])

        for (index, point) in points.enumerated() {
            StubProtocol.reset(.serve(shaped))
            let (reader, recorder) = makeReader(scheduler: FakeScheduler(), point: point)
            reader.open()
            #expect(await waitUntil { recorder.measures.count == 60 })
            #expect(try #require(recorder.measures.first).value == expected[index])
            reader.close()
        }
    }

    @Test func nilPointDecodesWithoutMeasuring() async throws {
        StubProtocol.reset(.serve(try Fixture.go2rtcShaped()))
        let (reader, recorder) = makeReader(scheduler: FakeScheduler(), point: nil)
        reader.open()
        #expect(await waitUntil { recorder.statuses.contains(where: isStreaming) })
        #expect(await waitUntil { recorder.statuses.contains(where: isInterrupted) })
        #expect(recorder.measures.isEmpty)
        reader.close()
    }
}
