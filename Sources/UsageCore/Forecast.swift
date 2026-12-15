import Foundation

public struct Sample: Codable, Equatable {
    public let t: Double
    public let percent: Double

    public init(t: Double, percent: Double) {
        self.t = t
        self.percent = percent
    }
}

public struct Forecast: Codable, Equatable {
    public let pacePercent: Double
    public let ratePerHour: Double?
    public let method: String
    public let hitAt: Double?
    public let projectedAtReset: Double
}

public enum Forecaster {
    public static let hour: Double = 3600e3
    public static let sessionMs: Double = 5 * hour
    public static let weekMs: Double = 7 * 24 * hour

    public static func windowDuration(kind: String, resetsAt: Double, now: Double) -> Double {
        if kind == "session" || kind == "five_hour" { return sessionMs }
        if kind.hasPrefix("weekly") || kind.hasPrefix("seven_day") { return weekMs }
        return resetsAt - now <= sessionMs ? sessionMs : weekMs
    }

    public static func forecast(percent: Double, resetsAt: Double, durationMs: Double, now: Double, samples: [Sample] = []) -> Forecast {
        let windowStart = resetsAt - durationMs
        let elapsed = max(0, now - windowStart)
        let pace = min(100, elapsed / durationMs * 100)

        if percent >= 100 {
            return Forecast(pacePercent: pace, ratePerHour: nil, method: "limited", hitAt: now, projectedAtReset: 100)
        }

        let lookback = durationMs <= sessionMs ? hour : 24 * hour
        let recent = samples
            .filter { $0.t >= now - lookback && $0.t >= windowStart && $0.t <= now }
            .sorted { $0.t < $1.t }

        var rate = 0.0
        var method = "none"
        let span = recent.count >= 2 ? recent.last!.t - recent.first!.t : 0
        if span >= lookback / 6 {
            let last = max(recent.last!.percent, percent)
            rate = max(0, (last - recent.first!.percent) / (now - recent.first!.t))
            method = "recent"
        } else if elapsed >= durationMs * 0.1 && percent > 0 {
            rate = percent / elapsed
            method = "window-average"
        }

        guard rate > 0 else {
            return Forecast(pacePercent: pace, ratePerHour: method == "none" ? nil : 0, method: method, hitAt: nil, projectedAtReset: percent)
        }
        let hitAt = now + (100 - percent) / rate
        return Forecast(
            pacePercent: pace,
            ratePerHour: rate * hour,
            method: method,
            hitAt: hitAt < resetsAt ? hitAt.rounded() : nil,
            projectedAtReset: min(100, percent + rate * max(0, resetsAt - now))
        )
    }
}
