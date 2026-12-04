import Foundation

public struct CalendarSyncSettings: Codable, Equatable {
    public var version: Int = 1
    public var enabled: Bool
    public var calendarID: String
    public var sourceID: String
    public var calendarTitle: String
    public var sourceTitle: String
    public var accountHint: String

    public init(
        enabled: Bool = false,
        calendarID: String = "",
        sourceID: String = "",
        calendarTitle: String = "",
        sourceTitle: String = "",
        accountHint: String = ""
    ) {
        self.enabled = enabled
        self.calendarID = calendarID
        self.sourceID = sourceID
        self.calendarTitle = calendarTitle
        self.sourceTitle = sourceTitle
        self.accountHint = accountHint
    }

    public var displayAccount: String {
        if !calendarTitle.isEmpty { return calendarTitle }
        if !accountHint.isEmpty { return accountHint }
        return ""
    }

    public var isGoogleAccount: Bool {
        let lowerTitle = displayAccount.lowercased()
        let lowerSource = sourceTitle.lowercased()
        return lowerTitle.contains("@gmail.com") || lowerSource.contains("google")
    }
}

public struct CalendarSettingsStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func read(legacyLinksURL: URL? = nil, defaultEnabled: Bool = false) throws -> CalendarSyncSettings {
        if FileManager.default.fileExists(atPath: url.path) {
            let decoded = try JSONDecoder().decode(CalendarSyncSettings.self, from: Data(contentsOf: url))
            guard decoded.version == 1 else {
                throw WorkbenchFailure.message("日历设置版本不支持，已保留原文件")
            }
            return decoded
        }
        if let legacyLinksURL,
           FileManager.default.fileExists(atPath: legacyLinksURL.path),
           let legacy = try? CalendarLinkStore.read(at: legacyLinksURL, expectedAccount: nil),
           (!legacy.calendarID.isEmpty || !legacy.account.isEmpty) {
            return CalendarSyncSettings(
                enabled: true,
                calendarID: legacy.calendarID,
                sourceID: legacy.sourceID,
                calendarTitle: legacy.account,
                sourceTitle: "",
                accountHint: legacy.account
            )
        }
        return CalendarSyncSettings(enabled: defaultEnabled)
    }

    public func save(_ settings: CalendarSyncSettings) throws {
        var normalized = settings
        normalized.version = 1
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(normalized)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
