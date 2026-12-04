import Foundation

public enum WorkCalendarCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case research = "理论研究工作"
    case policy = "政策研究工作"
    case daily = "事务性工作"
    public var id: String { rawValue }
}

public struct WorkDayCounts: Equatable {
    public var research: Int
    public var daily: Int
    public var policy: Int
    public init(research: Int = 0, daily: Int = 0, policy: Int = 0) {
        self.research = research; self.daily = daily; self.policy = policy
    }
    public subscript(_ category: WorkCalendarCategory) -> Int {
        switch category {
        case .research: return research
        case .policy: return policy
        case .daily: return daily
        }
    }
}

public enum WorkCalendar {
    public static func counts(research: [DeliveryTask], daily: [TodoItem], boards: TaskBoards = TaskBoards()) -> [String: WorkDayCounts] {
        var result: [String: WorkDayCounts] = [:]
        let policyResearch = Set(boards.policyResearchIDs), policyDaily = Set(boards.policyDailyIDs)
        for task in research {
            guard let completedDay = task.completionDay else { continue }
            let plannedDay = WorkbenchDate.completeDate(task.dueDate).map { WorkbenchDate.key($0) }
            let day = min(completedDay, plannedDay ?? completedDay)
            if policyResearch.contains(task.id) { result[day, default: WorkDayCounts()].policy += 1 }
            else { result[day, default: WorkDayCounts()].research += 1 }
        }
        for item in daily {
            let plannedDay = WorkbenchDate.completeDate(item.scheduledDate).map { WorkbenchDate.key($0) }
            func record(_ instant: Date?) {
                guard let instant else { return }
                let completedDay = WorkbenchDate.key(instant)
                let day = min(completedDay, plannedDay ?? completedDay)
                if policyDaily.contains(item.id) { result[day, default: WorkDayCounts()].policy += 1 }
                else { result[day, default: WorkDayCounts()].daily += 1 }
            }
            if item.subtasks.isEmpty {
                if item.completed { record(item.completedAt) }
            } else {
                for child in item.subtasks where child.completed {
                    record(child.completedAt ?? item.completedAt)
                }
            }
        }
        return result
    }

    /// A stable scale for completion counts: more completed items produce a darker color.
    public static func intensity(for count: Int) -> Double {
        count > 0 ? 1 - exp(-Double(count) / 3) : 0
    }
}
