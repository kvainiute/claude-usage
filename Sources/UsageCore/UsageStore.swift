import Foundation

public actor UsageStore {
    public let config: AppConfig
    private let monitors: [AccountMonitor]
    private let logs: [String: LogIndex]
    private var inflight: [String: Task<AccountView, Never>] = [:]
    private var alertState: [String: AlertEntry]
    private let notify: @Sendable (String) -> Void

    public init(config: AppConfig, notify: @escaping @Sendable (String) -> Void) {
        self.config = config
        self.notify = notify
        monitors = config.accounts.map { AccountMonitor(account: $0) }
        logs = Dictionary(uniqueKeysWithValues: config.accounts.map { ($0.id, LogIndex(configDir: $0.expandedConfigDir)) })
        alertState = Alerts.loadState()
    }

    public func limits(maxAge: Double = 60e3) async -> [AccountView] {
        var out: [AccountView] = []
        for m in monitors { out.append(await refresh(m, maxAge: maxAge)) }
        return out
    }

    private func refresh(_ m: AccountMonitor, maxAge: Double) async -> AccountView {
        let now = Date().timeIntervalSince1970 * 1000
        if let at = await m.lastFetchedAt, now - at < maxAge, let v = await m.view(now: now) { return v }
        let id = m.account.id
        if let t = inflight[id] { return await t.value }
        let task = Task { await m.fetch() }
        inflight[id] = task
        let view = await task.value
        inflight[id] = nil
        checkAlerts(view)
        return view
    }

    private func checkAlerts(_ view: AccountView) {
        guard config.alerts.enabled, view.ok, !view.stale else { return }
        let messages = Alerts.evaluate(view, state: &alertState, options: config.alerts, now: Date().timeIntervalSince1970 * 1000)
        messages.forEach(notify)
        if !messages.isEmpty { Alerts.saveState(alertState) }
    }

    public var pollInterval: Double { max(1, config.pollMinutes) * 60e3 }

    public func limitsJSON(force: Bool) async throws -> Data {
        let views = await limits(maxAge: force ? 30e3 : pollInterval)
        struct Payload: Encodable {
            let now: Double
            let accounts: [AccountView]
        }
        return try JSONEncoder().encode(Payload(now: Date().timeIntervalSince1970 * 1000, accounts: views))
    }

    public func historyJSON(account: String, days: Int) async throws -> Data? {
        guard let index = logs[account], let monitor = monitors.first(where: { $0.account.id == account }) else { return nil }
        await index.refresh()
        let session = await monitor.view()?.limits.first { $0.group == "session" }
        let now = Date()
        let from = now.timeIntervalSince1970 * 1000 - Double(max(days + 1, 32)) * 86400e3
        let records = await index.since(from)
        return try JSONEncoder().encode(History.summarize(records, days: days, now: now, sessionWindowStart: session?.windowStart))
    }

    public func warmLogs() async {
        for index in logs.values { await index.refresh(maxAge: 0) }
    }
}
