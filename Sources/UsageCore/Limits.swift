import CryptoKit
import Foundation

struct UsageResponse: Decodable {
    struct Window: Decodable {
        let utilization: Double?
        let resets_at: String?
    }

    struct Named: Decodable { let display_name: String? }
    struct Scope: Decodable {
        let model: Named?
        let surface: Named?
    }

    struct Entry: Decodable {
        let kind: String
        let group: String?
        let percent: Double?
        let severity: String?
        let resets_at: String?
        let is_active: Bool?
        let scope: Scope?
    }

    struct Money: Decodable {
        let amount_minor: Double?
        let currency: String?
        let exponent: Int?
    }

    struct Spend: Decodable {
        let used: Money?
        let limit: Money?
        let percent: Double?
        let enabled: Bool?
    }

    struct Breakdown: Decodable { let rows: [BreakdownRow]? }

    let five_hour: Window?
    let seven_day: Window?
    let seven_day_opus: Window?
    let seven_day_sonnet: Window?
    let limits: [Entry]?
    let spend: Spend?
    let seven_day_breakdown: Breakdown?
}

public struct BreakdownRow: Codable, Equatable {
    public let key: String
    public let display_name: String
    public let percent: Double
}

public struct LimitInfo: Codable, Equatable {
    public let key: String
    public let kind: String
    public let group: String
    public let label: String
    public let percent: Double
    public let resetsAt: Double
    public let active: Bool
}

public struct SpendInfo: Codable, Equatable {
    public let used: Double
    public let limit: Double
    public let currency: String
    public let percent: Double
}

func parseISODate(_ s: String) -> Double? {
    let trimmed = s.replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: trimmed) { return d.timeIntervalSince1970 * 1000 }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: trimmed).map { $0.timeIntervalSince1970 * 1000 }
}

enum LimitNormalizer {
    static let labels = ["session": "5-hour session", "weekly_all": "Weekly · all models"]

    static func normalize(_ usage: UsageResponse) -> [LimitInfo] {
        if let entries = usage.limits, !entries.isEmpty {
            return entries.compactMap { e in
                guard let r = e.resets_at, let resetsAt = parseISODate(r) else { return nil }
                let scope = e.scope?.model?.display_name ?? e.scope?.surface?.display_name
                return LimitInfo(
                    key: scope.map { "\(e.kind):\($0)" } ?? e.kind,
                    kind: e.kind,
                    group: e.group ?? (e.kind == "session" ? "session" : "weekly"),
                    label: labels[e.kind] ?? scope.map { "Weekly · \($0)" } ?? e.kind.replacingOccurrences(of: "_", with: " "),
                    percent: e.percent ?? 0,
                    resetsAt: resetsAt,
                    active: e.is_active ?? false
                )
            }
        }
        let legacy: [(UsageResponse.Window?, String, String)] = [
            (usage.five_hour, "session", "5-hour session"),
            (usage.seven_day, "weekly_all", "Weekly · all models"),
            (usage.seven_day_opus, "weekly_opus", "Weekly · Opus"),
            (usage.seven_day_sonnet, "weekly_sonnet", "Weekly · Sonnet"),
        ]
        return legacy.compactMap { w, kind, label in
            guard let r = w?.resets_at, let resetsAt = parseISODate(r) else { return nil }
            return LimitInfo(key: kind, kind: kind, group: kind == "session" ? "session" : "weekly", label: label,
                             percent: w?.utilization ?? 0, resetsAt: resetsAt, active: false)
        }
    }

    static func spend(_ usage: UsageResponse) -> SpendInfo? {
        guard let s = usage.spend, s.enabled == true, let limit = s.limit?.amount_minor, limit > 0 else { return nil }
        let f = pow(10, Double(s.used?.exponent ?? 2))
        return SpendInfo(used: (s.used?.amount_minor ?? 0) / f, limit: limit / f, currency: s.used?.currency ?? "", percent: s.percent ?? 0)
    }
}

public struct Credentials {
    public let accessToken: String
    public let expiresAt: Double?
    public let subscriptionType: String?
    public let rateLimitTier: String?
}

public enum Keychain {
    // Claude Code suffixes the keychain service with a hash of CLAUDE_CONFIG_DIR when that env var is set.
    public static func services(configDir: String) -> [String] {
        let digest = SHA256.hash(data: Data(configDir.utf8)).map { String(format: "%02x", $0) }.joined()
        var out = ["Claude Code-credentials-\(digest.prefix(8))"]
        if configDir == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").path {
            out.append("Claude Code-credentials")
        }
        return out
    }

    // Read through /usr/bin/security, which Claude Code's keychain items already trust, so no access prompt appears.
    static func read(configDir: String) -> Credentials? {
        for service in services(configDir: configDir) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            p.arguments = ["find-generic-password", "-s", service, "-w"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { continue }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let oauth = json["claudeAiOauth"] as? [String: Any],
                  let token = oauth["accessToken"] as? String else { continue }
            return Credentials(
                accessToken: token,
                expiresAt: oauth["expiresAt"] as? Double,
                subscriptionType: oauth["subscriptionType"] as? String,
                rateLimitTier: oauth["rateLimitTier"] as? String
            )
        }
        return nil
    }
}
