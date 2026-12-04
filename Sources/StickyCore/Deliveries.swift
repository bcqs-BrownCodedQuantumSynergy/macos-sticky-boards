import Foundation

public struct DeliveryTask: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var projectID: String
    public var projectType: String
    public var projectName: String
    public var dueDate: String
    public var completed: Bool
    public var completedAt: String?
    public var createdAt: String
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, title, completed
        case projectID = "project_id", projectType = "project_type", projectName = "project_name"
        case dueDate = "due_date", completedAt = "completed_at"
        case createdAt = "created_at", updatedAt = "updated_at"
    }

    public init(id: String, title: String, projectID: String, projectType: String,
                projectName: String, dueDate: String, completed: Bool = false,
                completedAt: String? = nil, createdAt: String = "", updatedAt: String = "") {
        self.id = id; self.title = title; self.projectID = projectID; self.projectType = projectType
        self.projectName = projectName; self.dueDate = dueDate; self.completed = completed
        self.completedAt = completedAt; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    public var projectKey: String { projectType + "/" + projectID }
    public var completionDay: String? {
        guard completed, let value = completedAt, let instant = DeliveryCalendar.parseCompletion(value) else { return nil }
        return WorkbenchDate.key(instant)
    }
}

public struct DeliveryStoreSnapshot: Codable, Equatable {
    public var revision: Int
    public var tasks: [DeliveryTask]
    public init(revision: Int, tasks: [DeliveryTask]) { self.revision = revision; self.tasks = tasks }

    public static func decode(_ bytes: Data) throws -> Self {
        _ = try checkedObject(bytes)
        let result = try JSONDecoder().decode(Self.self, from: bytes)
        guard result.revision >= 0, Set(result.tasks.map(\.id)).count == result.tasks.count else {
            throw WorkbenchFailure.message("工作台产出任务的版本或任务ID格式不符")
        }
        for task in result.tasks {
            guard !task.id.isEmpty, !RichTaskText.plainText(task.title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !task.projectID.isEmpty, ["projects", "papers", "events", "reviews"].contains(task.projectType),
                  task.dueDate.isEmpty || WorkbenchDate.completeDate(task.dueDate) != nil else {
                throw WorkbenchFailure.message("工作台产出任务缺少任务、所属项目或有效日期")
            }
            if let stamp = task.completedAt {
                guard task.completed, DeliveryCalendar.parseCompletion(stamp) != nil else {
                    throw WorkbenchFailure.message("工作台产出任务的完成时间格式不符")
                }
            }
        }
        return result
    }

    /// Unfinished work stays visible across calendar days. No daily carry operation.
    public var sortedTasks: [DeliveryTask] {
        tasks.sorted { left, right in
            if left.completed != right.completed { return !left.completed }
            if left.completed {
                let a = left.completedAt ?? "", b = right.completedAt ?? ""
                if a != b { return a > b }
            } else if left.dueDate != right.dueDate {
                if left.dueDate.isEmpty { return false }
                if right.dueDate.isEmpty { return true }
                return left.dueDate < right.dueDate
            }
            if left.createdAt != right.createdAt { return left.createdAt < right.createdAt }
            return left.id < right.id
        }
    }
}

public enum DeliveryCalendar {
    public static func parseCompletion(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }
        // v1 records used local Beijing time without a UTC offset.
        let legacy = DateFormatter()
        legacy.locale = Locale(identifier: "en_US_POSIX")
        legacy.calendar = WorkbenchDate.calendar; legacy.timeZone = WorkbenchDate.timeZone
        legacy.dateFormat = "yyyy-MM-dd HH:mm"; legacy.isLenient = false
        return legacy.date(from: text)
    }

    public static func counts(in tasks: [DeliveryTask]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for task in tasks {
            if let date = task.completionDay { counts[date, default: 0] += 1 }
        }
        return counts
    }

    /// 53 Sunday-to-Saturday columns, ending in the current week.
    public static func weeks(through date: Date = Date()) -> [[String]] {
        let calendar = WorkbenchDate.calendar
        let day = calendar.startOfDay(for: date)
        let offset = calendar.component(.weekday, from: day) - 1
        let thisSunday = calendar.date(byAdding: .day, value: -offset, to: day)!
        let firstSunday = calendar.date(byAdding: .day, value: -52 * 7, to: thisSunday)!
        return (0..<53).map { week in
            (0..<7).map { weekday in
                WorkbenchDate.key(calendar.date(byAdding: .day, value: week * 7 + weekday, to: firstSunday)!)
            }
        }
    }
}
