import Foundation

enum AppLogger {
    static var logsDirectory: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("GitHubPRMenuBar", isDirectory: true)
    }

    static var logFileURL: URL {
        logsDirectory.appendingPathComponent("debug.log")
    }

    private static let queue = DispatchQueue(label: "com.githubprmenubar.logger", qos: .utility)

    static func log(_ message: String, category: String = "App") {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(timestamp)] [\(category)] \(message)\n"
        #if DEBUG
        print(line, terminator: "")
        #endif

        guard AppSettings.shared.enableDebugLogging else { return }

        queue.async {
            do {
                try FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
                let url = logFileURL
                if FileManager.default.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    if let data = line.data(using: .utf8) {
                        try handle.write(contentsOf: data)
                    }
                } else {
                    try line.write(to: url, atomically: true, encoding: .utf8)
                }
            } catch {
                // Avoid recursive logging on disk failure
            }
        }
    }

    static func clearLog() {
        queue.async {
            try? FileManager.default.removeItem(at: logFileURL)
        }
    }
}
