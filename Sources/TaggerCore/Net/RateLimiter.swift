import Foundation

/// Spaces calls at least `minInterval` apart. Safe for concurrent callers.
public actor RateLimiter {
    private let minInterval: Duration
    private var nextSlot: ContinuousClock.Instant?

    public init(minInterval: Duration) {
        self.minInterval = minInterval
    }

    public func wait() async {
        let now = ContinuousClock.now
        let slot = max(now, nextSlot ?? now)
        nextSlot = slot + minInterval   // reserve before suspending so concurrent callers queue up
        if slot > now {
            try? await Task.sleep(until: slot, clock: .continuous)
        }
    }
}

extension PlatformID {
    /// Default minimum spacing between requests to this platform.
    public var defaultMinInterval: Duration {
        switch self {
        case .musicbrainz, .discogs: .milliseconds(1100)
        case .itunes: .seconds(3)   // documented ~20 requests/min
        default: .milliseconds(300)
        }
    }
}
