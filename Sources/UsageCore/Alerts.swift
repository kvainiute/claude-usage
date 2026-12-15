import Foundation

public struct AlertEntry: Codable, Equatable {
    public var fired: [Double] = []
    public var forecast = false
    public var resetsAt: Double
    public var account: String
    public var label: String
    public var resetNotified = false
}

public enum Alerts {
    static func clock(_ ms: Double) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    public static func evaluate(_ view: AccountView, state: inout [String: AlertEntry], options: AlertOptions, now: Double) -> [String] {
        var out: [String] = []
        for l in view.limits {
            let id = "\(view.id)|\(l.key)|\(Int((l.resetsAt / 60e3).rounded()))"
            var s = state[id] ?? AlertEntry(resetsAt: l.resetsAt, account: view.label, label: l.label)
            for th in options.thresholds where l.percent >= th && !s.fired.contains(th) {
                s.fired.append(th)
                out.append("\(view.label) · \(l.label) at \(Int(l.percent.rounded()))%. Resets \(clock(l.resetsAt)).")
            }
            let lead = (l.group == "session" ? options.forecastLeadMinutes.session : options.forecastLeadMinutes.weekly) * 60e3
            if let hitAt = l.forecast.hitAt, hitAt > now, hitAt - now <= lead, !s.forecast,
               l.percent < (options.thresholds.max() ?? 100) {
                s.forecast = true
                out.append("At this pace \(view.label) hits the \(l.label) limit around \(clock(hitAt)).")
            }
            state[id] = s
        }
        for (id, s) in state where id.hasPrefix("\(view.id)|") && s.resetsAt <= now {
            if (!s.fired.isEmpty || s.forecast) && !s.resetNotified {
                out.append("\(s.account) · \(s.label) has reset.")
            }
            if now - s.resetsAt > 8 * 86400e3 {
                state[id] = nil
            } else {
                state[id]?.resetNotified = true
            }
        }
        return out
    }

    public static func loadState() -> [String: AlertEntry] {
        let file = Paths.dataDir.appendingPathComponent("alerts.json")
        guard let data = try? Data(contentsOf: file) else { return [:] }
        if let s = try? JSONDecoder().decode([String: AlertEntry].self, from: data) { return s }
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
        return raw.compactMapValues { v in
            guard let r = v["resetsAt"] as? Double else { return nil }
            return AlertEntry(fired: v["fired"] as? [Double] ?? [], forecast: v["forecast"] as? Bool ?? false, resetsAt: r,
                              account: v["account"] as? String ?? "", label: v["label"] as? String ?? "",
                              resetNotified: v["resetNotified"] as? Bool ?? false)
        }
    }

    public static func saveState(_ state: [String: AlertEntry]) {
        let file = Paths.dataDir.appendingPathComponent("alerts.json")
        try? JSONEncoder().encode(state).write(to: file)
    }
}
