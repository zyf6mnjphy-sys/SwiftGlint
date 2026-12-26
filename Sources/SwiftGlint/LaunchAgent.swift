import Foundation

enum LaunchAgent {
    private static let label = "com.personal.swiftglint"
    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    private static var domain: String { "gui/\(getuid())" }
    private static var target: String { "\(domain)/\(label)" }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func setEnabled(_ enabled: Bool) throws {
        let loaded = try launchctl(["print", target], check: false)
        if enabled {
            let previous = try? Data(contentsOf: file)
            let settings: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", "-g", "-a", "/Applications/SwiftGlint.app"],
                "RunAtLoad": true
            ]
            let plist = try PropertyListSerialization.data(fromPropertyList: settings, format: .xml, options: 0)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try plist.write(to: file, options: .atomic)
            do {
                if !loaded {
                    try launchctl(["enable", target])
                    try launchctl(["bootstrap", domain, file.path])
                }
            } catch {
                if let previous { try? previous.write(to: file, options: .atomic) }
                else { try? FileManager.default.removeItem(at: file) }
                throw error
            }
        } else {
            if loaded { try launchctl(["bootout", target]) }
            if isEnabled {
                do { try FileManager.default.removeItem(at: file) }
                catch {
                    if loaded { _ = try? launchctl(["bootstrap", domain, file.path]) }
                    throw error
                }
            }
        }
    }

    @discardableResult
    private static func launchctl(_ arguments: [String], check: Bool = true) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = check ? errors : FileHandle.nullDevice
        try process.run()
        let data = check ? errors.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()
        if check, process.terminationStatus != 0 {
            let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: label, code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: message.isEmpty ? "launchctl 执行失败" : message])
        }
        return process.terminationStatus == 0
    }
}
