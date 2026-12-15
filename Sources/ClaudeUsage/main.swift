import Cocoa
import UsageCore

if CommandLine.arguments.contains("--print-limits") {
    let store = UsageStore(config: AppConfig.load()) { print("alert:", $0) }
    let done = DispatchSemaphore(value: 0)
    Task {
        let data = (try? await store.limitsJSON(force: true)) ?? Data()
        print(String(decoding: data, as: UTF8.self))
        done.signal()
    }
    done.wait()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
