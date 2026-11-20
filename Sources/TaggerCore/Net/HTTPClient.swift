import Foundation

public enum HTTPError: Error, Equatable {
    case status(Int)
    case transport(String)
    case invalidResponse
    case decoding(String)
}

public struct HTTPClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    typealias Sleeper = @Sendable (Duration) async throws -> Void

    private let limiter: RateLimiter
    private let headers: [String: String]
    private let transport: Transport
    private let sleeper: Sleeper

    public init(limiter: RateLimiter, headers: [String: String] = [:]) {
        self.init(limiter: limiter, headers: headers,
                  transport: Self.urlSessionTransport,
                  sleeper: { try await Task.sleep(for: $0) })
    }

    init(limiter: RateLimiter, headers: [String: String], transport: @escaping Transport, sleeper: @escaping Sleeper) {
        self.limiter = limiter; self.headers = headers; self.transport = transport; self.sleeper = sleeper
    }

    private static let urlSessionTransport: Transport = { req in
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HTTPError.invalidResponse }
        return (data, http)
    }

    public func data(_ req: URLRequest) async throws -> Data {
        var request = req
        var merged: [String: String] = ["User-Agent": "AutoTagger/1.0"]
        for (k, v) in headers { merged = merged.filter { $0.key.caseInsensitiveCompare(k) != .orderedSame }; merged[k] = v }
        for (k, v) in merged where request.value(forHTTPHeaderField: k) == nil {
            request.setValue(v, forHTTPHeaderField: k)
        }

        var retried = false
        while true {
            await limiter.wait()
            try Task.checkCancellation()
            let data: Data, http: HTTPURLResponse
            do {
                (data, http) = try await transport(request)
            } catch let e as HTTPError {
                throw e
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch {
                throw HTTPError.transport(error.localizedDescription)
            }
            if http.statusCode == 429 || http.statusCode == 503 {   // 503: MusicBrainz answers "busy" this way
                if retried { throw HTTPError.status(http.statusCode) }
                retried = true
                let parsed = http.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                let secs = parsed.flatMap { $0.isFinite ? $0 : nil } ?? 2
                try await sleeper(.milliseconds(Int((min(max(secs, 0), 30) * 1000).rounded())))
                try Task.checkCancellation()
                continue
            }
            guard (200..<300).contains(http.statusCode) else { throw HTTPError.status(http.statusCode) }
            return data
        }
    }

    public func json<T: Decodable>(_ req: URLRequest, as: T.Type) async throws -> T {
        let d = try await data(req)
        do { return try JSONDecoder().decode(T.self, from: d) }
        catch { throw HTTPError.decoding(String(describing: error)) }
    }

    public func html(_ url: URL) async throws -> String {
        let d = try await data(URLRequest(url: url))
        return String(decoding: d, as: UTF8.self)
    }
}
