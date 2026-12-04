import Foundation

public enum SharedCalendarAccount {
    /// Populated at runtime from local calendar settings; empty by default.
    public static let defaultAccount = ""
}

public struct SharedEventTime: Codable, Equatable {
    public var date: String?
    public var timestamp: String?
    public init(date: String? = nil, timestamp: String? = nil) {
        self.date = date; self.timestamp = timestamp
    }
    public var value: Date? {
        if let date { return WorkbenchDate.completeDate(date) }
        if let timestamp, let seconds = Double(timestamp), seconds.isFinite {
            return Date(timeIntervalSince1970: seconds)
        }
        return nil
    }
    /// Calendar/legacy AppleScript may report the last day's 23:59:59 for all-day events.
    public static func allDayEnd(start: Date, end: Date) -> String {
        let calendar = WorkbenchDate.calendar
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        let exclusive = end > last || last <= first ? calendar.date(byAdding: .day, value: 1, to: last)! : last
        return WorkbenchDate.key(max(exclusive, calendar.date(byAdding: .day, value: 1, to: first)!))
    }
}

public struct SharedCalendarEvent: Codable, Identifiable, Equatable {
    public var id: String
    public var summary: String
    public var calendarName: String
    public var startTime: SharedEventTime
    public var endTime: SharedEventTime
    public var location: String
    public var appLink: String
    public init(id: String, summary: String, calendarName: String, startTime: SharedEventTime,
                endTime: SharedEventTime, location: String = "", appLink: String = "") {
        self.id = id; self.summary = summary; self.calendarName = calendarName
        self.startTime = startTime; self.endTime = endTime; self.location = location; self.appLink = appLink
    }
    enum CodingKeys: String, CodingKey {
        case id = "event_id", summary, calendarName = "calendar_name", startTime = "start_time"
        case endTime = "end_time", location, appLink = "app_link"
    }
    public var startDate: Date? { startTime.value }
    public var endDate: Date? { endTime.value }
    public var day: String { startDate.map { WorkbenchDate.key($0) } ?? "" }
    public var timeLabel: String {
        guard startTime.date == nil, let startDate else { return "全天" }
        let start = WorkbenchDate.display(startDate, format: "HH:mm")
        guard let endDate else { return start }
        let end = WorkbenchDate.display(endDate, format: day == WorkbenchDate.key(endDate) ? "HH:mm" : "M/d HH:mm")
        return start + "–" + end
    }
}

public enum CalendarTaskKind: String, Codable { case research, daily, opportunity }

public struct CalendarSyncTask: Equatable {
    public let kind: CalendarTaskKind
    public let id: String
    public var title: String
    public var day: String
    public var detail: String
    public var completed: Bool
    public var url: String
    public init(kind: CalendarTaskKind, id: String, title: String, day: String,
                detail: String = "", completed: Bool = false, url: String = "") {
        self.kind = kind; self.id = id; self.title = title; self.day = day
        self.detail = detail; self.completed = completed; self.url = url
    }
    public var key: String { kind.rawValue + "/" + id }
    public static func localTasks(research: [DeliveryTask], daily: [TodoItem]) -> [Self] {
        let researchTasks = research.filter { WorkbenchDate.completeDate($0.dueDate) != nil }.map {
            Self(kind: .research, id: $0.id, title: RichTaskText.plainText($0.title), day: $0.dueDate,
                 detail: "所属项目：" + $0.projectName, completed: $0.completed)
        }
        let dailyTasks = daily.map {
            Self(kind: .daily, id: $0.id, title: RichTaskText.plainText($0.title), day: $0.scheduledDate,
                 detail: "分类：" + $0.category, completed: $0.completed)
        }
        return (researchTasks + dailyTasks).sorted { $0.key < $1.key }
    }
    public var marker: String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed)!
        return "[work-sticky:v1:" + kind.rawValue + "/" + encoded + "]"
    }
    public var eventTitle: String { (completed ? "✓ " : "") + title }
    public var noteBlock: String {
        let label = kind == .research ? "科研待办" : kind == .daily ? "日常待办" : "会议与征稿"
        return [marker, "类型：" + label, detail, "计划日期：" + day,
                "状态：" + (completed ? "已完成" : "未完成"), "[/work-sticky]"].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    public func notes(preserving original: String) -> String {
        if let first = original.range(of: marker),
           let last = original.range(of: "[/work-sticky]", range: first.upperBound..<original.endIndex) {
            return String(original[..<first.lowerBound]) + noteBlock + String(original[last.upperBound...])
        }
        return original.isEmpty ? noteBlock : original + "\n\n" + noteBlock
    }
    public static func managedKey(in notes: String) -> String? {
        for line in notes.components(separatedBy: .newlines) where line.hasPrefix("[work-sticky:v1:") && line.hasSuffix("]") {
            let key = String(line.dropFirst("[work-sticky:v1:".count).dropLast())
            let pieces = key.split(separator: "/", omittingEmptySubsequences: false)
            if pieces.count == 2, CalendarTaskKind(rawValue: String(pieces[0])) != nil,
               let id = String(pieces[1]).removingPercentEncoding, !id.isEmpty, id.count <= 200 {
                return String(pieces[0]) + "/" + id
            }
        }
        return nil
    }
    public static func sourceDay(in notes: String) -> String? {
        guard let first = notes.range(of: "[work-sticky:v1:"),
              let last = notes.range(of: "[/work-sticky]", range: first.upperBound..<notes.endIndex) else { return nil }
        for line in notes[first.lowerBound..<last.lowerBound].components(separatedBy: .newlines) where line.hasPrefix("计划日期：") {
            let key = String(line.dropFirst("计划日期：".count))
            if let date = WorkbenchDate.completeDate(key), WorkbenchDate.key(date) == key { return key }
        }
        return nil
    }
}

public struct CalendarSyncLink: Codable, Equatable {
    public var eventID: String
    public var externalID: String
    public var localDay: String
    public var remoteDay: String
    public var allDayInitialized: Bool?
    public init(eventID: String, externalID: String, localDay: String, remoteDay: String, allDayInitialized: Bool? = nil) {
        self.eventID = eventID; self.externalID = externalID; self.localDay = localDay; self.remoteDay = remoteDay
        self.allDayInitialized = allDayInitialized
    }
}

public enum CalendarDateDecision: Equatable {
    case create, unchanged, push, pull(String), conflict, missing
}

public enum CalendarDateSync {
    /// A three-way comparison keeps independent edits and does not resurrect a missing event.
    public static func decide(local: String, remote: String?, link: CalendarSyncLink?) -> CalendarDateDecision {
        guard let remote else { return link == nil ? .create : .missing }
        guard let link else { return local == remote ? .unchanged : .push }
        if local == remote { return .unchanged }
        let localChanged = local != link.localDay
        let remoteChanged = remote != link.remoteDay
        if localChanged && remoteChanged { return .conflict }
        if remoteChanged { return .pull(remote) }
        return .push
    }
}

public struct CalendarLinkStore: Codable {
    public var version = 1
    public var account = ""
    public var calendarID = ""
    public var sourceID = ""
    public var links: [String: CalendarSyncLink] = [:]
    public init(account: String = "") {
        self.account = account
    }
    public static func read(at url: URL, expectedAccount: String? = nil) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return Self(account: expectedAccount ?? "")
        }
        let result = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        let accountValid: Bool
        if let expectedAccount, !expectedAccount.isEmpty {
            accountValid = result.account == expectedAccount
        } else {
            accountValid = true
        }
        guard result.version == 1, accountValid,
              result.links.allSatisfy({ !$0.key.isEmpty && WorkbenchDate.completeDate($0.value.localDay) != nil && WorkbenchDate.completeDate($0.value.remoteDay) != nil }) else {
            throw WorkbenchFailure.message("日历关联记录有误，已保留原文件")
        }
        return result
    }
    public func save(at url: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
