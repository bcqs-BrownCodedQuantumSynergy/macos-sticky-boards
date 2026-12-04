import Foundation

public enum WorkbenchFailure: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

public struct ResearchRecord: Codable, Identifiable, Equatable {
    public let id: String
    public let fields: [String: String]
    public var title: String { fields["标题"] ?? fields["项目名称"] ?? fields["名称"] ?? "未命名记录" }
    public var status: String { fields["状态"] ?? fields["进度"] ?? "" }
    public subscript(_ key: String) -> String { fields[key] ?? "" }
    public var isDrafting: Bool { ["起草中", "返修中"].contains(status) }
    public var isFinished: Bool {
        let finished: Set<String> = [
            "已完成", "完成", "已有结果", "已出结果", "结果已出", "结果已反馈", "已反馈结果",
            "已接收", "已录用", "已见刊", "已发表", "已出版", "已结项", "已结题", "已结束", "已办结",
            "completed", "done", "finished", "accepted", "published"
        ]
        return ["状态", "进度", "工作进度"].contains {
            finished.contains(self[$0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
    }
    public init(id: String, fields: [String: String]) { self.id = id; self.fields = fields }
}

public struct WorkbenchSnapshot: Codable, Equatable {
    public let projects: [ResearchRecord]
    public let papers: [ResearchRecord]
    public let events: [ResearchRecord]
    public let reviews: [ResearchRecord]
    public let fetchedAt: Date

    public init(projects: [ResearchRecord], papers: [ResearchRecord], events: [ResearchRecord],
                reviews: [ResearchRecord] = [], fetchedAt: Date) {
        self.projects = projects
        self.papers = papers
        self.events = events
        self.reviews = reviews
        self.fetchedAt = fetchedAt
    }

    enum CodingKeys: String, CodingKey {
        case projects, papers, events, reviews, fetchedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        projects = try container.decode([ResearchRecord].self, forKey: .projects)
        papers = try container.decode([ResearchRecord].self, forKey: .papers)
        events = try container.decode([ResearchRecord].self, forKey: .events)
        reviews = try container.decodeIfPresent([ResearchRecord].self, forKey: .reviews) ?? []
        fetchedAt = try container.decode(Date.self, forKey: .fetchedAt)
    }

    public static func decode(_ bytes: Data, at date: Date = Date()) throws -> Self {
        let root = try checkedObject(bytes)
        guard let data = root["data"] as? [String: Any] else {
            throw WorkbenchFailure.message("工作台响应缺少 data")
        }
        func parseRows(_ rows: [[String: Any]]) throws -> [ResearchRecord] {
            try rows.map { row in
                guard let id = row["id"] as? String, !id.isEmpty,
                      let fields = row["fields"] as? [String: Any] else {
                    throw WorkbenchFailure.message("工作台记录格式不符")
                }
                return ResearchRecord(id: id, fields: fields.mapValues(cellText))
            }
        }
        func records(_ key: String) throws -> [ResearchRecord] {
            guard let rows = data[key] as? [[String: Any]] else {
                throw WorkbenchFailure.message("工作台响应缺少 \(key) 表")
            }
            return try parseRows(rows)
        }
        func optionalRecords(_ key: String) throws -> [ResearchRecord] {
            guard let raw = data[key], !(raw is NSNull) else { return [] }
            guard let rows = raw as? [[String: Any]] else {
                throw WorkbenchFailure.message("工作台响应 \(key) 表格式不符")
            }
            return try parseRows(rows)
        }
        return try Self(projects: records("projects"), papers: records("papers"),
                        events: records("events"), reviews: optionalRecords("reviews"), fetchedAt: date)
    }

    public func upcoming(on date: Date) -> [ResearchRecord] {
        let today = WorkbenchDate.calendar.startOfDay(for: date)
        return events.filter {
            !$0.isFinished && ["进行中", "待跟进"].contains($0.status)
            && !["已提交", "结果已反馈"].contains($0["工作进度"])
            && WorkbenchDate.completeDate($0["截止日期"]).map { $0 >= today } == true
        }.sorted {
            WorkbenchDate.completeDate($0["截止日期"])! < WorkbenchDate.completeDate($1["截止日期"])!
        }
    }
}

public func cellText(_ cell: Any) -> String {
    if cell is NSNull { return "" }
    if let string = cell as? String { return string }
    if let array = cell as? [Any] { return array.map(cellText).filter { !$0.isEmpty }.joined(separator: ", ") }
    if let object = cell as? [String: Any] {
        return (object["text"] as? String) ?? (object["name"] as? String) ?? (object["url"] as? String) ?? ""
    }
    return String(describing: cell)
}

public func checkedObject(_ bytes: Data) throws -> [String: Any] {
    guard let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
        throw WorkbenchFailure.message("工作台返回了无效 JSON 对象")
    }
    guard root["ok"] as? Bool == true else {
        let error = root["error"] as? [String: Any]
        throw WorkbenchFailure.message(error?["message"] as? String ?? "工作台请求失败")
    }
    return root
}

public enum WorkbenchDate {
    public static let timeZone = TimeZone(identifier: "Asia/Shanghai")!
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
    public static func key(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    public static func display(_ date: Date, format: String = "MM-dd HH:mm") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
    public static func completeDate(_ value: String) -> Date? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let expression = try! NSRegularExpression(pattern: "^(\\d{4})\\s*(?:[-/.]|年)\\s*(\\d{1,2})\\s*(?:[-/.]|月)\\s*(\\d{1,2})\\s*日?$")
        let range = NSRange(text.startIndex..., in: text)
        guard let match = expression.firstMatch(in: text, range: range) else { return nil }
        let parts = (1...3).compactMap { i -> Int? in
            guard let range = Range(match.range(at: i), in: text) else { return nil }
            return Int(text[range])
        }
        guard parts.count == 3 else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: components) else { return nil }
        let result = calendar.dateComponents([.year, .month, .day], from: date)
        return result.year == parts[0] && result.month == parts[1] && result.day == parts[2] ? date : nil
    }
    public static func days(until date: Date, from now: Date = Date()) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                 to: calendar.startOfDay(for: date)).day ?? 0
    }
    /// A task created for a past day is a backfill; established overdue tasks use today's completion date.
    public static func taskCompletionDate(planned: String, createdAt: Date?, now: Date) -> Date {
        guard let plannedDate = completeDate(planned), let createdAt,
              key(plannedDate) < key(createdAt), key(plannedDate) < key(now) else { return now }
        return calendar.startOfDay(for: plannedDate)
    }
    public static func highlightsTask(due value: String, completed: Bool, within daysAhead: Int,
                                      relativeTo now: Date) -> Bool {
        guard !completed, let date = completeDate(value) else { return false }
        return (0...daysAhead).contains(days(until: date, from: now))
    }
    public static func taskDateLabel(_ value: String, relativeTo now: Date = Date()) -> String {
        guard let date = completeDate(value) else { return value }
        switch days(until: date, from: now) {
        case -2: return "前天"
        case -1: return "昨天"
        case 0: return "今天"
        case 1: return "明天"
        case 2: return "后天"
        default: return value
        }
    }
}

public struct TodayNote: Codable, Equatable {
    public let date: String
    public let content: String
    public init(date: String, content: String) { self.date = date; self.content = content }
    public static func decode(_ bytes: Data, expectedDate: String) throws -> Self {
        let root = try checkedObject(bytes)
        guard let date = root["date"] as? String, date == expectedDate,
              let content = root["content"] as? String else {
            throw WorkbenchFailure.message("今日待办的日期或正文格式不符")
        }
        return Self(date: date, content: content)
    }
}

/// A human-readable block in the existing workbench's Today note. No second goal database.
public struct OutputGoal: Equatable {
    public var recordID: String
    public var title: String
    public var deliverable: String
    public var acceptance: String
    public var due: String
    public var evidence: String
    public var completed: Bool
    public var completedAt: String

    public init(recordID: String = "", title: String = "", deliverable: String = "",
                acceptance: String = "", due: String = "", evidence: String = "",
                completed: Bool = false, completedAt: String = "") {
        self.recordID = recordID; self.title = title; self.deliverable = deliverable
        self.acceptance = acceptance; self.due = due; self.evidence = evidence
        self.completed = completed; self.completedAt = completedAt
    }
    public func validate() throws {
        guard !recordID.isEmpty, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchFailure.message("请选择工作台中的研究")
        }
        guard !deliverable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchFailure.message("请填写本次要形成的具体稿件或图表")
        }
        if !due.isEmpty, WorkbenchDate.completeDate(due) == nil {
            throw WorkbenchFailure.message("期限请使用完整日期，如 2026-11-15")
        }
        if completed && evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw WorkbenchFailure.message("请记录成果文件、链接或正文位置")
        }
        let values = [recordID, title, deliverable, acceptance, due, evidence, completedAt]
        guard !values.contains(where: { $0.contains(GoalDocument.start) || $0.contains(GoalDocument.end) }) else {
            throw WorkbenchFailure.message("目标内容含有便签区段标记，请移除标记")
        }
    }

    public var block: String {
        let fields: [(String, String)] = [
            ("研究ID", recordID), ("研究", title), ("交付物", deliverable),
            ("验收", acceptance), ("期限", due), ("状态", completed ? "已完成" : "进行中"),
            ("成果", evidence), ("完成时间", completedAt)
        ]
        return ([GoalDocument.start] + fields.map { key, value in
            key + "：" + value.replacingOccurrences(of: "\n", with: "\n  ")
        } + [GoalDocument.end]).joined(separator: "\n")
    }
}

public struct GoalDocument {
    public static let start = "【产出便签】"
    public static let end = "【/产出便签】"
    public let content: String
    public let blockRange: Range<String.Index>?
    public let goal: OutputGoal?

    public init(_ content: String) throws {
        self.content = content
        let starts = content.components(separatedBy: Self.start).count - 1
        let ends = content.components(separatedBy: Self.end).count - 1
        if starts == 0 && ends == 0 { blockRange = nil; goal = nil; return }
        guard starts == 1, ends == 1, let left = content.range(of: Self.start),
              let right = content.range(of: Self.end), left.upperBound <= right.lowerBound else {
            throw WorkbenchFailure.message("今日待办的产出便签区段不完整或重复，请在工作台修正")
        }
        blockRange = left.lowerBound..<right.upperBound
        let body = String(content[left.upperBound..<right.lowerBound])
        let known = Set(["研究ID", "研究", "交付物", "验收", "期限", "状态", "成果", "完成时间"])
        var fields: [String: String] = [:]
        var current: String?
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("  "), let current = current {
                fields[current, default: ""] += "\n" + String(line.dropFirst(2))
            } else if let separator = line.firstIndex(of: "：") {
                let key = String(line[..<separator])
                if known.contains(key) {
                    guard fields[key] == nil else { throw WorkbenchFailure.message("产出便签包含重复字段：\(key)") }
                    fields[key] = String(line[line.index(after: separator)...]); current = key
                } else { throw WorkbenchFailure.message("产出便签包含未识别字段：\(key)") }
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                throw WorkbenchFailure.message("便签续行请使用两个空格缩进")
            }
        }
        guard let recordID = fields["研究ID"], !recordID.isEmpty,
              let title = fields["研究"], !title.isEmpty,
              let deliverable = fields["交付物"], !deliverable.isEmpty,
              ["进行中", "已完成"].contains(fields["状态"] ?? "") else {
            throw WorkbenchFailure.message("工作台的产出便签缺少研究、产出内容或有效状态")
        }
        let parsed = OutputGoal(recordID: recordID, title: title, deliverable: deliverable,
            acceptance: fields["验收"] ?? "", due: fields["期限"] ?? "",
            evidence: fields["成果"] ?? "", completed: fields["状态"] == "已完成",
            completedAt: fields["完成时间"] ?? "")
        try parsed.validate()
        goal = parsed
    }
    public var managedBlock: String? { blockRange.map { String(content[$0]) } }
    public var otherNotes: String {
        var text = content
        if let range = blockRange { text.removeSubrange(range) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Preserve unrelated edits; reject changes to the managed block since editing began.
    public static func merge(goal: OutputGoal, baseline: String, latest: String) throws -> String {
        try goal.validate()
        let before = try Self(baseline)
        let current = try Self(latest)
        guard before.managedBlock == current.managedBlock else {
            throw WorkbenchFailure.message("工作台的产出目标已有改动，请刷新并核对再保存")
        }
        if let range = current.blockRange {
            var text = latest
            if let previous = current.goal, previous.completed && !goal.completed {
                let archive = previous.block
                    .replacingOccurrences(of: Self.start, with: "【已完成产出记录】")
                    .replacingOccurrences(of: Self.end, with: "【/已完成产出记录】")
                text.replaceSubrange(range, with: archive + "\n\n" + goal.block)
            } else {
                text.replaceSubrange(range, with: goal.block)
            }
            return text
        }
        return latest + (latest.isEmpty ? "" : (latest.hasSuffix("\n") ? "\n" : "\n\n")) + goal.block
    }
}
