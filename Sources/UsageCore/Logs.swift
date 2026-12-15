import Foundation

public struct UsageRecord: Equatable {
    public let key: String
    public let ts: Double
    public let model: String
    public let family: String
    public let project: String
    public let session: String?
    public let input: Double
    public let output: Double
    public let cacheWrite5m: Double
    public let cacheWrite1h: Double
    public let cacheRead: Double
    public let tokens: Double
    public let cost: Double
}

enum LogParser {
    private static let assistantNeedle = Data("\"assistant\"".utf8)
    private static let usageNeedle = Data("\"usage\"".utf8)
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let iso = ISO8601DateFormatter()

    static func parse(_ line: Data) -> UsageRecord? {
        guard line.range(of: assistantNeedle) != nil, line.range(of: usageNeedle) != nil,
              let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              d["type"] as? String == "assistant",
              let m = d["message"] as? [String: Any],
              let u = m["usage"] as? [String: Any],
              let model = m["model"] as? String, !model.hasPrefix("<"),
              let tsString = d["timestamp"] as? String,
              let date = isoFrac.date(from: tsString) ?? iso.date(from: tsString) else { return nil }

        func num(_ dict: [String: Any]?, _ k: String) -> Double { (dict?[k] as? NSNumber)?.doubleValue ?? 0 }
        let cc = u["cache_creation"] as? [String: Any]
        let cw1h = num(cc, "ephemeral_1h_input_tokens")
        let cw5m = cc != nil ? num(cc, "ephemeral_5m_input_tokens") : num(u, "cache_creation_input_tokens")
        let input = num(u, "input_tokens")
        let output = num(u, "output_tokens")
        let cacheRead = num(u, "cache_read_input_tokens")
        var project = d["cwd"] as? String ?? "unknown"
        if project.hasPrefix(home) { project = "~" + project.dropFirst(home.count) }

        return UsageRecord(
            key: "\(m["id"] as? String ?? ""):\(d["requestId"] as? String ?? "")",
            ts: date.timeIntervalSince1970 * 1000,
            model: model,
            family: Pricing.family(model),
            project: project,
            session: d["sessionId"] as? String,
            input: input, output: output, cacheWrite5m: cw5m, cacheWrite1h: cw1h, cacheRead: cacheRead,
            tokens: input + output + cw5m + cw1h + cacheRead,
            cost: Pricing.cost(model: model, input: input, output: output, cacheWrite5m: cw5m, cacheWrite1h: cw1h,
                               cacheRead: cacheRead, fast: u["speed"] as? String == "fast")
        )
    }

    // Returns the offset just past the last complete line, so a half-written line is re-read next time.
    static func readLines(path: String, from offset: UInt64, to size: UInt64, _ onLine: (Data) -> Void) -> UInt64 {
        guard let h = FileHandle(forReadingAtPath: path) else { return offset }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        var pos = offset
        var carry = Data()
        while pos < size {
            let chunk = h.readData(ofLength: Int(min(4 << 20, size - pos)))
            if chunk.isEmpty { break }
            pos += UInt64(chunk.count)
            var data = carry
            data.append(chunk)
            var start = data.startIndex
            while let nl = data[start...].firstIndex(of: 0x0A) {
                if nl > start { onLine(data[start..<nl]) }
                start = data.index(after: nl)
            }
            carry = Data(data[start...])
        }
        return pos - UInt64(carry.count)
    }
}

public actor LogIndex {
    private let root: URL
    private var offsets: [String: UInt64] = [:]
    private var records: [String: UsageRecord] = [:]
    private var refreshedAt: Double = 0

    public init(configDir: String) {
        root = URL(fileURLWithPath: configDir).appendingPathComponent("projects")
    }

    public var count: Int { records.count }

    public func refresh(maxAge: Double = 30e3) {
        let now = Date().timeIntervalSince1970 * 1000
        guard now - refreshedAt >= maxAge else { return }
        scan()
        refreshedAt = Date().timeIntervalSince1970 * 1000
    }

    private func scan() {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return }
        var work: [(String, UInt64)] = []
        for case let url as URL in e where url.pathExtension == "jsonl" {
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(UInt64.init) else { continue }
            let prev = offsets[url.path]
            if let prev, size < prev {
                offsets.removeAll()
                records.removeAll()
                return scan()
            }
            if prev == nil || size > prev! { work.append((url.path, size)) }
        }
        for (path, size) in work {
            offsets[path] = LogParser.readLines(path: path, from: offsets[path] ?? 0, to: size) { line in
                if let r = LogParser.parse(line) { records[r.key] = r }
            }
        }
    }

    public func since(_ ts: Double) -> [UsageRecord] {
        records.values.filter { $0.ts >= ts }
    }
}
