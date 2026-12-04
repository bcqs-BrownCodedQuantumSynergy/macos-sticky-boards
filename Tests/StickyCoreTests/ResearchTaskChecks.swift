import Foundation
import StickyCore

extension CoreChecks {
    func testOfflineResearchPersistsAndCountsActualCompletion() throws {
        try withTodoStore { _, directory in
            let file = ResearchFileStore(url: directory.appendingPathComponent("research.json"))
            let original = task("a", due: "2026-12-01")
            let remote = DeliveryStoreSnapshot(revision: 12, tasks: [original, task("b")])
            _ = try file.initialize(fallback: remote)
            var done = original; done.title = "离线修改"; done.completed = true; done.completedAt = "2026-11-03T17:30:00Z"
            let saved = try file.update { $0.saveLocal(done); $0.saveLocal(task("new", due: "2026-11-05")) }
            expectEqual(saved.remote, remote)
            expectEqual(saved.pending.count, 2)
            expectEqual(try ResearchFileStore(url: file.url).read(), saved)
            expectEqual(DeliveryCalendar.counts(in: saved.visible.tasks), ["2026-11-04": 1])
            let bytes = try Data(contentsOf: file.url)
            expectThrows(try file.update { $0.pending[0].task.title = " " })
            expectEqual(try Data(contentsOf: file.url), bytes)
            try FileManager.default.removeItem(at: file.url)
            expectEqual(try file.initialize(fallback: saved.visible, recovery: saved), saved)
            let broken = Data("{broken".utf8); try broken.write(to: file.url)
            expectThrows(try file.initialize(fallback: remote))
            expectEqual(try Data(contentsOf: file.url), broken)
        }
    }

    func testResearchDeletionWaitsForUnchangedServerTask() {
        let original = task("target")
        var state = ResearchState(remote: DeliveryStoreSnapshot(revision: 1, tasks: [original]))
        state.removeLocal(original)
        expect(state.visible.tasks.isEmpty)
        expectEqual(ResearchTaskMerge.resolve(state.pending[0], remote: original), .delete)
        expectEqual(ResearchTaskMerge.resolve(state.pending[0], remote: nil), .deletionAcknowledged)

        var edited = original
        edited.title = "New remote title"
        state.remote = DeliveryStoreSnapshot(revision: 2, tasks: [edited])
        expectEqual(state.visible.tasks, [edited])
        guard case .conflict = ResearchTaskMerge.resolve(state.pending[0], remote: edited) else {
            expect(false); return
        }
        var revised = edited
        revised.dueDate = "2026-11-30"
        var editing = state
        editing.saveLocal(revised)
        expectEqual(editing.visible.tasks, [revised])
        expectEqual(ResearchTaskMerge.resolve(editing.pending[0], remote: edited), .write(revised))
        state.removeLocal(edited)
        expectEqual(ResearchTaskMerge.resolve(state.pending[0], remote: edited), .delete)
        state.acknowledgeDeletion(state.pending[0], server: DeliveryStoreSnapshot(revision: 3, tasks: []))
        expect(state.pending.isEmpty)
        expect(state.visible.tasks.isEmpty)
    }

    func testResearchThreeWayMergeAndLostResponseRecovery() {
        let base = task("a", due: "2026-11-04")
        var local = base; local.title = "本机新标题"
        var remote = base; remote.dueDate = "2026-11-06"
        let change = ResearchChange(base: base, task: local)
        guard case .write(let merged) = ResearchTaskMerge.resolve(change, remote: remote) else { expect(false); return }
        expectEqual(merged.title, local.title); expectEqual(merged.dueDate, remote.dueDate)
        remote.title = "远端新标题"
        guard case .conflict = ResearchTaskMerge.resolve(change, remote: remote) else { expect(false); return }
        expectEqual(ResearchTaskMerge.resolve(ResearchChange(base: nil, task: local), remote: nil), .write(local))
        expectEqual(ResearchTaskMerge.resolve(ResearchChange(base: nil, task: local), remote: local), .acknowledged(local))
        expectEqual(ResearchTaskMerge.resolve(change, remote: local), .acknowledged(local))
        guard case .conflict = ResearchTaskMerge.resolve(change, remote: nil) else { expect(false); return }
        var zoned = task("done", completed: true, at: "2026-11-04T01:30:00+08:00")
        let utc = task("done", completed: true, at: "2026-11-03T17:30:00Z")
        expect(ResearchTaskMerge.sameContent(zoned, utc))
        zoned.updatedAt = "server-generated"; expect(ResearchTaskMerge.sameContent(zoned, utc))
    }

    func testResearchEditsDuringSyncAndRevertAreRetained() {
        let original = task("a", due: "2026-11-04")
        var sent = original; sent.title = "第一次修改"
        var state = ResearchState(remote: DeliveryStoreSnapshot(revision: 1, tasks: [original]))
        state.saveLocal(sent); let inFlight = state.pending[0]
        var newer = sent; newer.title = "同步期间修改"; state.saveLocal(newer)
        var accepted = sent; accepted.dueDate = "2026-11-08"
        state.acknowledge(inFlight, server: DeliveryStoreSnapshot(revision: 2, tasks: [accepted]))
        expectEqual(state.pending.count, 1)
        expectEqual(state.visible.tasks[0].title, newer.title)
        expectEqual(state.visible.tasks[0].dueDate, accepted.dueDate)
        expectEqual(state.pending[0].base, accepted)
        // Reverting to the old value while the request is in flight must remain a queued edit.
        state = ResearchState(remote: DeliveryStoreSnapshot(revision: 1, tasks: [original]))
        state.saveLocal(sent); let reverting = state.pending[0]
        state.saveLocal(original)
        expectEqual(state.pending.count, 1)
        state.acknowledge(reverting, server: DeliveryStoreSnapshot(revision: 2, tasks: [sent]))
        expectEqual(state.visible.tasks[0].title, original.title)
        expectEqual(state.pending[0].base, sent)
        guard case .write = ResearchTaskMerge.resolve(state.pending[0], remote: sent) else { expect(false); return }
    }
}
