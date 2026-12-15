import Foundation
import UniformTypeIdentifiers
import UsageCore
import WebKit

final class SchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "claude-usage"

    private let store: UsageStore
    private let webRoot: URL
    private var stopped = Set<ObjectIdentifier>()

    init(store: UsageStore, webRoot: URL) {
        self.store = store
        self.webRoot = webRoot
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let param = { (name: String) in query.first { $0.name == name }?.value }

        switch url.path {
        case "/api/limits":
            let force = param("force") != nil
            respondAsync(task) { [store] in try await store.limitsJSON(force: force) }
        case "/api/history":
            let account = param("account") ?? ""
            let days = min(365, max(1, Int(param("days") ?? "") ?? 30))
            respondAsync(task) { [store] in try await store.historyJSON(account: account, days: days) }
        default:
            let rel = url.path == "/" || url.path.isEmpty ? "index.html" : String(url.path.dropFirst())
            let file = webRoot.appendingPathComponent(rel).standardizedFileURL
            guard file.path.hasPrefix(webRoot.standardizedFileURL.path), let data = try? Data(contentsOf: file) else {
                return respond(task, status: 404, data: Data("not found".utf8), type: "text/plain")
            }
            let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            respond(task, status: 200, data: data, type: type)
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }

    private func respondAsync(_ task: WKURLSchemeTask, _ body: @escaping () async throws -> Data?) {
        Task {
            let result: (Int, Data)
            do {
                if let data = try await body() { result = (200, data) } else { result = (404, Data("{\"error\":\"not found\"}".utf8)) }
            } catch {
                result = (500, Data("{\"error\":\"\(error.localizedDescription)\"}".utf8))
            }
            await MainActor.run { self.respond(task, status: result.0, data: result.1, type: "application/json") }
        }
    }

    private func respond(_ task: WKURLSchemeTask, status: Int, data: Data, type: String) {
        guard stopped.remove(ObjectIdentifier(task)) == nil, let url = task.request.url else { return }
        let headers = ["Content-Type": type, "Cache-Control": "no-store", "Content-Length": String(data.count)]
        task.didReceive(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }
}
