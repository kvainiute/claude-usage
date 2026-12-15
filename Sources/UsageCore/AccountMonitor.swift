import Foundation

public struct LimitView: Codable, Equatable {
    public let key: String
    public let kind: String
    public let group: String
    public let label: String
    public let percent: Double
    public let resetsAt: Double
    public let active: Bool
    public let durationMs: Double
    public let windowStart: Double
    public let samples: [Sample]
    public let forecast: Forecast
}

public struct AccountView: Codable, Equatable {
    public struct Plan: Codable, Equatable {
        public let subscriptionType: String?
        public let rateLimitTier: String?
    }

    public struct Failure: Codable, Equatable {
        public let code: String
        public let message: String
    }

    public let id: String
    public let label: String
    public let command: String
    public var fetchedAt: Double
    public var ok: Bool
    public var stale: Bool
    public var error: Failure?
    public var plan: Plan?
    public var email: String?
    public var org: String?
    public var limits: [LimitView]
    public var spend: SpendInfo?
    public var breakdown: [BreakdownRow]?
}

struct Snapshot: Codable {
    struct Entry: Codable {
        let k: String
        let p: Double
        let r: Double
    }

    let t: Double
    let l: [Entry]
}

public actor AccountMonitor {
    public nonisolated let account: AccountConfig
    private let file: URL
    private var snapshots: [Snapshot] = []
    private var latest: (info: AccountView, limits: [LimitInfo])?
    private var profile: (email: String?, org: String?, at: Double)?
    private var blockedUntil: Double = 0
    private var failures = 0

    public init(account: AccountConfig) {
        self.account = account
        file = Paths.dataDir.appendingPathComponent("snapshots-\(account.id).jsonl")
        snapshots = Self.loadSnapshots(file)
        if let last = snapshots.last {
            let info = AccountView(id: account.id, label: account.label, command: account.command, fetchedAt: last.t, ok: true,
                                   stale: true, error: .init(code: "cached", message: "Showing last saved values."), limits: [])
            latest = (info, last.l.map(Self.limit(from:)))
        }
    }

    static func limit(from e: Snapshot.Entry) -> LimitInfo {
        let parts = e.k.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts[0]
        let scope = parts.count > 1 ? parts[1] : nil
        return LimitInfo(key: e.k, kind: kind, group: kind == "session" ? "session" : "weekly",
                         label: LimitNormalizer.labels[kind] ?? scope.map { "Weekly · \($0)" } ?? kind.replacingOccurrences(of: "_", with: " "),
                         percent: e.p, resetsAt: e.r, active: false)
    }

    private static func loadSnapshots(_ file: URL) -> [Snapshot] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let cutoff = Date().timeIntervalSince1970 * 1000 - Forecaster.weekMs - 86400e3
        let all = text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Snapshot.self, from: Data($0.utf8)) }
        let kept = all.filter { $0.t >= cutoff }
        if kept.count < all.count {
            let body = kept.compactMap { try? String(data: JSONEncoder().encode($0), encoding: .utf8) }.joined(separator: "\n")
            try? (body.isEmpty ? "" : body + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        return kept
    }

    public var lastFetchedAt: Double? { latest?.info.fetchedAt }

    public func fetch() async -> AccountView {
        let now = Date().timeIntervalSince1970 * 1000
        let cmd = account.command
        if now < blockedUntil, let v = view(now: now) { return v }
        guard let creds = Keychain.read(configDir: account.expandedConfigDir) else {
            return fail(now, "no-login", "No saved login found. Run `\(cmd)` and sign in.")
        }
        if let exp = creds.expiresAt, exp < now {
            return fail(now, "expired", "Login expired. Run `\(cmd)` once to refresh it.")
        }

        let usage: UsageResponse
        do {
            usage = try await API.get("usage", token: creds.accessToken, as: UsageResponse.self)
        } catch API.Failure.status(401, _) {
            return fail(now, "expired", "Login rejected. Run `\(cmd)` once to refresh it.")
        } catch let API.Failure.status(code, retryAfter) {
            let until = backOff(now, retryAfter: retryAfter)
            let message = code == 429 ? "Anthropic is limiting usage checks" : "Anthropic returned HTTP \(code)"
            return fail(now, code == 429 ? "rate-limited" : "http", "\(message). Retrying at \(Alerts.clock(until)).")
        } catch {
            let until = backOff(now, retryAfter: nil)
            return fail(now, "network", "Couldn't reach Anthropic. Retrying at \(Alerts.clock(until)).")
        }
        failures = 0
        blockedUntil = 0

        if profile == nil || now - profile!.at > 3600e3,
           let p = try? await API.get("profile", token: creds.accessToken, as: API.Profile.self) {
            profile = (p.account?.email, p.organization?.name, now)
        }

        let limits = LimitNormalizer.normalize(usage)
        let snap = Snapshot(t: now, l: limits.map { .init(k: $0.key, p: $0.percent, r: $0.resetsAt) })
        snapshots.append(snap)
        appendSnapshot(snap)

        let info = AccountView(
            id: account.id, label: account.label, command: cmd, fetchedAt: now, ok: true, stale: false, error: nil,
            plan: .init(subscriptionType: creds.subscriptionType, rateLimitTier: creds.rateLimitTier),
            email: profile?.email, org: profile?.org, limits: [],
            spend: LimitNormalizer.spend(usage),
            breakdown: usage.seven_day_breakdown?.rows?.filter { $0.percent > 0 }
        )
        latest = (info, limits)
        return view(now: now)!
    }

    private func backOff(_ now: Double, retryAfter: Double?) -> Double {
        failures += 1
        let minutes = min(30, pow(2, Double(failures)))
        blockedUntil = now + max((retryAfter ?? 0) * 1000, minutes * 60e3)
        return blockedUntil
    }

    private func appendSnapshot(_ snap: Snapshot) {
        guard var data = try? JSONEncoder().encode(snap) else { return }
        data.append(0x0A)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: file)
        }
    }

    private func fail(_ now: Double, _ code: String, _ message: String) -> AccountView {
        if var prev = latest, prev.info.ok {
            prev.info.stale = true
            prev.info.error = .init(code: code, message: message)
            latest = prev
            return view(now: now)!
        }
        let info = AccountView(id: account.id, label: account.label, command: account.command, fetchedAt: now, ok: false,
                               stale: false, error: .init(code: code, message: message), limits: [])
        latest = (info, [])
        return info
    }

    func samples(key: String, resetsAt: Double) -> [Sample] {
        snapshots.compactMap { s in
            guard let e = s.l.first(where: { $0.k == key }), abs(e.r - resetsAt) < 10 * 60e3 else { return nil }
            return Sample(t: s.t, percent: e.p)
        }
    }

    public func view(now: Double = Date().timeIntervalSince1970 * 1000) -> AccountView? {
        guard let latest else { return nil }
        var info = latest.info
        guard info.ok else { return info }
        info.limits = latest.limits.map { l in
            let duration = Forecaster.windowDuration(kind: l.kind, resetsAt: l.resetsAt, now: now)
            let s = samples(key: l.key, resetsAt: l.resetsAt)
            return LimitView(
                key: l.key, kind: l.kind, group: l.group, label: l.label, percent: l.percent, resetsAt: l.resetsAt,
                active: l.active, durationMs: duration, windowStart: l.resetsAt - duration, samples: s,
                forecast: Forecaster.forecast(percent: l.percent, resetsAt: l.resetsAt, durationMs: duration, now: now, samples: s)
            )
        }
        return info
    }
}

enum API {
    enum Failure: Error { case status(Int, retryAfter: Double?) }

    struct Profile: Decodable {
        struct Account: Decodable { let email: String? }
        struct Org: Decodable { let name: String? }
        let account: Account?
        let organization: Org?
    }

    static func get<T: Decodable>(_ path: String, token: String, as: T.Type) async throws -> T {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/\(path)")!)
        req.timeoutInterval = 20
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("claude-usage-menubar/0.2", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let retry = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
            throw Failure.status(status, retryAfter: retry)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
