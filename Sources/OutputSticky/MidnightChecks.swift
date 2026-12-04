import Foundation
import Combine
import StickyCore

/// Runs the real midnight timer with a logical clock; never changes the system clock.
@MainActor enum MidnightChecks {
    static func run(client: WorkbenchClient) async throws {
        for day in ["2026-11-05", "2026-12-31"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sticky-midnight-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            guard let start = WorkbenchDate.completeDate(day),
                  let midnight = WorkbenchDate.calendar.date(byAdding: .day, value: 1, to: start) else {
                throw WorkbenchFailure.message("午夜检查日期有误")
            }
            let uptime = ProcessInfo.processInfo.systemUptime
            let before = midnight.addingTimeInterval(-0.3)
            let model = AppModel(client: client, supportDirectory: directory, displayClock: {
                before.addingTimeInterval(ProcessInfo.processInfo.systemUptime - uptime)
            })
            let sameInstance = ObjectIdentifier(model)
            let tasks = model.tasks, todos = model.todos
            let nextDay = WorkbenchDate.key(midnight)
            var publications = 0
            let observation = model.$now.dropFirst().sink { _ in publications += 1 }
            model.networkOnline = false
            model.refreshing = true
            guard WorkbenchDate.taskDateLabel(day, relativeTo: model.now) == "今天",
                  WorkbenchDate.taskDateLabel(nextDay, relativeTo: model.now) == "明天" else {
                throw WorkbenchFailure.message("午夜前显示有误")
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            while WorkbenchDate.key(model.now) == day && ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(nanoseconds: 30_000_000)
            }
            guard ObjectIdentifier(model) == sameInstance,
                  WorkbenchDate.key(model.now) == nextDay,
                  WorkbenchDate.taskDateLabel(day, relativeTo: model.now) == "昨天",
                  WorkbenchDate.taskDateLabel(nextDay, relativeTo: model.now) == "今天",
                  publications == 1,
                  model.refreshing && model.networkOnline == false,
                  model.calendarWeeks == DeliveryCalendar.weeks(through: model.now),
                  model.tasks == tasks && model.todos == todos else {
                throw WorkbenchFailure.message("持续运行的午夜日期更新失败：" + day)
            }
            withExtendedLifetime(observation) {}
            print("午夜定时检查通过：\(day) → \(nextDay)，同一实例、离线且同步忙碌，今天→昨天、明天→今天")
        }
    }
}
