import XCTest
@testable import UsageCore

final class UsageTests: XCTestCase {
    func assistantLine(id: Int, ts: String, model: String = "claude-opus-5-5", out: Int = 100, cwd: String = "/tmp/proj") -> String {
        """
        {"type":"assistant","requestId":"req_\(id)","timestamp":"\(ts)","cwd":"\(cwd)","sessionId":"s1","message":{"id":"msg_\(id)","model":"\(model)","usage":{"input_tokens":10,"output_tokens":\(out),"cache_read_input_tokens":1000,"cache_creation_input_tokens":500,"cache_creation":{"ephemeral_1h_input_tokens":500,"ephemeral_5m_input_tokens":0}}}}

        """
    }

    func testPricing() {
        let usd = Pricing.cost(model: "claude-opus-5-5", input: 1e6, output: 1e6, cacheWrite5m: 1e6, cacheWrite1h: 1e6, cacheRead: 1e6)
        XCTAssertEqual(usd, 4 + 20 + 5 + 8 + 0.2, accuracy: 1e-9)
        XCTAssertEqual(Pricing.cost(model: "claude-opus-5-5", output: 1e6, fast: true), 40)
        XCTAssertEqual(Pricing.price(for: "claude-sonnet-9"), Price(input: 2, output: 10, cacheRead: 0.2, estimated: true))
        XCTAssertNil(Pricing.price(for: "gpt-x"))
        XCTAssertEqual(Pricing.cost(model: "<synthetic>", output: 1e6), 0)
    }

    func testParseRecord() {
        let r = LogParser.parse(Data(assistantLine(id: 1, ts: "2026-11-06T10:00:00.123Z").utf8))!
        XCTAssertEqual(r.key, "msg_1:req_1")
        XCTAssertEqual(r.cacheWrite1h, 500)
        XCTAssertEqual(r.cacheWrite5m, 0)
        XCTAssertEqual(r.tokens, 10 + 100 + 500 + 1000)
        XCTAssertEqual(r.family, "opus")
        XCTAssertNil(LogParser.parse(Data(#"{"type":"user","message":{"content":"assistant usage"}}"#.utf8)))
        XCTAssertNil(LogParser.parse(Data(#"{"type":"assistant", broken"#.utf8)))
    }

    func testLogIndexIncremental() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let proj = dir.appendingPathComponent("projects/-tmp-proj")
        try FileManager.default.createDirectory(at: proj.appendingPathComponent("sess/subagents"), withIntermediateDirectories: true)
        let file = proj.appendingPathComponent("a.jsonl")
        try (assistantLine(id: 1, ts: "2026-11-06T10:00:00Z", out: 5) + assistantLine(id: 1, ts: "2026-11-06T10:00:00Z", out: 50))
            .write(to: file, atomically: true, encoding: .utf8)
        try assistantLine(id: 2, ts: "2026-11-06T11:00:00Z", model: "claude-haiku-5-5")
            .write(to: proj.appendingPathComponent("sess/subagents/agent-x.jsonl"), atomically: true, encoding: .utf8)

        let index = LogIndex(configDir: dir.path)
        await index.refresh(maxAge: 0)
        let first = await index.count
        XCTAssertEqual(first, 2)
        let one = await index.since(0).first { $0.key == "msg_1:req_1" }
        XCTAssertEqual(one?.output, 50)

        let partial = assistantLine(id: 3, ts: "2026-11-06T12:00:00Z")
        let h = try FileHandle(forWritingTo: file)
        h.seekToEndOfFile()
        h.write(Data(partial.prefix(40).utf8))
        await index.refresh(maxAge: 0)
        let mid = await index.count
        XCTAssertEqual(mid, 2)
        h.write(Data(partial.dropFirst(40).utf8))
        try h.close()
        await index.refresh(maxAge: 0)
        let after = await index.count
        XCTAssertEqual(after, 3)

        try assistantLine(id: 9, ts: "2026-11-06T12:00:00Z").write(to: file, atomically: true, encoding: .utf8)
        await index.refresh(maxAge: 0)
        let keys = await index.since(0).map(\.key).sorted()
        XCTAssertEqual(keys, ["msg_2:req_2", "msg_9:req_9"])
    }

    func testSummarize() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Vilnius")!
        func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        }
        func rec(_ date: Date, _ cost: Double, project: String = "~/a", model: String = "claude-opus-5-5", session: String = "s") -> UsageRecord {
            UsageRecord(key: UUID().uuidString, ts: date.timeIntervalSince1970 * 1000, model: model, family: Pricing.family(model),
                        project: project, session: session, input: 0, output: 10, cacheWrite5m: 0, cacheWrite1h: 0, cacheRead: 0,
                        tokens: 100, cost: cost)
        }
        let records = [
            rec(at(2026, 11, 6, 14, 10), 2),
            rec(at(2026, 11, 6, 9), 1, project: "~/b", model: "claude-sonnet-5-5", session: "t"),
            rec(at(2026, 11, 2, 9), 4),
            rec(at(2026, 10, 20, 9), 8),
        ]
        let s = History.summarize(records, days: 7, now: at(2026, 11, 6, 15),
                                  sessionWindowStart: at(2026, 11, 6, 13).timeIntervalSince1970 * 1000, calendar: cal)
        XCTAssertEqual(s.daily.count, 7)
        XCTAssertEqual(s.daily.last?.date, "2026-11-06")
        XCTAssertEqual(s.daily.last?.cost, 3)
        XCTAssertEqual(s.daily.last?.families, ["opus": 2, "sonnet": 1])
        XCTAssertEqual(s.totals.today, 3)
        XCTAssertEqual(s.totals.last7, 7)
        XCTAssertEqual(s.totals.monthToDate, 7)
        XCTAssertEqual(s.totals.sessionWindow, 2)
        XCTAssertEqual(s.heatmap[4][14], 2)
        XCTAssertEqual(s.projects.map(\.name), ["~/a", "~/b"])
        XCTAssertEqual(s.projects.map(\.cost), [6, 1])
        XCTAssertEqual(s.projects.map(\.sessions), [1, 1])
    }

    func testNormalizeLimits() throws {
        let modern = try JSONDecoder().decode(UsageResponse.self, from: Data("""
        {"limits":[{"kind":"session","group":"session","percent":10,"resets_at":"2026-11-06T18:29:59.633481+00:00","is_active":true},
        {"kind":"weekly_scoped","group":"weekly","percent":0,"resets_at":"2026-11-12T19:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"}}}]}
        """.utf8))
        let limits = LimitNormalizer.normalize(modern)
        XCTAssertEqual(limits.map(\.key), ["session", "weekly_scoped:Fable"])
        XCTAssertEqual(limits.map(\.label), ["5-hour session", "Weekly · Fable"])
        XCTAssertEqual(limits[0].resetsAt, 1_793_989_799_633)

        let legacy = try JSONDecoder().decode(UsageResponse.self, from: Data("""
        {"five_hour":{"utilization":2,"resets_at":"2026-11-06T15:39:59Z"},"seven_day":{"utilization":3,"resets_at":"2026-11-11T04:59:59Z"},"seven_day_opus":null}
        """.utf8))
        XCTAssertEqual(LimitNormalizer.normalize(legacy).map(\.kind), ["session", "weekly_all"])
        XCTAssertEqual(LimitNormalizer.normalize(legacy).map(\.percent), [2, 3])
    }

    func testKeychainServiceName() {
        XCTAssertEqual(Keychain.services(configDir: "/Users/me/.claude-work"), ["Claude Code-credentials-1e91dd84"])
    }

    func testAlerts() {
        let now = Date().timeIntervalSince1970 * 1000
        var opts = AlertOptions()
        opts.thresholds = [80, 95]
        func view(_ percent: Double, hitAt: Double? = nil, resetsAt: Double? = nil) -> AccountView {
            let r = resetsAt ?? now + 3600e3
            let limit = LimitView(key: "session", kind: "session", group: "session", label: "5-hour session", percent: percent,
                                  resetsAt: r, active: true, durationMs: Forecaster.sessionMs, windowStart: r - Forecaster.sessionMs,
                                  samples: [], forecast: Forecast(pacePercent: 0, ratePerHour: nil, method: "recent", hitAt: hitAt, projectedAtReset: 0))
            return AccountView(id: "work", label: "Work", command: "wclaude", fetchedAt: now, ok: true, stale: false, limits: [limit])
        }
        var st: [String: AlertEntry] = [:]
        XCTAssertEqual(Alerts.evaluate(view(50, hitAt: now + 30 * 60e3), state: &st, options: opts, now: now).count, 1)
        XCTAssertEqual(Alerts.evaluate(view(60, hitAt: now + 20 * 60e3), state: &st, options: opts, now: now).count, 0)
        XCTAssertEqual(Alerts.evaluate(view(96), state: &st, options: opts, now: now).count, 2)
        XCTAssertEqual(Alerts.evaluate(view(97), state: &st, options: opts, now: now).count, 0)
        let later = now + 2 * 3600e3
        XCTAssertEqual(Alerts.evaluate(view(1, resetsAt: later + 5 * 3600e3), state: &st, options: opts, now: later),
                       ["Work · 5-hour session has reset."])
        XCTAssertEqual(Alerts.evaluate(view(1, resetsAt: later + 5 * 3600e3), state: &st, options: opts, now: later).count, 0)
    }

    func testConfigDecodesLegacyFile() throws {
        let cfg = try JSONDecoder().decode(AppConfig.self, from: Data("""
        {"port":4747,"pollMinutes":3,"accounts":[{"id":"work","label":"Work","configDir":"~/.claude-work","command":"wclaude"}]}
        """.utf8))
        XCTAssertEqual(cfg.accounts.map(\.id), ["work"])
        XCTAssertEqual(cfg.alerts.thresholds, [80, 95])
        XCTAssertTrue(cfg.accounts[0].expandedConfigDir.hasSuffix("/.claude-work"))
    }
}

final class SnapshotSeedTests: XCTestCase {
    func testLimitFromSnapshotEntry() {
        let scoped = AccountMonitor.limit(from: .init(k: "weekly_scoped:Fable", p: 12, r: 1000))
        XCTAssertEqual(scoped.kind, "weekly_scoped")
        XCTAssertEqual(scoped.group, "weekly")
        XCTAssertEqual(scoped.label, "Weekly · Fable")
        let session = AccountMonitor.limit(from: .init(k: "session", p: 40, r: 2000))
        XCTAssertEqual(session.label, "5-hour session")
        XCTAssertEqual(session.group, "session")
        XCTAssertEqual(session.percent, 40)
    }
}
