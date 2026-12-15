import Cocoa
import ServiceManagement
import UserNotifications
import UsageCore
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate,
    UNUserNotificationCenterDelegate {
    private let popoverWidth: CGFloat = 340
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var popoverView: WKWebView!
    private var dashboard: NSWindow?
    private var store: UsageStore!
    private var schemeHandler: SchemeHandler!
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = AppConfig.load()
        if !UserDefaults.standard.bool(forKey: "loginItemInitialized") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "loginItemInitialized")
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        store = UsageStore(config: config) { message in
            let content = UNMutableNotificationContent()
            content.title = "Claude usage"
            content.body = message
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        schemeHandler = SchemeHandler(store: store, webRoot: Bundle.main.resourceURL!.appendingPathComponent("web"))

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: "Claude usage")
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popoverView = makeWebView(width: popoverWidth, height: 300)
        popoverView.configuration.userContentController.add(self, name: "resize")
        popoverView.load(URLRequest(url: pageURL(embed: true)))
        let controller = NSViewController()
        controller.view = popoverView
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: popoverWidth, height: 300)
        popover.behavior = .transient

        refreshTitle()
        timer = Timer.scheduledTimer(withTimeInterval: config.pollMinutes * 60, repeats: true) { [weak self] _ in self?.refreshTitle() }
        Task.detached { [store] in await store?.warmLogs() }
    }

    private func pageURL(embed: Bool) -> URL {
        URL(string: "\(SchemeHandler.scheme)://app/index.html\(embed ? "?embed=1" : "")")!
    }

    private func makeWebView(width: CGFloat, height: CGFloat) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: SchemeHandler.scheme)
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: config)
        view.navigationDelegate = self
        return view
    }

    private func refreshTitle(force: Bool = false) {
        Task { [weak self, store] in
            guard let store else { return }
            let views = await store.limits(maxAge: force ? 30e3 : store.pollInterval - 5e3)
            await MainActor.run { self?.render(views) }
        }
    }

    private func render(_ accounts: [AccountView]) {
        guard !accounts.isEmpty else { return setTitle("–", tooltip: "No accounts configured", color: nil) }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        var parts: [String] = []
        var lines: [String] = []
        var worst = 0.0
        for a in accounts {
            let prefix = accounts.count > 1 ? "\(a.label.prefix(1)) " : ""
            guard a.ok else {
                parts.append("\(prefix)!")
                lines.append("\(a.label): \(a.error?.message ?? "unavailable")")
                continue
            }
            let session = a.limits.first { $0.kind == "session" } ?? a.limits.first
            parts.append(prefix + (session.map { "\(Int($0.percent.rounded()))%" } ?? "–"))
            worst = max(worst, a.limits.map(\.percent).max() ?? 0)
            lines.append("\(a.label): " + a.limits.map {
                "\($0.label) \(Int($0.percent.rounded()))%, resets \(f.string(from: Date(timeIntervalSince1970: $0.resetsAt / 1000)))"
            }.joined(separator: " · "))
        }
        setTitle(parts.joined(separator: "  "), tooltip: lines.joined(separator: "\n"),
                 color: worst >= 95 ? .systemRed : worst >= 80 ? .systemOrange : nil)
    }

    private func setTitle(_ text: String, tooltip: String, color: NSColor?) {
        guard let button = statusItem.button else { return }
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)]
        if let color { attrs[.foregroundColor] = color }
        button.attributedTitle = NSAttributedString(string: " " + text, attributes: attrs)
        button.toolTip = tooltip
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
            popoverView.evaluateJavaScript("window.__refresh && window.__refresh()")
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Refresh", action: #selector(refreshAll), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Open Dashboard", action: #selector(openDashboard), keyEquivalent: "d").target = self
        menu.addItem(withTitle: "Edit Accounts…", action: #selector(editConfig), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Claude Usage", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func refreshAll() {
        refreshTitle(force: true)
        popoverView.evaluateJavaScript("window.__refresh && window.__refresh()")
    }

    @objc private func openDashboard() {
        popover.performClose(nil)
        if dashboard == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Claude Usage"
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 420, height: 400)
            window.contentView = makeWebView(width: 1180, height: 860)
            (window.contentView as? WKWebView)?.load(URLRequest(url: pageURL(embed: false)))
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("Dashboard")
            dashboard = window
        }
        NSApp.setActivationPolicy(.regular)
        dashboard?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func editConfig() {
        NSWorkspace.shared.open(Paths.dataDir.appendingPathComponent("config.json"))
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "resize", let height = message.body as? Double else { return }
        popover.contentSize = NSSize(width: popoverWidth, height: min(max(CGFloat(height), 120), 700))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let target = action.request.url else { return decisionHandler(.allow) }
        decisionHandler(.cancel)
        if target.scheme == SchemeHandler.scheme {
            openDashboard()
        } else {
            NSWorkspace.shared.open(target)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
