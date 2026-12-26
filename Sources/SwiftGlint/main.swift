import AppKit
@preconcurrency import ApplicationServices
import Darwin
import SwiftGlintCore

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--permission-status"] {
    print(AXIsProcessTrusted() ? "granted" : "missing")
    exit(EXIT_SUCCESS)
}
if !arguments.isEmpty {
    guard arguments.count == 2, arguments[0] == "--lookup" else {
        FileHandle.standardError.write(Data("Usage: SwiftGlint --lookup <word> | --permission-status\n".utf8))
        exit(EX_USAGE)
    }
    let store = DictionaryStore()
    let results = store.lookup(arguments[1], useSystemFallback: true)
    for entry in results {
        let detail = [entry.partOfSpeechLabel] + entry.badges + (entry.isSystemDefinition ? ["系统词典"] : [])
        let fields = detail.filter { !$0.isEmpty }
        let term = entry.matchedTerm.map { "\($0) → " } ?? ""
        let labels = fields.isEmpty ? "" : "  [\(fields.joined(separator: " · "))]"
        print("\(term)\(entry.text)\(labels)")
    }
    if results.isEmpty {
        let message = store.status.hasOfflineData ? "未找到释义。" : "离线词典不可用。"
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }
    exit(results.isEmpty ? 1 : 0)
}

// Keep a per-user lock for direct launches as well as launches through LaunchServices.
let lockPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("com.personal.swiftglint.lock").path
let instanceLock: Int32? = {
    let descriptor = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    if descriptor >= 0 {
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return descriptor }
        let error = errno
        close(descriptor)
        if error == EWOULDBLOCK { exit(0) }
    }
    if ToolHubBridge.hasEarlierInstance(of: "com.personal.swiftglint") { exit(0) }
    return nil
}()

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
if let instanceLock { close(instanceLock) }
