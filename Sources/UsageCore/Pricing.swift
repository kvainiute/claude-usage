import Foundation

public struct Price: Equatable {
    public let input: Double
    public let output: Double
    public let cacheRead: Double
    public let estimated: Bool
}

// USD per million tokens, Anthropic first-party rates (cached 2026-10-06).
// Cache writes are 1.25x input (5m TTL) and 2x input (1h TTL).
public enum Pricing {
    static let table: [String: (Double, Double, Double)] = [
        "claude-fable-5-1": (10, 50, 0.25),
        "claude-mythos-5-1": (10, 50, 0.25),
        "claude-fable-5": (10, 50, 1),
        "claude-mythos-5": (10, 50, 1),
        "claude-opus-5-5": (4, 20, 0.2),
        "claude-opus-5": (5, 25, 0.5),
        "claude-opus-4-8": (5, 25, 0.5),
        "claude-opus-4-7": (5, 25, 0.5),
        "claude-opus-4-6": (5, 25, 0.5),
        "claude-sonnet-5-5": (2, 10, 0.2),
        "claude-sonnet-5": (2, 10, 0.2),
        "claude-sonnet-4-6": (3, 15, 0.3),
        "claude-haiku-5-5": (0.1, 0.5, 0.01),
        "claude-haiku-4-5": (1, 5, 0.1),
    ]

    static let familyFallback: [(String, String)] = [
        ("fable", "claude-fable-5-1"),
        ("mythos", "claude-mythos-5-1"),
        ("opus", "claude-opus-5-5"),
        ("sonnet", "claude-sonnet-5-5"),
        ("haiku", "claude-haiku-5-5"),
    ]

    public static func family(_ model: String) -> String {
        let m = model.lowercased()
        if m.contains("fable") || m.contains("mythos") { return "fable" }
        if m.contains("opus") { return "opus" }
        if m.contains("sonnet") { return "sonnet" }
        if m.contains("haiku") { return "haiku" }
        return "other"
    }

    public static func price(for model: String) -> Price? {
        let id = model
            .replacingOccurrences(of: #"-\d{8}$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[.*\]$"#, with: "", options: .regularExpression)
        if let p = table[id] { return Price(input: p.0, output: p.1, cacheRead: p.2, estimated: false) }
        for (fam, fallback) in familyFallback where id.contains(fam) {
            let p = table[fallback]!
            return Price(input: p.0, output: p.1, cacheRead: p.2, estimated: true)
        }
        return nil
    }

    public static func cost(model: String, input: Double = 0, output: Double = 0, cacheWrite5m: Double = 0,
                            cacheWrite1h: Double = 0, cacheRead: Double = 0, fast: Bool = false) -> Double {
        guard let p = price(for: model) else { return 0 }
        let usd = (input * p.input + output * p.output + cacheWrite5m * p.input * 1.25
            + cacheWrite1h * p.input * 2 + cacheRead * p.cacheRead) / 1e6
        return fast ? usd * 2 : usd
    }
}
