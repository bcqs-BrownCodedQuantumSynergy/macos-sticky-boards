import Foundation
import StickyCore

extension CoreChecks {
    func testSubtaskPersistenceAndLegacyCompatibility() throws {
        let item = TodoItem(id: "parent", title: "Generic task", scheduledDate: "2026-11-18", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                            subtasks: [TodoSubtask(id: "s1", title: "Prepare", completed: true), TodoSubtask(id: "s2", title: "Review")])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        expectEqual(try decoder.decode(TodoItem.self, from: encoder.encode(item)), item)
        var legacy = try JSONSerialization.jsonObject(with: encoder.encode(item)) as! [String: Any]
        legacy.removeValue(forKey: "subtasks")
        expectEqual(try decoder.decode(TodoItem.self, from: JSONSerialization.data(withJSONObject: legacy)).subtasks, [])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TodoFileStore(url: root.appendingPathComponent("todos.json"))
        _ = try store.update { $0.append(item) }
        _ = try store.update { $0[0].title = "Renamed" }
        expectEqual(try store.read()[0].subtasks, item.subtasks)
        let before = try Data(contentsOf: store.url)
        expectThrows(try store.update { $0[0].subtasks.append(item.subtasks[0]) })
        expectEqual(try Data(contentsOf: store.url), before)
        expectThrows(try store.update { $0[0].subtasks[0].title = "  " })
        expectEqual(try Data(contentsOf: store.url), before)
        expect(WorkCalendar.counts(research: [], daily: [item]).isEmpty)
    }

    func testSubtaskParentCompletion() throws {
        let now = WorkbenchDate.completeDate("2026-11-18")!
        var item = TodoItem(id: "parent", title: "Parent", scheduledDate: "2026-11-14",
                            createdAt: WorkbenchDate.completeDate("2026-11-15")!,
                            subtasks: [TodoSubtask(id: "a", title: "One", completed: true), TodoSubtask(id: "b", title: "Two")])
        item.reconcileSubtaskCompletion(now: now)
        expect(!item.completed); expectEqual(item.completedAt, nil)
        item.subtasks[1].completed = true; item.reconcileSubtaskCompletion(now: now)
        expect(item.completed); expectEqual(WorkbenchDate.key(item.completedAt!), "2026-11-14")
        let recorded = item.completedAt
        item.reconcileSubtaskCompletion(now: now.addingTimeInterval(86400))
        expectEqual(item.completedAt, recorded)
        expectEqual(WorkCalendar.counts(research: [], daily: [item])["2026-11-14"]?.daily, 2)
        item.preserveLegacySubtaskDates()
        item.subtasks[0].setCompleted(false, at: now); item.reconcileSubtaskCompletion(now: now)
        expect(!item.completed); expectEqual(item.completedAt, nil)
        expectEqual(WorkCalendar.counts(research: [], daily: [item])["2026-11-14"]?.daily, 1)
        item.subtasks = []; item.completed = true; item.completedAt = now
        item.reconcileSubtaskCompletion(now: now)
        expect(item.completed); expectEqual(item.completedAt, now)

        item.subtasks = [TodoSubtask(id: "a", title: "One"), TodoSubtask(id: "b", title: "Two")]
        item.reconcileSubtaskCompletion(now: now)
        let base = DesktopData(todos: TodoState(items: [item], categories: TodoCategoryRules.defaults))
        var local = base, remote = base
        local.todos.items[0].subtasks[0].completed = true
        remote.todos.items[0].subtasks[1].completed = true
        let merged = DesktopSync.merge(base: base, local: local, remote: remote)
        expectEqual(merged.conflicts, []); expectEqual(merged.local, merged.remote)
        expect(merged.local.todos.items[0].completed)
        local = merged.local; remote = merged.remote
        local.todos.items[0].subtasks[0].completed = false
        let reopened = DesktopSync.merge(base: merged.local, local: local, remote: remote)
        expectEqual(reopened.local, reopened.remote); expect(!reopened.local.todos.items[0].completed)
        expectEqual(reopened.local.todos.items[0].completedAt, nil)
        local = base; remote = base
        for i in local.todos.items[0].subtasks.indices {
            local.todos.items[0].subtasks[i].completed = true
            remote.todos.items[0].subtasks[i].completed = true
        }
        local.todos.items[0].reconcileSubtaskCompletion(now: now)
        remote.todos.items[0].reconcileSubtaskCompletion(now: now.addingTimeInterval(100))
        let together = DesktopSync.merge(base: base, local: local, remote: remote)
        expectEqual(together.conflicts, []); expectEqual(together.local, together.remote)
    }

    func testSubtaskCalendarUsesEachCompletionDay() throws {
        let dayOne = WorkbenchDate.completeDate("2026-11-21")!
        let dayTwo = WorkbenchDate.completeDate("2026-11-22")!
        var parent = TodoItem(id: "parent", title: "Parent", scheduledDate: "2026-11-22", createdAt: dayOne,
                              subtasks: ["a", "b", "c"].map { TodoSubtask(id: $0, title: $0) })
        parent.subtasks[0].setCompleted(true, at: dayOne)
        parent.reconcileSubtaskCompletion(now: dayOne)
        expect(!parent.completed)
        expectEqual(WorkCalendar.counts(research: [], daily: [parent]), ["2026-11-21": WorkDayCounts(daily: 1)])

        let base = DesktopData(todos: TodoState(items: [parent], categories: TodoCategoryRules.defaults))
        var local = base, remote = base
        local.todos.items[0].subtasks[1].setCompleted(true, at: dayTwo)
        remote.todos.items[0].subtasks[2].setCompleted(true, at: dayTwo)
        let merged = DesktopSync.merge(base: base, local: local, remote: remote)
        expectEqual(merged.conflicts, [])
        expectEqual(merged.local, merged.remote)
        parent = merged.local.todos.items[0]
        expect(parent.completed)
        expectEqual(WorkCalendar.counts(research: [], daily: [parent]), [
            "2026-11-21": WorkDayCounts(daily: 1), "2026-11-22": WorkDayCounts(daily: 2)
        ])

        parent.subtasks[0].setCompleted(false, at: dayTwo)
        parent.reconcileSubtaskCompletion(now: dayTwo)
        let boards = TaskBoards(policyDailyIDs: [parent.id])
        expectEqual(WorkCalendar.counts(research: [], daily: [parent], boards: boards), ["2026-11-22": WorkDayCounts(policy: 2)])
        expectEqual(parent.subtasks[0].completedAt, nil)
        parent.subtasks[0].setCompleted(true, at: dayTwo)
        parent.reconcileSubtaskCompletion(now: dayTwo)
        expectEqual(WorkCalendar.counts(research: [], daily: [parent]), ["2026-11-22": WorkDayCounts(daily: 3)])
    }

    func testSubtaskIndependentMergeAndConflicts() throws {
        let a = TodoSubtask(id: "a", title: "One"), b = TodoSubtask(id: "b", title: "Two")
        let item = TodoItem(id: "p", title: "Parent", scheduledDate: "2026-11-18", subtasks: [a, b])
        let base = DesktopData(todos: TodoState(items: [item], categories: TodoCategoryRules.defaults))
        var local = base, remote = base
        local.todos.items[0].subtasks[0].completed = true
        local.todos.items[0].subtasks.append(TodoSubtask(id: "c", title: "Local addition"))
        remote.todos.items[0].subtasks[0].title = "Renamed remotely"
        remote.todos.items[0].subtasks[1].completed = true
        remote.todos.items[0].subtasks.append(TodoSubtask(id: "d", title: "Remote addition"))
        let merged = DesktopSync.merge(base: base, local: local, remote: remote)
        expectEqual(merged.conflicts, [])
        expectEqual(merged.local, merged.remote)
        expectEqual(merged.local.todos.items[0].subtasks.map(\.id), ["a", "b", "c", "d"])
        expect(merged.local.todos.items[0].subtasks[0].completed)
        expectEqual(merged.local.todos.items[0].subtasks[0].title, "Renamed remotely")
        expect(merged.local.todos.items[0].subtasks[1].completed)
        expect(!merged.local.todos.items[0].completed)
        local = base; remote = base
        local.todos.items[0].subtasks.removeFirst()
        remote.todos.items[0].subtasks[0].title = "Edited"
        let conflict = DesktopSync.merge(base: base, local: local, remote: remote)
        expect(!conflict.conflicts.isEmpty)
        expectEqual(conflict.local.todos.items[0].subtasks.map(\.id), ["b"])
        expectEqual(conflict.remote.todos.items[0].subtasks.map(\.id), ["a", "b"])
        local = base; remote = base
        local.todos.items[0].subtasks.removeFirst()
        let deleted = DesktopSync.merge(base: base, local: local, remote: remote)
        expectEqual(deleted.conflicts, [])
        expectEqual(deleted.local.todos.items[0].subtasks.map(\.id), ["b"])
        var crowded = base
        crowded.todos.items[0].subtasks = (0..<999).map { TodoSubtask(id: "n-\($0)", title: "Step \($0)") }
        var crowdedLocal = crowded, crowdedRemote = crowded
        crowdedLocal.todos.items[0].subtasks.append(TodoSubtask(id: "local", title: "Local"))
        crowdedRemote.todos.items[0].subtasks.append(TodoSubtask(id: "remote", title: "Remote"))
        let capped = DesktopSync.merge(base: crowded, local: crowdedLocal, remote: crowdedRemote)
        expect(!capped.conflicts.isEmpty)
        expectEqual(capped.local.todos.items[0].subtasks.count, 1000)
        expectEqual(capped.remote.todos.items[0].subtasks.count, 1000)

    }
}
