import Foundation

/// A set of rows and the time through which the whole board is verified.
/// The ingester updates every observed row, even when its status is unchanged.
public struct RampFeed: Sendable {
    public let ramps: [Ramp]
    public let verifiedAt: Date

    init?(ramps: [Ramp], health: HealthStatus?, now: Date = Date()) {
        guard !ramps.isEmpty else { return nil }
        // Ignore Go's zero time before the first clean poll after a restart.
        let floor = Date(timeIntervalSince1970: 1_577_836_800) // 2020-01-01
        let clean = health?.ingester?.lastCleanPollAt.flatMap { $0 > floor ? $0 : nil }
        var verified = min(clean ?? now, now)
        for ramp in ramps {
            guard let observed = ramp.lastUpdated, observed > floor else {
                if clean == nil { return nil }
                continue
            }
            verified = min(verified, observed)
        }
        self.ramps = ramps
        self.verifiedAt = verified
    }
}
