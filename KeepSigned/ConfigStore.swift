import Foundation

/// Targets live in ~/Library/Application Support/KeepSigned/targets.json.
/// No Apple ID or password is stored: signing uses the account already signed in to Xcode.
enum ConfigStore {
    static var directory: URL {
        let dir: URL
        // KEEPSIGNED_HOME lets tests and "fresh user" checks run without touching the real config.
        if let home = ProcessInfo.processInfo.environment["KEEPSIGNED_HOME"], home.hasPrefix("/") {
            dir = URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        } else if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            // Unit tests run inside the app: the real targets would be re-signed and installed.
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("KeepSignedTests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            dir = base.appendingPathComponent("KeepSigned", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return dir
    }

    static var fileURL: URL { directory.appendingPathComponent("targets.json") }
    static var settingsURL: URL { directory.appendingPathComponent("settings.json") }
    static var logURL: URL { directory.appendingPathComponent("resign.log") }

    static func derivedData(for id: UUID) -> URL {
        directory.appendingPathComponent("DerivedData/\(id.uuidString)", isDirectory: true)
    }

    /// A file that exists but won't decode is renamed to "targets.json.corrupt-<time>" before returning
    /// an empty list, so the next save can't overwrite the user's only copy.
    static func load(from url: URL = fileURL, now: Date = Date()) -> [ResignTarget] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let targets = try? decoder.decode([ResignTarget].self, from: data) { return targets }
        moveCorruptAside(url, now: now)
        return []
    }

    private static func moveCorruptAside(_ url: URL, now: Date) {
        let stamp = ISO8601DateFormatter.string(from: now, timeZone: .current,
                                                formatOptions: [.withFullDate, .withTime])  // no ":" in the name
        try? FileManager.default.moveItem(at: url, to: URL(fileURLWithPath: url.path + ".corrupt-\(stamp)"))
    }

    static func save(_ targets: [ResignTarget]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(targets) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Same rule as `load`: a corrupt file is moved aside, so the bundle prefix can still be recovered.
    static func loadSettings(from url: URL = settingsURL, now: Date = Date()) -> AppSettings {
        guard let data = try? Data(contentsOf: url) else { return AppSettings() }
        if let s = try? JSONDecoder().decode(AppSettings.self, from: data) { return s }
        moveCorruptAside(url, now: now)
        return AppSettings()
    }

    static func saveSettings(_ s: AppSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(s) else { return }
        try? data.write(to: settingsURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsURL.path)
    }
}

/// Per-user values, detected or chosen in the setup wizard. Stored only on this Mac.
struct AppSettings: Codable, Equatable {
    var teamID: String?
    /// e.g. "dev.example"; apps that use $(BUNDLE_ID_PREFIX) get "<prefix>.<app>".
    var bundlePrefix: String?
    var onboardingDone = false
}
