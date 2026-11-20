import Testing
import Foundation
@testable import TaggerCore

@Suite struct RateLimiterTests {
    @Test func rateLimiterSpacesCalls() async {
        let limiter = RateLimiter(minInterval: .milliseconds(100))
        let start = ContinuousClock.now
        await limiter.wait()
        await limiter.wait()
        await limiter.wait()
        #expect(ContinuousClock.now - start >= .milliseconds(200))
    }

    @Test func defaultIntervals() {
        #expect(PlatformID.musicbrainz.defaultMinInterval == .milliseconds(1100))
        #expect(PlatformID.discogs.defaultMinInterval == .milliseconds(1100))
        #expect(PlatformID.beatport.defaultMinInterval == .milliseconds(300))
        #expect(PlatformID.itunes.defaultMinInterval == .seconds(3))
    }
}

private actor Script {
    var responses: [(Int, [String: String])]
    var requests: [URLRequest] = []
    var sleeps: [Duration] = []
    init(_ r: [(Int, [String: String])]) { responses = r }
    func next(_ req: URLRequest) -> (Data, HTTPURLResponse) {
        requests.append(req)
        let (code, h) = responses.removeFirst()
        let resp = HTTPURLResponse(url: req.url!, statusCode: code, httpVersion: nil, headerFields: h)!
        return (Data("{\"a\":1}".utf8), resp)
    }
    func sleep(_ d: Duration) { sleeps.append(d) }
}

@Suite struct HTTPClientTests {
    private func make(_ s: Script, headers: [String: String] = [:]) -> HTTPClient {
        HTTPClient(limiter: RateLimiter(minInterval: .zero), headers: headers,
                   transport: { await s.next($0) }, sleeper: { await s.sleep($0) })
    }
    private let url = URL(string: "https://example.test/x")!

    @Test func retriesOnceOn429HonoringRetryAfter() async throws {
        let s = Script([(429, ["Retry-After": "3"]), (200, [:])])
        let data = try await make(s).data(URLRequest(url: url))
        #expect(!data.isEmpty)
        #expect(await s.requests.count == 2)
        #expect(await s.sleeps == [.seconds(3)])
    }

    @Test func retriesOnceOn503LikeOn429() async throws {
        let s = Script([(503, ["Retry-After": "4"]), (200, [:])])
        _ = try await make(s).data(URLRequest(url: url))
        #expect(await s.requests.count == 2)
        #expect(await s.sleeps == [.seconds(4)])
        let s2 = Script([(503, [:]), (503, [:])])
        await #expect(throws: HTTPError.status(503)) { try await make(s2).data(URLRequest(url: url)) }
        #expect(await s2.requests.count == 2)
    }

    @Test func retryAfterCappedAt30AndDefaults2() async throws {
        let s = Script([(429, ["Retry-After": "999"]), (200, [:]), (429, [:]), (200, [:])])
        let c = make(s)
        _ = try await c.data(URLRequest(url: url))
        _ = try await c.data(URLRequest(url: url))
        #expect(await s.sleeps == [.seconds(30), .seconds(2)])
    }

    @Test func throws429AfterSecondFailure() async {
        let s = Script([(429, [:]), (429, [:])])
        await #expect(throws: HTTPError.status(429)) { try await make(s).data(URLRequest(url: url)) }
        #expect(await s.requests.count == 2)
    }

    @Test func nonSuccessStatusThrows() async {
        let s = Script([(500, [:])])
        await #expect(throws: HTTPError.status(500)) { try await make(s).data(URLRequest(url: url)) }
    }

    @Test func defaultUserAgentAndOverride() async throws {
        let s = Script([(200, [:]), (200, [:])])
        _ = try await make(s).data(URLRequest(url: url))
        let s2 = Script([(200, [:])])
        _ = try await make(s2, headers: ["User-Agent": "X/2"]).data(URLRequest(url: url))
        #expect(await s.requests[0].value(forHTTPHeaderField: "User-Agent") == "AutoTagger/1.0")
        #expect(await s2.requests[0].value(forHTTPHeaderField: "User-Agent") == "X/2")
    }

    @Test func jsonDecodes() async throws {
        struct A: Decodable { let a: Int }
        let s = Script([(200, [:])])
        let v = try await make(s).json(URLRequest(url: url), as: A.self)
        #expect(v.a == 1)
    }

    @Test func nonFiniteRetryAfterDefaultsTo2s() async throws {
        for bad in ["nan", "inf", "-inf"] {
            let s = Script([(429, ["Retry-After": bad]), (200, [:])])
            _ = try await make(s).data(URLRequest(url: url))
            #expect(await s.sleeps == [.seconds(2)])
        }
    }

    @Test func cancelledTaskThrowsWithoutCallingTransport() async {
        let s = Script([(200, [:])])
        let client = make(s)
        let u = url
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await client.data(URLRequest(url: u))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await s.requests.isEmpty)
    }

    @Test func urlErrorCancelledMapsToCancellationError() async {
        let client = HTTPClient(limiter: RateLimiter(minInterval: .zero), headers: [:],
                                transport: { _ in throw URLError(.cancelled) }, sleeper: { _ in })
        await #expect(throws: CancellationError.self) { try await client.data(URLRequest(url: self.url)) }
    }
}
