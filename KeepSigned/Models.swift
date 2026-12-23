import Foundation

/// One iOS app that KeepSigned keeps re-signed on one device.
struct ResignTarget: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Absolute path to a .xcodeproj or .xcworkspace.
    var projectPath: String
    var scheme: String
    /// Device UDID as shown by `xcrun devicectl list devices`.
    var deviceID: String
    /// Re-sign automatically once less than this many hours remain.
    var thresholdHours: Int = 48
    var autoRenew: Bool = true
    /// Learned from the first successful build; used to find the cached profile.
    var bundleID: String?

    // State from the last run.
    var expiresAt: Date?
    var lastRunAt: Date?
    var lastSucceeded: Bool?
    var lastMessage: String?
    /// Consecutive failures and when the last failed attempt started; drive auto-renew backoff.
    var failureCount: Int?
    var lastFailureAt: Date?
    /// Last failure message a notification was sent for, so the same error notifies once.
    var lastNotifiedMessage: String?
    /// Kept apart from failures: a phone that comes and goes must not repeat either notification.
    var offlineNotified: Bool?
}

enum ValidationError: LocalizedError, Equatable {
    case name, projectPath, scheme, deviceID, threshold

    var errorDescription: String? {
        switch self {
        case .name: return "名稱需為 1–60 字"
        case .projectPath: return "專案路徑需為存在的 .xcodeproj 或 .xcworkspace"
        case .scheme: return "Scheme 只能含英數、空白、底線、點、連字號，且需以英數開頭"
        case .deviceID: return "裝置 ID 格式不正確"
        case .threshold: return "提前續簽時數需介於 1–144"
        }
    }
}

/// Every value here ends up as an argument to xcodebuild/devicectl, so it is
/// checked before use. Leading "-" is rejected to rule out option injection.
enum Validator {
    private static let schemePattern = #"^[A-Za-z0-9][A-Za-z0-9 _.\-]{0,99}$"#
    private static let devicePattern = #"^[A-Za-z0-9][A-Za-z0-9\-]{7,63}$"#

    static func validate(_ t: ResignTarget, fileManager: FileManager = .default) throws {
        let name = t.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.count <= 60 else { throw ValidationError.name }
        guard isValidProjectPath(t.projectPath, fileManager: fileManager) else { throw ValidationError.projectPath }
        guard matches(t.scheme, schemePattern) else { throw ValidationError.scheme }
        guard matches(t.deviceID, devicePattern) else { throw ValidationError.deviceID }
        guard (1...144).contains(t.thresholdHours) else { throw ValidationError.threshold }
    }

    static func isValidProjectPath(_ path: String, fileManager: FileManager = .default) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        // Reject paths that change meaning once normalised (e.g. "..").
        guard url.path == path || url.path + "/" == path else { return false }
        guard ["xcodeproj", "xcworkspace"].contains(url.pathExtension) else { return false }
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    static func isValidTeamID(_ s: String) -> Bool { matches(s, #"^[A-Z0-9]{10}$"#) }

    /// Two or more dot-separated labels, e.g. "dev.example".
    static func isValidBundlePrefix(_ s: String) -> Bool {
        matches(s, #"^[a-z][a-z0-9-]{0,30}(\.[a-z][a-z0-9-]{0,30}){1,3}$"#)
    }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        // Whole string: "$" alone also matches before a trailing newline, e.g. in a pasted Team ID.
        s.range(of: pattern, options: .regularExpression) == s.startIndex..<s.endIndex
    }
}

extension ResignTarget {
    func remaining(now: Date = Date()) -> TimeInterval? {
        expiresAt.map { $0.timeIntervalSince(now) }
    }

    /// True when auto-renew should run now. Unknown expiry never triggers it:
    /// the first sign has to be started by hand.
    func needsRenewal(now: Date = Date()) -> Bool {
        guard autoRenew, let left = remaining(now: now) else { return false }
        return left < TimeInterval(thresholdHours) * 3600
    }

    /// Wait after `failures` consecutive failures: 1h, 2h, 4h, then capped at 8h.
    static func backoffDelay(failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(3600 * pow(2, Double(min(failures, 10) - 1)), 8 * 3600)
    }

    /// needsRenewal plus backoff after failures.
    func shouldAutoRenew(now: Date = Date()) -> Bool {
        guard needsRenewal(now: now) else { return false }
        guard let n = failureCount, n > 0, let last = lastFailureAt else { return true }
        // 10 min slack: the hourly timer and build time make "exactly 1h later" land a bit early.
        return now.timeIntervalSince(last) + 600 >= Self.backoffDelay(failures: n)
    }

    /// Records a failed attempt started at `startedAt`; returns true if a notification should be sent
    /// (only the first time a given message is seen).
    mutating func recordFailure(_ message: String, startedAt: Date) -> Bool {
        failureCount = (failureCount ?? 0) + 1
        lastFailureAt = startedAt
        lastSucceeded = false
        lastMessage = message
        guard lastNotifiedMessage != message else { return false }
        lastNotifiedMessage = message
        return true
    }

    static let offlineMessage = "裝置不在附近，請解鎖並連上同一個 Wi-Fi 或接線，之後會自動續簽"

    /// Records that a due renewal had to wait for the device; returns true once when under 24 hours remain.
    mutating func recordOffline(now: Date = Date()) -> Bool {
        // A real failure (e.g. Xcode signed out) is the more useful thing to keep on screen.
        if lastSucceeded != false { lastMessage = Self.offlineMessage }
        guard (remaining(now: now) ?? .infinity) < 24 * 3600, offlineNotified != true else { return false }
        offlineNotified = true
        return true
    }

    /// Worth a warning in the menu bar, including an app that auto-renew can't start on by itself.
    func needsAttention(now: Date = Date()) -> Bool {
        guard let left = remaining(now: now) else { return lastSucceeded == false || autoRenew }
        return lastSucceeded == false || left < 24 * 3600
    }

    /// Same app on the same device, so run results of one apply to the other.
    func hasSameInstall(as other: ResignTarget) -> Bool {
        projectPath == other.projectPath && scheme == other.scheme && deviceID == other.deviceID
    }

    /// This target's edited fields with `stored`'s run results: a renewal may finish while the editor is open.
    func keepingRunState(of stored: ResignTarget) -> ResignTarget {
        var t = stored
        if !hasSameInstall(as: stored) {
            // Another app or phone: the expiry and profile are unknown until its first run, like a new target.
            t = ResignTarget(id: stored.id, name: name, projectPath: projectPath, scheme: scheme, deviceID: deviceID)
            t.lastMessage = "專案或裝置已變更，請按一次「立即續簽」，之後才會自動續簽"
        }
        t.name = name
        t.projectPath = projectPath
        t.scheme = scheme
        t.deviceID = deviceID
        t.thresholdHours = thresholdHours
        t.autoRenew = autoRenew
        return t
    }

    mutating func recordSuccess() {
        failureCount = nil
        lastFailureAt = nil
        lastNotifiedMessage = nil
        offlineNotified = nil
        lastSucceeded = true
    }
}
