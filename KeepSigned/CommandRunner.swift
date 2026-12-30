import Foundation

enum RunnerError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let m) = self { return m }
        return nil
    }
}

struct CommandResult {
    var status: Int32
    var output: Data
    var text: String { String(decoding: output, as: UTF8.self) }
}

/// Runs a tool directly (no shell), so arguments are never re-parsed.
enum CommandRunner {
    /// Xcode's developer folder if the Mac is set to one without xcodebuild, usually the command line tools
    /// installed before Xcode; xcrun would then find neither xcodebuild nor devicectl. nil: leave the choice alone.
    static func developerDirOverride(environment: [String: String], selected: String?,
                                     hasXcodebuild: (String) -> Bool) -> String? {
        let xcode = "/Applications/Xcode.app/Contents/Developer"
        guard environment["DEVELOPER_DIR"] == nil, let selected, !hasXcodebuild(selected),
              hasXcodebuild(xcode) else { return nil }
        return xcode
    }

    static func run(_ executable: String, _ arguments: [String],
                    timeout: TimeInterval, killDelay: TimeInterval = 10, logTo logURL: URL? = nil,
                    developerLink: String = "/var/db/xcode_select_link") async throws -> CommandResult {
        // Output goes to a temp file rather than a pipe so a chatty xcodebuild can't fill the pipe and stall.
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("keepsigned-\(UUID().uuidString).out")
        FileManager.default.createFile(atPath: outURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: outURL) }
        let handle = try FileHandle(forWritingTo: outURL)
        defer { try? handle.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        let environment = ProcessInfo.processInfo.environment
        if let dir = developerDirOverride(
            environment: environment,
            selected: try? FileManager.default.destinationOfSymbolicLink(atPath: developerLink),
            hasXcodebuild: { FileManager.default.isExecutableFile(atPath: $0 + "/usr/bin/xcodebuild") }) {
            process.environment = environment.merging(["DEVELOPER_DIR": dir]) { $1 }
        }

        let status: Int32 = try await withCheckedThrowingContinuation { cont in
            process.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                cont.resume(throwing: error)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard process.isRunning else { return }
                process.terminate()
                // A tool that ignores SIGTERM would leave "running" set and block every later renewal.
                DispatchQueue.global().asyncAfter(deadline: .now() + killDelay) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
        let data = (try? Data(contentsOf: outURL)) ?? Data()
        if let logURL { Log.appendRaw(data, to: logURL) }
        return CommandResult(status: status, output: data)
    }
}

enum Log {
    /// Past `maxBytes` the log is moved to "<name>.1" (replacing the previous one) and restarted.
    static func appendRaw(_ data: Data, to url: URL, maxBytes: Int = 5_000_000) {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > maxBytes {
            let old = URL(fileURLWithPath: url.path + ".1")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: url, to: old)
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    }
}
