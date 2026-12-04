import Foundation

public enum BoardColorKey: String, Codable, CaseIterable, Identifiable, Sendable {
    case purple
    case blue
    case green
    case amber
    case coral
    case teal
    case slate

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .purple: return "紫"
        case .blue: return "蓝"
        case .green: return "绿"
        case .amber: return "琥珀"
        case .coral: return "珊瑚"
        case .teal: return "青墨"
        case .slate: return "岩灰"
        }
    }

    /// Two-tier palette for primary/secondary boards (1 item, 2+ items).
    public var twoTierHexes: (UInt32, UInt32) {
        switch self {
        case .purple: return (0x9060D3, 0x6537B8)
        case .blue: return (0x659BCB, 0x356FA8)
        case .green: return (0x7BCB9F, 0x3F8E65)
        case .amber: return (0xE0A952, 0xB8771E)
        case .coral: return (0xDE7D74, 0xB74A43)
        case .teal: return (0x5FA8A5, 0x2F7877)
        case .slate: return (0x8594A4, 0x526173)
        }
    }

    /// Four-tier palette for higher-volume daily boards (1, 2, 3-5, 6+ items).
    public var fourTierHexes: (UInt32, UInt32, UInt32, UInt32) {
        switch self {
        case .green: return (0xDDEFE6, 0xB3DFC7, 0x7BCB9F, 0x4DAA7D)
        case .purple: return (0xECE3F8, 0xCFB7EE, 0xA880DF, 0x6E42BE)
        case .blue: return (0xE2EEF8, 0xB5D3EC, 0x76AAD8, 0x3A74AD)
        case .amber: return (0xF9EEDB, 0xF1D5A5, 0xE2B15F, 0xBD7E22)
        case .coral: return (0xF9E4E2, 0xF0BDB8, 0xE0877F, 0xBC5049)
        case .teal: return (0xDFEFEF, 0xB1D8D7, 0x6EB3B0, 0x337E7C)
        case .slate: return (0xE7ECF0, 0xC6D0DA, 0x92A2B2, 0x576779)
        }
    }

    public func swatchHex() -> UInt32 {
        twoTierHexes.1
    }

    public func heatmapHex(for count: Int, fourTier: Bool) -> UInt32 {
        guard count > 0 else { return 0xEFEFEF }
        if !fourTier {
            let (low, high) = twoTierHexes
            return count == 1 ? low : high
        }
        let (t1, t2, t3, t4) = fourTierHexes
        switch count {
        case 1: return t1
        case 2: return t2
        case 3...5: return t3
        default: return t4
        }
    }
}

public struct BoardSlotConfig: Codable, Equatable, Sendable {
    public var title: String
    public var color: BoardColorKey
    public var visible: Bool

    public init(title: String, color: BoardColorKey, visible: Bool = true) {
        self.title = title
        self.color = color
        self.visible = visible
    }
}

public struct BoardPreferences: Codable, Equatable, Sendable {
    public var version: Int = 1
    public var research: BoardSlotConfig
    public var policy: BoardSlotConfig
    public var daily: BoardSlotConfig

    public init(research: BoardSlotConfig, policy: BoardSlotConfig, daily: BoardSlotConfig) {
        self.research = research
        self.policy = policy
        self.daily = daily
    }

    public static func preset(
        researchTitle: String,
        policyTitle: String,
        dailyTitle: String,
        researchColor: BoardColorKey = .purple,
        policyColor: BoardColorKey = .blue,
        dailyColor: BoardColorKey = .green
    ) -> Self {
        Self(
            research: BoardSlotConfig(title: researchTitle, color: researchColor, visible: true),
            policy: BoardSlotConfig(title: policyTitle, color: policyColor, visible: true),
            daily: BoardSlotConfig(title: dailyTitle, color: dailyColor, visible: true)
        )
    }

    public subscript(_ slot: WorkCalendarCategory) -> BoardSlotConfig {
        get {
            switch slot {
            case .research: return research
            case .policy: return policy
            case .daily: return daily
            }
        }
        set {
            switch slot {
            case .research: research = newValue
            case .policy: policy = newValue
            case .daily: daily = newValue
            }
        }
    }

    public var visibleSlots: [WorkCalendarCategory] {
        let slots = WorkCalendarCategory.allCases.filter { self[$0].visible }
        return slots.isEmpty ? [.daily] : slots
    }

    public func title(for slot: WorkCalendarCategory) -> String {
        let trimmed = self[slot].title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? slot.rawValue : trimmed
    }

    public func color(for slot: WorkCalendarCategory) -> BoardColorKey {
        self[slot].color
    }

    public func isVisible(_ slot: WorkCalendarCategory) -> Bool {
        visibleSlots.contains(slot)
    }

    public func normalized(fallback: BoardPreferences) -> BoardPreferences {
        var copy = self
        copy.version = 1
        for slot in WorkCalendarCategory.allCases {
            var item = copy[slot]
            let cleaned = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty {
                item.title = fallback[slot].title
            } else if cleaned.count > 20 {
                item.title = String(cleaned.prefix(20))
            } else {
                item.title = cleaned
            }
            copy[slot] = item
        }
        if !copy.research.visible && !copy.policy.visible && !copy.daily.visible {
            copy.daily.visible = true
        }
        return copy
    }
}

public struct BoardPreferencesStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func read(defaults: BoardPreferences) throws -> BoardPreferences {
        guard FileManager.default.fileExists(atPath: url.path) else { return defaults }
        let decoded = try JSONDecoder().decode(BoardPreferences.self, from: Data(contentsOf: url))
        guard decoded.version == 1 else {
            throw WorkbenchFailure.message("板块配置版本不支持，已保留原文件")
        }
        return decoded.normalized(fallback: defaults)
    }

    public func save(_ preferences: BoardPreferences, defaults: BoardPreferences) throws {
        let normalized = preferences.normalized(fallback: defaults)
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
