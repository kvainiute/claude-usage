import Foundation

public struct HistorySummary: Codable, Equatable {
    public struct Totals: Codable, Equatable {
        public var today = 0.0
        public var last7 = 0.0
        public var monthToDate = 0.0
        public var range = 0.0
        public var rangeTokens = 0.0
        public var sessionWindow = 0.0
    }

    public struct Day: Codable, Equatable {
        public let date: String
        public var cost = 0.0
        public var tokens = 0.0
        public var families: [String: Double] = [:]
    }

    public struct Group: Codable, Equatable {
        public let name: String
        public let cost: Double
        public let tokens: Double
        public let output: Double
        public let messages: Int
        public let sessions: Int
    }

    public let days: Int
    public var totals = Totals()
    public var daily: [Day] = []
    public var heatmap: [[Double]] = Array(repeating: Array(repeating: 0, count: 24), count: 7)
    public var projects: [Group] = []
    public var models: [Group] = []
}

public enum History {
    public static func summarize(_ records: [UsageRecord], days: Int, now: Date = Date(), sessionWindowStart: Double? = nil,
                                 calendar: Calendar = .current) -> HistorySummary {
        let ms = { (d: Date) in d.timeIntervalSince1970 * 1000 }
        let todayStart = calendar.startOfDay(for: now)
        let today = ms(todayStart)
        let rangeStartDate = calendar.date(byAdding: .day, value: -(days - 1), to: todayStart)!
        let rangeStart = ms(rangeStartDate)
        let last7Start = ms(calendar.date(byAdding: .day, value: -6, to: todayStart)!)
        let monthStart = ms(calendar.date(from: calendar.dateComponents([.year, .month], from: now))!)

        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.timeZone = calendar.timeZone
        fmt.dateFormat = "yyyy-MM-dd"

        var s = HistorySummary(days: days)
        var dayIndex: [String: Int] = [:]
        for i in 0..<days {
            let key = fmt.string(from: calendar.date(byAdding: .day, value: i, to: rangeStartDate)!)
            dayIndex[key] = i
            s.daily.append(.init(date: key))
        }

        struct Acc { var cost = 0.0, tokens = 0.0, output = 0.0, messages = 0, sessions = Set<String>() }
        var projects: [String: Acc] = [:]
        var models: [String: Acc] = [:]
        func bump(_ m: inout [String: Acc], _ k: String, _ r: UsageRecord) {
            var a = m[k] ?? Acc()
            a.cost += r.cost
            a.tokens += r.tokens
            a.output += r.output
            a.messages += 1
            if let sid = r.session { a.sessions.insert(sid) }
            m[k] = a
        }

        for r in records {
            if r.ts >= today { s.totals.today += r.cost }
            if r.ts >= last7Start { s.totals.last7 += r.cost }
            if r.ts >= monthStart { s.totals.monthToDate += r.cost }
            if let sw = sessionWindowStart, r.ts >= sw { s.totals.sessionWindow += r.cost }
            guard r.ts >= rangeStart else { continue }

            s.totals.range += r.cost
            s.totals.rangeTokens += r.tokens
            let date = Date(timeIntervalSince1970: r.ts / 1000)
            if let i = dayIndex[fmt.string(from: date)] {
                s.daily[i].cost += r.cost
                s.daily[i].tokens += r.tokens
                s.daily[i].families[r.family, default: 0] += r.cost
            }
            let c = calendar.dateComponents([.weekday, .hour], from: date)
            s.heatmap[(c.weekday! + 5) % 7][c.hour!] += r.cost
            bump(&projects, r.project, r)
            bump(&models, r.model, r)
        }

        let finish = { (m: [String: Acc]) in
            m.map { HistorySummary.Group(name: $0.key, cost: $0.value.cost, tokens: $0.value.tokens, output: $0.value.output,
                                         messages: $0.value.messages, sessions: $0.value.sessions.count) }
                .sorted { $0.cost > $1.cost }
        }
        s.projects = finish(projects)
        s.models = finish(models)
        return s
    }
}
