import Foundation

enum ExpiryState: Equatable, Sendable {
    case unknown
    case expired
    case hoursAndMinutes(Int, Int)
    case duration(days: Int, hours: Int)
}

enum ExpiryPolicy {
    static func state(expiry: Date?, now: Date = .now) -> ExpiryState {
        guard let expiry else { return .unknown }
        let seconds = expiry.timeIntervalSince(now)
        guard seconds > 0 else { return .expired }
        let minutes = Int(seconds / 60)
        if seconds < 24 * 60 * 60 { return .hoursAndMinutes(minutes / 60, minutes % 60) }
        let hours = Int(seconds / 3600)
        return .duration(days: hours / 24, hours: hours % 24)
    }
}
