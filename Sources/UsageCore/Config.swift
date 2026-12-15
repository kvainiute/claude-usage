import Foundation

public struct AccountConfig: Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var configDir: String
    public var command: String

    public var expandedConfigDir: String { Paths.expandHome(configDir) }
}

public struct AlertOptions: Codable, Equatable {
    public struct Lead: Codable, Equatable {
        public var session: Double = 45
        public var weekly: Double = 1440
    }

    public var enabled = true
    public var thresholds: [Double] = [80, 95]
    public var forecastLeadMinutes = Lead()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        thresholds = try c.decodeIfPresent([Double].self, forKey: .thresholds) ?? [80, 95]
        forecastLeadMinutes = try c.decodeIfPresent(Lead.self, forKey: .forecastLeadMinutes) ?? Lead()
    }
}

public struct AppConfig: Codable, Equatable {
    public var pollMinutes: Double = 3
    public var alerts = AlertOptions()
    public var accounts: [AccountConfig] = [
        AccountConfig(id: "personal", label: "Personal", configDir: "~/.claude", command: "claude"),
    ]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pollMinutes = try c.decodeIfPresent(Double.self, forKey: .pollMinutes) ?? 3
        alerts = try c.decodeIfPresent(AlertOptions.self, forKey: .alerts) ?? AlertOptions()
        accounts = try c.decodeIfPresent([AccountConfig].self, forKey: .accounts) ?? AppConfig().accounts
    }

    public static func load() -> AppConfig {
        Paths.migrateLegacyData()
        let file = Paths.dataDir.appendingPathComponent("config.json")
        if let data = try? Data(contentsOf: file), let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return cfg
        }
        let cfg = AppConfig()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(cfg).write(to: file)
        return cfg
    }
}

public enum Paths {
    public static var dataDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Claude Usage")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    public static func expandHome(_ p: String) -> String {
        p.hasPrefix("~") ? FileManager.default.homeDirectoryForCurrentUser.path + p.dropFirst() : p
    }

    static func migrateLegacyData() {
        let fm = FileManager.default
        let legacy = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude-usage")
        guard fm.fileExists(atPath: legacy.path),
              !fm.fileExists(atPath: dataDir.appendingPathComponent("config.json").path),
              let names = try? fm.contentsOfDirectory(atPath: legacy.path) else { return }
        for name in names where name == "config.json" || name == "alerts.json" || name.hasPrefix("snapshots-") {
            try? fm.copyItem(at: legacy.appendingPathComponent(name), to: dataDir.appendingPathComponent(name))
        }
    }
}
