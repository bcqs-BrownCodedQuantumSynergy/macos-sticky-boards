import Foundation
import StickyCore

// A headless child process used to verify ownership across concurrent launches.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--instance-lock-holder" {
    do {
        if let ownership = try InstanceLock.acquire(at: URL(fileURLWithPath: CommandLine.arguments[2])) {
            print("OWNED"); fflush(stdout)
            withExtendedLifetime(ownership) { RunLoop.current.run() }
        } else { print("BUSY") }
        exit(0)
    } catch { fputs("\(error)\n", stderr); exit(1) }
}

// Runs with macOS Command Line Tools; no full Xcode or third-party packages.
var failures = [String]()
func expect(_ value: Bool, file: String = #fileID, line: Int = #line) {
    if !value { failures.append("\(file):\(line): 条件未通过") }
}
func expectEqual<T: Equatable>(_ actual: @autoclosure () throws -> T, _ expected: @autoclosure () throws -> T,
                              file: String = #fileID, line: Int = #line) {
    do { let a = try actual(); let b = try expected(); if a != b { failures.append("\(file):\(line): 值不一致：\(a) / \(b)") } }
    catch { failures.append("\(file):\(line): \(error)") }
}
func expectThrows<T>(_ operation: @autoclosure () throws -> T, file: String = #fileID, line: Int = #line) {
    do { _ = try operation(); failures.append("\(file):\(line): 应拒绝此输入") } catch {}
}
func expectNil<T>(_ value: T?, file: String = #fileID, line: Int = #line) { expect(value == nil, file: file, line: line) }


final class CoreChecks {
    func testBackfilledCompletionUsesPlannedDay() {
        let now = ISO8601DateFormatter().date(from: "2026-11-15T08:31:58Z")!
        let created = now.addingTimeInterval(-1)
        let backfilled = WorkbenchDate.taskCompletionDate(planned: "2026-11-14", createdAt: created, now: now)
        expectEqual(WorkbenchDate.key(backfilled), "2026-11-14")
        expectEqual(WorkbenchDate.taskCompletionDate(planned: "2026-11-14", createdAt: WorkbenchDate.completeDate("2026-11-13"), now: now), now)
        expectEqual(WorkbenchDate.taskCompletionDate(planned: "2026-11-15", createdAt: created, now: now), now)
        expectEqual(WorkbenchDate.taskCompletionDate(planned: "2026-11-16", createdAt: created, now: now), now)
        expectEqual(WorkbenchDate.taskCompletionDate(planned: "", createdAt: created, now: now), now)
        expectEqual(WorkbenchDate.taskCompletionDate(planned: "2026-11-14", createdAt: nil, now: now), now)
        let item = TodoItem(title: "Backfilled", scheduledDate: "2026-11-14", completed: true, completedAt: backfilled, createdAt: created)
        expectEqual(WorkCalendar.counts(research: [], daily: [item]), ["2026-11-14": WorkDayCounts(daily: 1)])
    }

    func testCalendarThreeBoardsUseActualCompletionDay() {
        let instant = ISO8601DateFormatter().date(from: "2026-11-03T17:30:00Z")!
        let research = [task("theory", completed: true, at: "2026-11-03T17:30:00Z"),
                        task("report", due: "", completed: true, at: "2026-11-03T17:30:00Z"),
                        task("waiting"), task("legacy", completed: true)]
        let daily = [TodoItem(id: "affair", title: "Affair", scheduledDate: "2027-01-01", completed: true, completedAt: instant),
                     TodoItem(id: "daily-report", title: "Report", scheduledDate: "2027-01-02", completed: true, completedAt: instant)]
        var boards = TaskBoards(policyResearchIDs: ["report", "waiting", "legacy", "missing"], policyDailyIDs: ["daily-report"])
        let values = WorkCalendar.counts(research: research, daily: daily, boards: boards)
        expectEqual(values, ["2026-11-04": WorkDayCounts(research: 1, daily: 1, policy: 2)])
        expectEqual(values["2026-11-04"]?[.policy], 2)
        boards.policyDailyIDs = []
        expectEqual(WorkCalendar.counts(research: research, daily: daily, boards: boards),
                    ["2026-11-04": WorkDayCounts(research: 1, daily: 2, policy: 1)])
        boards.policyResearchIDs = []
        expectEqual(WorkCalendar.counts(research: research, daily: daily, boards: boards),
                    WorkCalendar.counts(research: research, daily: daily))
    }

    func testBoardPlacementCompatibilityAndMerge() throws {
        let old = DesktopData(todos: TodoState(items: [], categories: TodoCategoryRules.defaults))
        let decoded = try JSONDecoder().decode(DesktopData.self, from: JSONEncoder().encode(old))
        expectNil(decoded.boards)
        var a = old, b = old
        a.boards = TaskBoards(policyResearchIDs: ["r1"], policyDailyIDs: ["d1"])
        b.boards = TaskBoards(policyResearchIDs: ["r2"])
        let merged = DesktopSync.merge(base: old, local: a, remote: b)
        expect(merged.conflicts.isEmpty)
        expectEqual(merged.local.boards?.policyResearchIDs, ["r1", "r2"])
        expectEqual(merged.local.boards?.policyDailyIDs, ["d1"])
        a.boards?.policyDailyProjects = ["d1": "papers/a"]
        b.boards?.policyDailyProjects = ["d2": "projects/b"]
        let associations = DesktopSync.merge(base: old, local: a, remote: b)
        expect(associations.conflicts.isEmpty)
        expectEqual(associations.local.boards?.policyDailyProjects, ["d1":"papers/a", "d2":"projects/b"])
        a.boards?.policyProjects = ["pa":"Same Policy Project"]
        b.boards?.policyProjects = ["pb":"same policy project"]
        a.boards?.policyResearchProjects = ["r1":"pa"]
        b.boards?.policyResearchProjects = ["r2":"pb"]
        let sameName = DesktopSync.merge(base: old, local: a, remote: b)
        expect(sameName.conflicts.isEmpty)
        expectEqual(sameName.local.boards?.policyProjects?.count, 1)
        expectEqual(sameName.local.boards?.policyResearchProjects, ["r1":"pa", "r2":"pa"])
        var removed = merged.local
        removed.boards?.policyDailyIDs = []
        let restored = DesktopSync.merge(base: merged.local, local: removed, remote: merged.remote)
        expectEqual(restored.local.boards?.policyDailyIDs, [])
        expectEqual(restored.local.todos, old.todos)
        expectThrows(try TaskBoards(policyDailyIDs: ["d1", "d1"]).validate())
    }

    func testUpcomingTaskHighlightsAcrossMidnight() {
        let now = ISO8601DateFormatter().date(from: "2026-11-11T15:59:59Z")! // Beijing 23:59:59
        let midnight = now.addingTimeInterval(1)
        for (day, expected) in [("2026-11-10", false), ("2026-11-11", true),
                                ("2026-11-12", true), ("2026-11-13", false)] {
            expectEqual(WorkbenchDate.highlightsTask(due: day, completed: false, within: 1, relativeTo: now), expected)
        }
        expect(WorkbenchDate.highlightsTask(due: "2026-11-25", completed: false, within: 14, relativeTo: now))
        expect(!WorkbenchDate.highlightsTask(due: "2026-11-26", completed: false, within: 14, relativeTo: now))
        expect(!WorkbenchDate.highlightsTask(due: "2026-11-11", completed: true, within: 14, relativeTo: now))
        expect(!WorkbenchDate.highlightsTask(due: "", completed: false, within: 1, relativeTo: now))
        expect(!WorkbenchDate.highlightsTask(due: "2026-02-30", completed: false, within: 14, relativeTo: now))
        expect(!WorkbenchDate.highlightsTask(due: "2026-11-11", completed: false, within: 1, relativeTo: midnight))
        expect(WorkbenchDate.highlightsTask(due: "2026-11-13", completed: false, within: 1, relativeTo: midnight))
        expect(WorkbenchDate.highlightsTask(due: "2026-11-26", completed: false, within: 14, relativeTo: midnight))
    }

    func testFinishedStatesAcrossRecordFields() {
        for field in ["状态", "进度", "工作进度"] {
            for status in ["已完成", "已有结果", "已接收", "已见刊", "结果已反馈", "已结题", " Done "] {
                expect(ResearchRecord(id: "done", fields: [field: status]).isFinished)
            }
        }
        for status in ["未完成", "未接收", "进行中", "材料准备中", "已提交", "返修中", "已拒稿", "结题中"] {
            expect(!ResearchRecord(id: "active", fields: ["状态": status]).isFinished)
        }
        expect(ResearchRecord(id: "result", fields: ["状态": "进行中", "工作进度": "结果已反馈"]).isFinished)
    }

    func testCalendarThreeWayDatesPreserveConcurrentChanges() {
        let link = CalendarSyncLink(eventID: "event", externalID: "uid", localDay: "2026-11-04", remoteDay: "2026-11-04")
        expectEqual(CalendarDateSync.decide(local: "2026-11-04", remote: nil, link: nil), .create)
        expectEqual(CalendarDateSync.decide(local: "2026-11-04", remote: nil, link: link), .missing)
        expectEqual(CalendarDateSync.decide(local: "2026-11-04", remote: "2026-11-04", link: link), .unchanged)
        expectEqual(CalendarDateSync.decide(local: "2026-11-06", remote: "2026-11-04", link: link), .push)
        expectEqual(CalendarDateSync.decide(local: "2026-11-04", remote: "2026-11-06", link: link), .pull("2026-11-06"))
        expectEqual(CalendarDateSync.decide(local: "2026-11-05", remote: "2026-11-06", link: link), .conflict)
        expectEqual(CalendarDateSync.decide(local: "2026-11-06", remote: "2026-11-06", link: link), .unchanged)
        // A moved Google event retains an independent local task completion state.
        let completed = CalendarSyncTask(kind: .daily, id: "daily1", title: "报销", day: "2026-11-04", completed: true)
        expectEqual(CalendarDateSync.decide(local: completed.day, remote: "2027-01-01", link: link), .pull("2027-01-01"))
        expect(completed.completed)
    }

    func testCalendarManagedNotesPreserveUserNotesAndStableIdentity() {
        var task = CalendarSyncTask(kind: .research, id: "legacy-123", title: "完成评述", day: "2026-11-04", detail: "所属项目：研究")
        let notes = task.notes(preserving: "会议补充\n保持原文")
        expectEqual(CalendarSyncTask.managedKey(in: notes), "research/legacy-123")
        expectEqual(CalendarSyncTask.sourceDay(in: notes), "2026-11-04")
        task.day = "2027-01-01"; task.completed = true
        let revised = task.notes(preserving: notes + "\n用户补记")
        expect(revised.hasPrefix("会议补充\n保持原文\n\n"))
        expect(revised.hasSuffix("\n用户补记"))
        expectEqual(revised.components(separatedBy: task.marker).count, 2)
        expectEqual(CalendarSyncTask.sourceDay(in: revised), "2027-01-01")
        expectEqual(task.eventTitle, "✓ 完成评述")
        expectNil(CalendarSyncTask.managedKey(in: "手工创建的日程"))
        expectNil(CalendarSyncTask.managedKey(in: "[work-sticky:v1:other/123]"))
        expectNil(CalendarSyncTask.managedKey(in: "[work-sticky:v1:daily/../123]"))
        for id in ["task:1", "中文任务", "space and/slash", "percent%value", "a]b\nc"] {
            let item = CalendarSyncTask(kind: .daily, id: id, title: "合法ID", day: "2026-11-04")
            expectEqual(CalendarSyncTask.managedKey(in: item.noteBlock), item.key)
            expectEqual(item.notes(preserving: item.noteBlock), item.noteBlock)
        }
    }

    func testCalendarEventTimesAndWireFormat() throws {
        let account = "calendar@example.com"
        let event = SharedCalendarEvent(id: "uid/instance", summary: "全天", calendarName: account,
            startTime: SharedEventTime(date: "2026-11-04"), endTime: SharedEventTime(date: "2026-11-05"))
        expectEqual(event.timeLabel, "全天")
        expectEqual(event.day, "2026-11-04")
        expectEqual(event.endDate!.timeIntervalSince(event.startDate!), 86400)
        let begin = event.startDate!
        expectEqual(SharedEventTime.allDayEnd(start: begin, end: begin.addingTimeInterval(86399)), "2026-11-05")
        expectEqual(SharedEventTime.allDayEnd(start: begin, end: begin.addingTimeInterval(86400)), "2026-11-05")
        expectEqual(SharedEventTime.allDayEnd(start: begin, end: begin.addingTimeInterval(3 * 86400 - 1)), "2026-11-07")
        expectEqual(SharedEventTime.allDayEnd(start: begin, end: begin.addingTimeInterval(2 * 86400)), "2026-11-06")
        let bytes = try JSONEncoder().encode(event)
        let decoded = try JSONDecoder().decode(SharedCalendarEvent.self, from: bytes)
        expectEqual(decoded, event)
        let object = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        expectEqual((object["start_time"] as? [String: String])?["date"], "2026-11-04")
        let night = ISO8601DateFormatter().date(from: "2026-11-04T16:30:00Z")!
        let timed = SharedCalendarEvent(id: "timed", summary: "餐会", calendarName: account,
            startTime: SharedEventTime(timestamp: String(night.timeIntervalSince1970)),
            endTime: SharedEventTime(timestamp: String(night.addingTimeInterval(3600).timeIntervalSince1970)))
        expectEqual(timed.day, "2026-11-05")
        expectEqual(timed.timeLabel, "00:30–01:30")
        expectNil(SharedEventTime(timestamp: "nan").value)
    }

    func testCalendarLinkPersistenceAndWrongAccountProtection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("links.json")
        var state = CalendarLinkStore(account: "owner@example.com")
        state.calendarID = "calendar"; state.sourceID = "source"
        state.links["daily/abc"] = CalendarSyncLink(eventID: "event", externalID: "external", localDay: "2026-11-04", remoteDay: "2026-11-04")
        try state.save(at: url)
        let restored = try CalendarLinkStore.read(at: url, expectedAccount: "owner@example.com")
        expectEqual(restored.links, state.links)
        expectEqual(restored.calendarID, "calendar")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber
        expectEqual(permissions.intValue & 0o777, 0o600)
        state.account = "different@example.com"; try state.save(at: url)
        let original = try Data(contentsOf: url)
        expectThrows(try CalendarLinkStore.read(at: url, expectedAccount: "owner@example.com"))
        expectEqual(try Data(contentsOf: url), original)
    }

    func testLLMConfigValidationAndTaskExtractionParsing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // HTTPS allowed, loopback HTTP allowed, remote plaintext HTTP rejected
        expectEqual(try LLMSettings(provider: .deepseek).validatedEndpoint().scheme, "https")
        expectEqual(try LLMSettings(provider: .ollama).validatedEndpoint().host, "127.0.0.1")
        expectThrows(try LLMSettings(provider: .custom, endpointURL: "http://api.example.com/v1/chat/completions", model: "m").validatedEndpoint())
        expectThrows(try LLMSettings(provider: .custom, endpointURL: "https://api.example.com/v1/chat/completions", model: "  ").validatedModel())

        let configURL = dir.appendingPathComponent("llm-config.json")
        let store = LLMSettingsStore(url: configURL)
        let savedCfg = LLMSettings(provider: .openai, endpointURL: "https://api.openai.com/v1/chat/completions", model: "gpt-4o-mini", timeoutSeconds: 40)
        try store.save(savedCfg)
        expectEqual(try store.read(), savedCfg)
        let perms = try FileManager.default.attributesOfItem(atPath: configURL.path)[.posixPermissions] as! NSNumber
        expectEqual(perms.intValue & 0o777, 0o600)

        // Prompt includes live custom board titles, reference date, existing projects
        var boards = BoardPreferences.preset(researchTitle: "深度研发", policyTitle: "评审联调", dailyTitle: "运维日常")
        boards.policy.visible = false
        let ctx = LLMExtractionContext(
            rawText: "周二上午10点架构评审，请准备设计文档",
            referenceDate: "2026-12-04",
            referenceWeekday: "星期五",
            boards: boards,
            existingProjects: ["核心架构"],
            existingCategories: ["Work", "Other"]
        )
        let prompts = LLMTaskExtractor.buildPrompts(context: ctx)
        expect(prompts.user.contains("深度研发"))
        expect(prompts.user.contains("2026-12-04"))
        expect(prompts.user.contains("核心架构"))

        // OpenAI envelope + markdown code fence + hidden board snapping + prep dedup
        let openAIJSON = """
        {"choices":[{"message":{"content":"```json\\n{\\"summary\\":\\"架构评审通知\\",\\"items\\":[{\\"title\\":\\"上午 10:00 架构评审会\\",\\"date\\":\\"2026-12-08\\",\\"time_hint\\":\\"10:00\\",\\"board\\":\\"policy\\",\\"suggested_topic\\":\\"核心架构\\",\\"topic_reason\\":\\"匹配既有项目\\",\\"prep_steps\\":[\\"准备设计文档\\",\\"准备设计文档\\",\\"导出接口列表\\"]},{\\"title\\":\\"补充测试环境账号\\",\\"date\\":\\"invalid-date\\",\\"board\\":\\"daily\\",\\"suggested_topic\\":\\"Work\\",\\"prep_steps\\":[]}]}\\n```"}}]}
        """
        let openAIText = try LLMTaskExtractor.extractMessageText(from: Data(openAIJSON.utf8), anthropic: false)
        let parsed = try LLMTaskExtractor.parseExtraction(from: openAIText, context: ctx)
        expectEqual(parsed.summary, "架构评审通知")
        expectEqual(parsed.items.count, 2)
        expectEqual(parsed.items[0].date, "2026-12-08")
        // Policy board was hidden, so it snaps to a visible board
        expect(boards.isVisible(parsed.items[0].board))
        expectEqual(parsed.items[0].prepSteps.map(\.title), ["准备设计文档", "导出接口列表"])
        expectEqual(parsed.items[1].date, "2026-12-04")

        // Anthropic native envelope
        let anthropicJSON = """
        {"content":[{"type":"text","text":"{\\"summary\\":\\"Email\\",\\"items\\":[{\\"title\\":\\"Submit slides\\",\\"date\\":\\"2026-12-09\\",\\"board\\":\\"research\\",\\"suggested_topic\\":\\"核心架构\\",\\"prep_steps\\":[\\"Export PDF\\"]}]}"}]}
        """
        let anthropicText = try LLMTaskExtractor.extractMessageText(from: Data(anthropicJSON.utf8), anthropic: true)
        let parsedAnthropic = try LLMTaskExtractor.parseExtraction(from: anthropicText, context: ctx)
        expectEqual(parsedAnthropic.items.first?.title, "Submit slides")
        expectEqual(parsedAnthropic.items.first?.board, .research)
    }

    func testBoardTemplatesCatalogAndShareableJSON() throws {
        let catalog = BoardTemplateCatalog.all
        expect(catalog.count >= 7)
        expectEqual(Set(catalog.map(\.id)).count, catalog.count)
        let defaults = BoardPreferences.preset(researchTitle: "Deep Work", policyTitle: "Focus Projects", dailyTitle: "Everyday")
        for template in catalog {
            for chinese in [true, false] {
                let boards = template.boards(chinese: chinese)
                expectEqual(boards.visibleSlots.count, 3)
                for slot in WorkCalendarCategory.allCases {
                    let title = boards.title(for: slot)
                    expect(!title.isEmpty && title.count <= 20)
                }
                let shareable = ShareableBoardTemplate(
                    id: template.id,
                    name: template.name(chinese: chinese),
                    summary: template.summary(chinese: chinese),
                    boards: boards,
                    starterProjects: template.starterProjects(chinese: chinese)
                )
                let encoded = try shareable.encodePretty()
                let decoded = try ShareableBoardTemplate.decode(from: encoded, fallback: defaults)
                expectEqual(decoded, shareable)
            }
        }
        // Raw boards-config.json import also works
        let bareData = try JSONEncoder().encode(BoardTemplateCatalog.template(id: "engineer")!.boardsZH)
        let bareImported = try ShareableBoardTemplate.decode(from: bareData, fallback: defaults)
        expectEqual(bareImported.boards.title(for: .research), "深度研发")
        expectEqual(bareImported.boards.color(for: .research), .teal)
    }

    func testBoardPreferencesAndOptionalSettingsPersistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let defaults = BoardPreferences.preset(researchTitle: "深度工作", policyTitle: "重点推进", dailyTitle: "日常事务")
        let boardStore = BoardPreferencesStore(url: directory.appendingPathComponent("boards-config.json"))
        expectEqual(try boardStore.read(defaults: defaults), defaults)

        var custom = defaults
        custom.research = BoardSlotConfig(title: "  论文写作  ", color: .amber, visible: true)
        custom.policy = BoardSlotConfig(title: "合作项目", color: .teal, visible: false)
        custom.daily = BoardSlotConfig(title: "", color: .coral, visible: false)
        try boardStore.save(custom, defaults: defaults)
        let loadedBoards = try boardStore.read(defaults: defaults)
        expectEqual(loadedBoards.title(for: .research), "论文写作")
        expectEqual(loadedBoards.color(for: .research), .amber)
        expectEqual(loadedBoards.isVisible(.policy), false)
        expectEqual(loadedBoards.title(for: .daily), "日常事务")
        expectEqual(loadedBoards.visibleSlots, [.research])

        // All-hidden guard preserves at least one visible board
        var allHidden = loadedBoards
        allHidden.research.visible = false
        allHidden.policy.visible = false
        allHidden.daily.visible = false
        expectEqual(allHidden.normalized(fallback: defaults).visibleSlots, [.daily])

        // Optional calendar settings: off by default, migrates legacy links automatically
        let calSettingsURL = directory.appendingPathComponent("calendar-settings.json")
        let legacyLinksURL = directory.appendingPathComponent("google-calendar-links.json")
        let calStore = CalendarSettingsStore(url: calSettingsURL)
        expectEqual(try calStore.read(legacyLinksURL: legacyLinksURL, defaultEnabled: false).enabled, false)

        var legacyLinks = CalendarLinkStore(account: "legacy@example.com")
        legacyLinks.calendarID = "cal-1"; legacyLinks.sourceID = "src-1"
        try legacyLinks.save(at: legacyLinksURL)
        let migrated = try calStore.read(legacyLinksURL: legacyLinksURL, defaultEnabled: false)
        expectEqual(migrated.enabled, true)
        expectEqual(migrated.calendarID, "cal-1")
        expectEqual(migrated.accountHint, "legacy@example.com")

        var explicitOff = migrated
        explicitOff.enabled = false
        try calStore.save(explicitOff)
        expectEqual(try calStore.read(legacyLinksURL: legacyLinksURL, defaultEnabled: true).enabled, false)

        // Local projects store for server-free mode
        let projectStore = LocalProjectsStore(url: directory.appendingPathComponent("local-projects.json"))
        expectEqual(try projectStore.read(defaultName: "默认项目").first?.name, "默认项目")
        try projectStore.save([LocalProjectItem(id: "p1", name: "开源框架")])
        expectEqual(try projectStore.read(defaultName: "默认项目"), [LocalProjectItem(id: "p1", name: "开源框架")])
    }

    func testMonthGridSundayAlignmentLeapYearAndYearBoundary() {
        let november = MonthGrid.days(containing: WorkbenchDate.completeDate("2026-11-04")!)
        expectEqual(november.count, 42)
        expectEqual(Set(november).count, 42)
        expectEqual(november.first.map { WorkbenchDate.key($0) }, "2026-11-01")
        expectEqual(november.last.map { WorkbenchDate.key($0) }, "2026-12-12")
        let leap = MonthGrid.days(containing: WorkbenchDate.completeDate("2024-02-10")!)
        expectEqual(leap.first.map { WorkbenchDate.key($0) }, "2024-01-28")
        expectEqual(leap.last.map { WorkbenchDate.key($0) }, "2024-03-09")
        expect(leap.contains { WorkbenchDate.key($0) == "2024-02-29" })
        let january = MonthGrid.days(containing: WorkbenchDate.completeDate("2027-01-01")!)
        expectEqual(january.first.map { WorkbenchDate.key($0) }, "2026-12-27")
        expectEqual(january.last.map { WorkbenchDate.key($0) }, "2027-02-06")
        for grid in [november, leap, january] {
            expectEqual(WorkbenchDate.calendar.component(.weekday, from: grid[0]), 1)
            expect(grid.allSatisfy { WorkbenchDate.calendar.component(.hour, from: $0) == 0 })
        }
    }

    func testInstanceLockReleaseAndPersistentFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("gui.lock")
        var ownership = try InstanceLock.acquire(at: url)
        expect(ownership != nil)
        expectNil(try InstanceLock.acquire(at: url))
        withExtendedLifetime(ownership) {}
        ownership = nil
        expect(FileManager.default.fileExists(atPath: url.path))
        let restarted = try InstanceLock.acquire(at: url)
        expect(restarted != nil)
        withExtendedLifetime(restarted) { expectNil(try? InstanceLock.acquire(at: url)) }
    }

    func goal() -> OutputGoal {
        OutputGoal(recordID: "paper-1", title: "测试论文", deliverable: "完成结果部分\n附两张图",
                   acceptance: "论据有来源\n图表有标题", due: "2026-11-15")
    }
    func testRoundTripAndPreserveOtherNotes() throws {
        let source = "既有待办\n\n" + goal().block + "\n\n会议记录"
        expectEqual(try GoalDocument(source).goal, goal())
        var updated = goal(); updated.deliverable = "完成初稿"
        let merged = try GoalDocument.merge(goal: updated, baseline: source,
                                            latest: source + "\n同事补充")
        expect(merged.hasPrefix("既有待办\n\n"))
        expect(merged.hasSuffix("会议记录\n同事补充"))
        expectEqual(try GoalDocument(merged).goal, updated)
    }
    func testConcurrentManagedEditIsRejected() throws {
        let initial = goal().block
        var remote = goal(); remote.deliverable = "另一项目标"
        expectThrows(try GoalDocument.merge(goal: goal(), baseline: initial, latest: remote.block))
        expectThrows(try GoalDocument.merge(goal: goal(), baseline: "", latest: initial))
    }
    func testInvalidBlocksAreNotOverwritten() {
        expectThrows(try GoalDocument("【产出便签】残缺"))
        expectThrows(try GoalDocument(goal().block + "\n" + goal().block))
        expectThrows(try GoalDocument(goal().block.replacingOccurrences(of: "进行中", with: "未知")))
        expectThrows(try GoalDocument(goal().block.replacingOccurrences(of: "研究：", with: "研究ID：")))
    }
    func testCompletionRequiresEvidenceAndArchivesFinishedGoal() throws {
        var completed = goal(); completed.completed = true
        expectThrows(try completed.validate())
        completed.evidence = "/tmp/论文.docx"; completed.completedAt = "2026-11-03 22:00"
        let next = try GoalDocument.merge(goal: goal(), baseline: completed.block, latest: completed.block)
        expect(next.contains("【已完成产出记录】"))
        expect(next.contains("/tmp/论文.docx"))
        expectEqual(try GoalDocument(next).goal, goal())
    }
    func testDateParsingDoesNotInventDeadlines() {
        for text in ["2026-11-15", "2026/11/15", "2026.11.15", "2026年11月15日", "2026 年 11 月 15 日"] {
            expectEqual(WorkbenchDate.completeDate(text).map(WorkbenchDate.key), "2026-11-15")
        }
        for text in ["2027年5月初（待公布）", "2026-02-30", "2026-13-01", "2026-11-15（暂定）", ""] {
            expectNil(WorkbenchDate.completeDate(text))
        }
        let instant = ISO8601DateFormatter().date(from: "2026-11-03T17:00:00Z")!
        expectEqual(WorkbenchDate.key(instant), "2026-11-04")
    }
    func testSourceErrorsAreNotEmptySuccess() throws {
        expectThrows(try WorkbenchSnapshot.decode(Data("{\"ok\":false,\"error\":{\"message\":\"需授权\"}}".utf8)))
        expectThrows(try WorkbenchSnapshot.decode(Data("{\"ok\":true,\"data\":{}}".utf8)))
        let raw = Data("""
        {"ok":true,"data":{"projects":[],"papers":[{"id":"1","fields":{"标题":[{"text":"论文"}],"状态":{"name":"起草中"}}}],"events":[]}}
        """.utf8)
        let source = try WorkbenchSnapshot.decode(raw)
        expectEqual(source.papers.first?.title, "论文")
        expectEqual(source.papers.first?.isDrafting, true)
        expectEqual(source.reviews, [])
        let withReviews = Data("""
        {"ok":true,"data":{"projects":[],"papers":[],"events":[],"reviews":[{"id":"rev-1","fields":{"标题":"审稿稿件","状态":"审稿中"}}]}}
        """.utf8)
        let reviewed = try WorkbenchSnapshot.decode(withReviews)
        expectEqual(reviewed.reviews.first?.title, "审稿稿件")
        expectEqual(reviewed.reviews.first?.status, "审稿中")
        let legacyCache = Data("""
        {"projects":[],"papers":[],"events":[],"fetchedAt":0}
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(WorkbenchSnapshot.self, from: legacyCache)
        expectEqual(decodedLegacy.reviews, [])
        expectThrows(try WorkbenchSnapshot.decode(Data("{\"ok\":true,\"data\":{\"projects\":[],\"papers\":[],\"events\":[],\"reviews\":\"bad\"}}".utf8)))
        expectThrows(try TodayNote.decode(Data("{\"ok\":true,\"date\":\"2026-11-02\",\"content\":\"\"}".utf8), expectedDate: "2026-11-03"))
    }
    func testUpcomingExcludesExpiredAndSubmittedAndUncertainDates() throws {
        let raw = Data("""
        {"ok":true,"data":{"projects":[],"papers":[],"events":[
        {"id":"old","fields":{"状态":"进行中","截止日期":"2026-10-31"}},
        {"id":"future","fields":{"状态":"待跟进","截止日期":"2026-11-15"}},
        {"id":"done","fields":{"状态":"进行中","工作进度":"已提交","截止日期":"2026-11-10"}},
        {"id":"uncertain","fields":{"状态":"待跟进","截止日期":"2027年5月初"}}]}}
        """.utf8)
        let source = try WorkbenchSnapshot.decode(raw)
        expectEqual(source.upcoming(on: WorkbenchDate.completeDate("2026-11-03")!).map(\.id), ["future"])
    }
}

extension CoreChecks {
    func task(_ id: String, due: String = "2026-11-15", completed: Bool = false, at: String? = nil) -> DeliveryTask {
        DeliveryTask(id: id, title: "交付\(id)", projectID: "project-1", projectType: "projects",
                     projectName: "测试项目", dueDate: due, completed: completed, completedAt: at)
    }
    func wire(_ store: DeliveryStoreSnapshot) throws -> Data {
        let bytes = try JSONEncoder().encode(store)
        var object = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        object["ok"] = true
        return try JSONSerialization.data(withJSONObject: object)
    }
    func testMultiTaskContractRejectsDuplicateOrMalformedState() throws {
        let store = DeliveryStoreSnapshot(revision: 2, tasks: [task("a"), task("b")])
        expectEqual(try DeliveryStoreSnapshot.decode(wire(store)), store)
        var event = task("event-task")
        event.projectType = "events"; event.projectID = "event-1"; event.projectName = "会议与期刊征稿"
        var review = task("review-task")
        review.projectType = "reviews"; review.projectID = "review-1"; review.projectName = "测试审稿稿件"
        let linked = DeliveryStoreSnapshot(revision: 3, tasks: store.tasks + [event, review])
        expectEqual(try DeliveryStoreSnapshot.decode(wire(linked)), linked)
        expectEqual(event.projectKey, "events/event-1")
        expectEqual(review.projectKey, "reviews/review-1")
        var unsupported = event; unsupported.projectType = "unknown"
        expectThrows(try DeliveryStoreSnapshot.decode(wire(.init(revision: 3, tasks: [unsupported]))))
        expectThrows(try DeliveryStoreSnapshot.decode(wire(.init(revision: 2, tasks: [task("a"), task("a")]))))
        expectThrows(try DeliveryStoreSnapshot.decode(wire(.init(revision: -1, tasks: []))))
        expectThrows(try DeliveryStoreSnapshot.decode(wire(.init(revision: 1, tasks: [task("x", completed: true, at: "未知日期")]))))
        expectThrows(try DeliveryStoreSnapshot.decode(Data("{\"ok\":false,\"error\":{\"message\":\"冲突\"}}".utf8)))
    }
    func testUnfinishedTasksPersistAcrossDays() {
        let store = DeliveryStoreSnapshot(revision: 1, tasks: [
            task("done", completed: true, at: "2026-11-03T20:00:00+08:00"),
            task("future", due: "2026-11-20"), task("past", due: "2026-11-01")
        ])
        expectEqual(store.sortedTasks.map(\.id), ["past", "future", "done"])
        expectEqual(store.sortedTasks.count, 3)
    }
    func testCountsUseActualCompletionNotPlannedDate() {
        let a = task("a", due: "2026-11-15", completed: true, at: "2026-11-03T17:00:00Z")
        let b = task("b", due: "2026-11-02", completed: true, at: "2026-11-04T10:00:00.100+08:00")
        let pending = task("pending", due: "2026-11-04")
        let unknown = task("legacy-done", completed: true)
        let counts = DeliveryCalendar.counts(in: [a, b, pending, unknown])
        expectEqual(counts, ["2026-11-04": 2])
        var rescheduled = a; rescheduled.dueDate = "2027-01-01"
        expectEqual(DeliveryCalendar.counts(in: [rescheduled, b]), counts)
        var reopened = a; reopened.completed = false; reopened.completedAt = nil
        expectEqual(DeliveryCalendar.counts(in: [reopened, b]), ["2026-11-04": 1])
    }
    func testCalendarWeekdaysAndSpan() {
        let date = WorkbenchDate.completeDate("2026-11-04")!
        let weeks = DeliveryCalendar.weeks(through: date)
        expectEqual(weeks.count, 53)
        expect(weeks.allSatisfy { $0.count == 7 })
        expectEqual(Set(weeks.flatMap { $0 }).count, 371)
        expectEqual(weeks.last?[3], "2026-11-04")
        expectEqual(WorkbenchDate.calendar.component(.weekday, from: WorkbenchDate.completeDate(weeks[0][0])!), 1)
    }
}

extension CoreChecks {
    func withTodoStore(_ check: (TodoFileStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try check(TodoFileStore(url: directory.appendingPathComponent("todos.json")), directory)
    }

    func testDailyTodoPersistenceAndIndependentEdits() throws {
        try withTodoStore { store, directory in
            let researchCache = directory.appendingPathComponent("workbench-cache.json")
            let researchBytes = Data("existing-research-cache".utf8)
            try researchBytes.write(to: researchCache)
            expectEqual(try store.read(), [])
            let payment = TodoItem(id: "payment", title: "提交报销\n附发票", category: "Payments", scheduledDate: "2026-11-04")
            let contact = TodoItem(id: "contact", title: "联系合作方", category: "Connections", scheduledDate: "2026-11-05")
            try store.update { $0.append(payment) }
            try store.update { $0.append(contact) }
            let original = try store.read()
            try store.update {
                $0[0].title = "提交本月报销材料"
                $0[0].category = "Finance"
                $0[0].scheduledDate = "2026-11-06"
            }
            let restarted = TodoFileStore(url: store.url)
            let items = try restarted.read()
            expectEqual(items.map(\.id), ["payment", "contact"])
            expectEqual(items[0].title, "提交本月报销材料")
            expectEqual(items[0].category, "Finance")
            expectEqual(items[0].scheduledDate, "2026-11-06")
            expectEqual(items[1], original[1])
            expectEqual(try Data(contentsOf: researchCache), researchBytes)
            let permissions = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? NSNumber
            expectEqual(permissions?.intValue, 0o600)
        }
    }

    func testDailyTodoDatesCategoriesAndBacklog() {
        let instant = ISO8601DateFormatter().date(from: "2026-11-04T10:00:00Z")!
        let overdue = TodoItem(id: "past", title: "报销", category: "Payments", scheduledDate: "2026-11-03")
        let today = TodoItem(id: "today", title: "午餐会", category: "餐会", scheduledDate: "2026-11-04")
        let future = TodoItem(id: "future", title: "联系同事", category: "Connections", scheduledDate: "2026-11-05")
        let done = TodoItem(id: "done", title: "归档发票", category: "Payments", scheduledDate: "2026-11-03",
                            completed: true, completedAt: instant)
        let items = [done, future, today, overdue]
        expectEqual(TodoList.items(items, on: "2026-11-04", scope: .day).map(\.id), ["today"])
        expectEqual(TodoList.overdue(items, before: "2026-11-04").map(\.id), ["past"])
        expectEqual(TodoList.overdue(items, before: "2026-11-05").map(\.id), ["past", "today"])
        expectEqual(TodoList.items(items, on: "2026-11-04", scope: .unfinished).map(\.id), ["past", "today", "future"])
        expectEqual(TodoList.items(items, on: "2026-11-04", scope: .all, category: "Payments").map(\.id), ["past", "done"])
    }

    func testDailyStatusFiltersRespectDateAndCategory() {
        let stamp = ISO8601DateFormatter().date(from: "2026-11-04T10:00:00Z")!
        let pending = TodoItem(id: "pending", title: "联系同事", category: "Connections", scheduledDate: "2026-11-04")
        let done = TodoItem(id: "done", title: "完成报销", category: "Payments", scheduledDate: "2026-11-04",
                            completed: true, completedAt: stamp)
        let previous = TodoItem(id: "previous", title: "往日报销", scheduledDate: "2026-11-03", completed: true, completedAt: stamp)
        let future = TodoItem(id: "future", title: "明日联络", scheduledDate: "2026-11-05")
        let items = [future, done, previous, pending]
        expectEqual(TodoList.items(items, on: "2026-11-04", scope: .day, status: .all).map(\.id), ["pending", "done"])
        expectEqual(TodoList.items(items, on: "2026-11-04", scope: .day, status: .completed).map(\.id), ["done"])
        expectEqual(TodoList.items(items, on: "2026-11-04", scope: .day, status: .unfinished).map(\.id), ["pending"])
        expectEqual(TodoList.items(items, on: "2026-11-04", scope: .day, category: "Connections", status: .completed), [])
        expectEqual(TodoList.items(items, on: "2026-11-05", scope: .day, status: .unfinished).map(\.id), ["future"])
        expectEqual(TaskStatusFilter.allCases.map(\.rawValue), ["全部", "已完成", "未完成"])
    }

    func testDailyDateFilterIsOptionalAndCombinesWithStatus() {
        let stamp = ISO8601DateFormatter().date(from: "2026-11-04T10:00:00Z")!
        let previous = TodoItem(id: "previous", title: "往日事项", category: "Payments", scheduledDate: "2026-11-03")
        let today = TodoItem(id: "today", title: "今日事项", category: "Connections", scheduledDate: "2026-11-04")
        let future = TodoItem(id: "future", title: "明日事项", category: "Connections", scheduledDate: "2026-11-05")
        let done = TodoItem(id: "done", title: "已完成事项", category: "Payments", scheduledDate: "2026-11-02",
                            completed: true, completedAt: stamp)
        let items = [future, done, today, previous]
        expectEqual(TodoList.items(items).map(\.id), ["previous", "today", "future", "done"])
        expectEqual(TodoList.items(items, on: "2026-11-04").map(\.id), ["today"])
        expectEqual(TodoList.items(items, on: "2026-11-05", status: .unfinished).map(\.id), ["future"])
        expectEqual(TodoList.items(items, status: .completed).map(\.id), ["done"])
        expectEqual(TodoList.items(items, category: "Payments", status: .unfinished).map(\.id), ["previous"])
        expectEqual(TodoList.items(items, on: "2026-11-04", category: "Payments"), [])
        expectEqual(TodoList.items(items, on: nil).map(\.id), ["previous", "today", "future", "done"])
    }

    func testDailyTodoCompletionDeletionAndRestore() throws {
        try withTodoStore { store, _ in
            try store.update {
                $0.append(TodoItem(id: "a", title: "报销", scheduledDate: "2026-11-04"))
                $0.append(TodoItem(id: "b", title: "餐会", scheduledDate: "2026-11-04"))
            }
            try store.update { $0[0].completed = true; $0[0].completedAt = Date() }
            expect(try store.read()[0].completed)
            let completed = try store.read()[0]
            try store.update { $0.removeAll { $0.id == "a" } }
            expectEqual(try store.read().map(\.id), ["b"])
            try store.update { $0.append(completed) }
            expectEqual(try store.read().first(where: { $0.id == "a" }), completed)
            try store.update {
                let index = $0.firstIndex(where: { $0.id == "a" })!
                $0[index].completed = false; $0[index].completedAt = nil
            }
            expectEqual(try store.read().filter(\.completed).count, 0)
        }
    }

    func testDailyTodoInvalidFileIsPreserved() throws {
        try withTodoStore { store, _ in
            let broken = Data("{broken".utf8)
            try broken.write(to: store.url)
            expectThrows(try store.update { $0.append(TodoItem(title: "新待办", scheduledDate: "2026-11-04")) })
            expectEqual(try Data(contentsOf: store.url), broken)
            try FileManager.default.removeItem(at: store.url)
            try store.update { $0.append(TodoItem(id: "a", title: "有效待办", scheduledDate: "2026-11-04")) }
            let valid = try Data(contentsOf: store.url)
            expectThrows(try store.update { $0.append($0[0]) })
            expectThrows(try store.update { $0[0].scheduledDate = "2026-02-30" })
            expectThrows(try store.update { $0[0].title = "  " })
            expectEqual(try Data(contentsOf: store.url), valid)
        }
    }

    func testLegacyCategoryMigrationPreservesTasksAndHistory() throws {
        struct LegacyDocument: Encodable { let version = 1; let items: [TodoItem] }
        try withTodoStore { store, _ in
            let stamp = ISO8601DateFormatter().date(from: "2026-11-04T10:00:00Z")!
            let originals = ["餐会", "其他", "财务事务", "行政事务", "Category 1"].enumerated().map { index, category in
                TodoItem(id: "legacy-\(index)", title: "原事项\(index)", category: category,
                         scheduledDate: "2026-11-05", completed: index == 0,
                         completedAt: index == 0 ? stamp : nil, createdAt: stamp)
            }
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            let oldBytes = try encoder.encode(LegacyDocument(items: originals))
            try oldBytes.write(to: store.url)
            let preview = try store.readState()
            expectEqual(try Data(contentsOf: store.url), oldBytes)
            let migrated = try store.migrateCategories()
            expectEqual(migrated, preview)
            expectEqual(migrated.items.map(\.category), ["Meals", "Tasks", "Category 2", "Category 3", "Category 1"])
            for (var expected, actual) in zip(originals, migrated.items) {
                expected.category = actual.category; expectEqual(actual, expected)
            }
            expectEqual(migrated.categories.first { $0.name == "Category 2" }?.legacyName, "财务事务")
            expectEqual(migrated.categories.first { $0.name == "Category 2" }?.colorKey, "财务事务")
            expectEqual(WorkCalendar.counts(research: [], daily: migrated.items), WorkCalendar.counts(research: [], daily: originals))
            expect(migrated.categories.allSatisfy { (try? TodoCategoryRules.validatedName($0.name)) != nil })
            expectEqual(try TodoFileStore(url: store.url).migrateCategories(), migrated)
        }
    }

    func testCategoryCatalogPersistsUnusedAndRenamedDefaults() throws {
        try withTodoStore { store, _ in
            let baseline = try store.readState().categories
            let unused = TodoCategory(name: "Administration")
            var updated = baseline + [unused]
            let paymentIndex = updated.firstIndex { $0.name == "Payments" }!
            updated[paymentIndex].name = "Finance"
            updated[paymentIndex].colorKey = "should-not-change"
            updated.removeAll { $0.name == "Meals" }
            let reusedName = TodoCategory(name: "Payments")
            updated.append(reusedName)
            let saved = try store.updateCategories(baseline: baseline, updated: updated, replacements: [:])
            expectEqual(saved.categories.first { $0.name == "Finance" }?.id, "default-payments")
            expectEqual(saved.categories.first { $0.name == "Finance" }?.colorKey, "Payments")
            expect(saved.categories.contains(unused))
            expectEqual(saved.categories.last, reusedName)
            expect(saved.categories.first { $0.name == "Finance" }?.colorKey != reusedName.colorKey)
            expect(!saved.categories.contains { $0.name == "Meals" })
            expectEqual(try TodoFileStore(url: store.url).migrateCategories(), saved)
            try store.update { $0.append(TodoItem(id: "custom", title: "事项", category: "Meetings", scheduledDate: "2026-11-06")) }
            let next = try store.readState()
            expect(next.categories.contains { $0.name == "Administration" })
            expect(next.categories.contains { $0.name == "Meetings" })
            expect(!next.categories.contains { $0.name == "Meals" })
        }
    }

    func testCategoryRenameAndRemovalPreserveTaskFieldsAndConcurrentEdits() throws {
        try withTodoStore { store, _ in
            let stamp = ISO8601DateFormatter().date(from: "2026-11-04T10:00:00Z")!
            try store.update {
                $0.append(TodoItem(id: "done", title: "已完成事项", category: "Payments", scheduledDate: "2026-11-05",
                                   completed: true, completedAt: stamp, createdAt: stamp))
            }
            let baseline = try store.readState().categories
            // A task arriving while the manager is open is read afresh at save time.
            try store.update { $0.append(TodoItem(id: "new", title: "新事项", category: "Connections", scheduledDate: "2026-11-07", createdAt: stamp)) }
            let originals = try store.read()
            var updated = baseline
            updated[0].name = "Finance"
            updated.removeAll { $0.id == "default-connections" }
            let renamed = try store.updateCategories(baseline: baseline, updated: updated,
                replacements: ["default-connections": "default-payments"])
            for (var expected, actual) in zip(originals, renamed.items) {
                expected.category = "Finance"; expectEqual(actual, expected)
            }
            let finalCategories = renamed.categories.filter { $0.id != "default-payments" && $0.id != "default-meals" }
            let merged = try store.updateCategories(baseline: renamed.categories, updated: finalCategories,
                replacements: ["default-payments": "default-meals", "default-meals": "default-tasks"])
            for (var expected, actual) in zip(originals, merged.items) {
                expected.category = "Tasks"; expectEqual(actual, expected)
            }
            expectEqual(WorkCalendar.counts(research: [], daily: merged.items), WorkCalendar.counts(research: [], daily: originals))
        }
    }

    func testInvalidCategoryChangesAreAtomicAndRejectStaleCatalog() throws {
        try withTodoStore { store, _ in
            try store.update { $0.append(TodoItem(id: "a", title: "事项", category: "Payments", scheduledDate: "2026-11-04")) }
            let baseline = try store.readState().categories
            let bytes = try Data(contentsOf: store.url)
            let deleted = baseline.filter { $0.id != "default-payments" }
            expectThrows(try store.updateCategories(baseline: baseline, updated: deleted, replacements: [:]))
            expectThrows(try store.updateCategories(baseline: baseline, updated: deleted,
                replacements: ["default-payments": "missing", "missing": "default-payments"]))
            expectThrows(try store.updateCategories(baseline: baseline, updated: [], replacements: [:]))
            expectThrows(try store.updateCategories(baseline: baseline, updated: baseline + [TodoCategory(name: "payments")], replacements: [:]))
            expectThrows(try store.updateCategories(baseline: baseline, updated: baseline + [TodoCategory(name: "中文")], replacements: [:]))
            expectThrows(try store.updateCategories(baseline: baseline, updated: baseline + [baseline[0]], replacements: [:]))
            expectEqual(try Data(contentsOf: store.url), bytes)
            expectThrows(try TodoCategoryRules.validatedName("  "))
            expectThrows(try TodoCategoryRules.validatedName("---"))
            expectThrows(try TodoCategoryRules.validatedName(String(repeating: "a", count: 81)))
            expectEqual(try TodoCategoryRules.validatedName("  Research & Admin  "), "Research & Admin")
            _ = try store.updateCategories(baseline: baseline, updated: baseline + [TodoCategory(name: "New")], replacements: [:])
            let newer = try Data(contentsOf: store.url)
            expectThrows(try store.updateCategories(baseline: baseline, updated: baseline, replacements: [:]))
            expectEqual(try Data(contentsOf: store.url), newer)
        }
    }

    func testMalformedCategoryCatalogPreservesOriginalFile() throws {
        try withTodoStore { store, _ in
            try store.update { $0.append(TodoItem(id: "a", title: "事项", category: "Payments", scheduledDate: "2026-11-04")) }
            var document = try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any]
            var categories = document["categories"] as! [[String: Any]]
            categories[0]["name"] = "invalid 中文"
            document["categories"] = categories
            let broken = try JSONSerialization.data(withJSONObject: document)
            try broken.write(to: store.url)
            expectThrows(try store.migrateCategories())
            expectThrows(try store.update { $0.removeAll() })
            expectEqual(try Data(contentsOf: store.url), broken)
        }
    }

    func testWorkCalendarCountsBothKindsOnActualBeijingDate() {
        let instant = ISO8601DateFormatter().date(from: "2026-11-03T17:30:00Z")!
        var research = [task("r1", due: "2026-12-01", completed: true, at: "2026-11-03T17:30:00Z"),
                        task("r2", completed: true, at: "2026-11-04T08:00:00+08:00"),
                        task("pending"), task("legacy", completed: true)]
        var daily = (1...3).map {
            TodoItem(id: "d\($0)", title: "日常事项\($0)", scheduledDate: "2026-12-15",
                     completed: true, completedAt: instant)
        }
        daily.append(TodoItem(id: "pending", title: "未完成事项", scheduledDate: "2026-11-04"))
        let expected = ["2026-11-04": WorkDayCounts(research: 2, daily: 3)]
        expectEqual(WorkCalendar.counts(research: research, daily: daily), expected)
        research[0].dueDate = "2027-01-01"
        daily[0].scheduledDate = "2027-02-01"
        daily[0].category = "自定义分类"
        expectEqual(WorkCalendar.counts(research: research, daily: daily), expected)
        research[0].completed = false; research[0].completedAt = nil
        expectEqual(WorkCalendar.counts(research: research, daily: daily),
                    ["2026-11-04": WorkDayCounts(research: 1, daily: 3)])
        daily[0].completed = false; daily[0].completedAt = nil
        expectEqual(WorkCalendar.counts(research: research, daily: daily),
                    ["2026-11-04": WorkDayCounts(research: 1, daily: 2)])
        expectEqual(WorkCalendar.counts(research: [], daily: daily),
                    ["2026-11-04": WorkDayCounts(research: 0, daily: 2)])
    }

    func testWorkCalendarUsesEarlierOfPlannedAndCompletedDays() {
        let early = "2026-11-23T08:00:00Z"
        let onTime = "2026-11-24T08:00:00Z"
        let late = "2026-11-24T17:00:00Z" // November 25 in Beijing.
        let research = [
            task("early", due: "2026-11-24", completed: true, at: early),
            task("on-time", due: "2026-11-24", completed: true, at: onTime),
            task("late", due: "2026-11-24", completed: true, at: late),
            task("undated", due: "", completed: true, at: late)
        ]
        let parser = ISO8601DateFormatter()
        let daily = [
            TodoItem(id: "independent", title: "Independent", scheduledDate: "2026-11-24",
                     completed: true, completedAt: parser.date(from: late)),
            TodoItem(id: "parent", title: "Parent", scheduledDate: "2026-11-24",
                     completed: true, completedAt: parser.date(from: late), subtasks: [
                        TodoSubtask(title: "Early", completed: true, completedAt: parser.date(from: early)),
                        TodoSubtask(title: "On time", completed: true, completedAt: parser.date(from: onTime)),
                        TodoSubtask(title: "Late", completed: true, completedAt: parser.date(from: late))
                     ])
        ]
        let boards = TaskBoards(policyResearchIDs: ["undated"])
        expectEqual(WorkCalendar.counts(research: research, daily: daily, boards: boards), [
            "2026-11-23": WorkDayCounts(research: 1, daily: 1),
            "2026-11-24": WorkDayCounts(research: 2, daily: 3),
            "2026-11-25": WorkDayCounts(policy: 1)
        ])
        expectEqual(research[2].completionDay, "2026-11-25")
    }

    func testWorkCalendarDarkerForMoreCompletions() {
        expectEqual(WorkCalendar.intensity(for: 0), 0)
        expectEqual(WorkCalendar.intensity(for: -1), 0)
        let values = [1, 2, 3, 5, 8, 12].map(WorkCalendar.intensity)
        expect(values.allSatisfy { $0 > 0 && $0 < 1 })
        expect(zip(values, values.dropFirst()).allSatisfy { $0.0 < $0.1 })
    }
}

extension CoreChecks {
    func testSavedOrderPreservesTasksAndNewItems() {
        let original = [task("a"), task("b", completed: true, at: "2026-11-04T10:00:00+08:00"), task("c")]
        let ordered = TaskOrder.arrange(original, using: ["deleted", "b", "b", "a"])
        expectEqual(ordered, [original[1], original[0], original[2]])
        expectEqual(WorkCalendar.counts(research: ordered, daily: []), WorkCalendar.counts(research: original, daily: []))
        expectEqual(TaskOrder.arrange(original, using: []), original)
        expectEqual(TaskOrder.unfinishedFirst(ordered, completed: { $0.completed }), [original[0], original[2], original[1]])
        let daily = [TodoItem(id: "done", title: "完成", scheduledDate: "2026-11-06", completed: true),
                     TodoItem(id: "open", title: "未完成", scheduledDate: "2026-11-09")]
        expectEqual(TaskOrder.unfinishedFirst(daily, completed: { $0.completed }).map(\.id), ["open", "done"])
        let early = TodoItem(id: "early", title: "近DDL", scheduledDate: "2026-11-02")
        let late = TodoItem(id: "late", title: "远DDL", scheduledDate: "2026-11-20")
        let old = TodoItem(id: "old", title: "早完成", scheduledDate: "2026-12-01", completed: true,
                           completedAt: WorkbenchDate.completeDate("2026-11-03"))
        let recent = TodoItem(id: "recent", title: "晚完成", scheduledDate: "2026-01-01", completed: true,
                              completedAt: WorkbenchDate.completeDate("2026-11-05"))
        let dates = TaskOrder.scheduled([old, late, recent, early], completed: { $0.completed },
            deadline: { $0.scheduledDate }, completionDay: { $0.completedAt.map { WorkbenchDate.key($0) } ?? "" })
        expectEqual(dates.map(\.id), ["early", "late", "recent", "old"])
        expectEqual(TodoList.items([old, recent]).map(\.id), ["recent", "old"])

    }

    func testReorderBothDirectionsAndFilteredLists() {
        let original = ["a", "hidden", "b", "c"]
        let down = TaskOrder.moving("a", to: "c", in: original)
        expectEqual(down, ["hidden", "b", "c", "a"])
        expectEqual(TaskOrder.moving("a", to: "hidden", in: down), original)
        expectEqual(TaskOrder.moving("missing", to: "a", in: original), original)
        expectEqual(TaskOrder.moving("a", to: "a", in: original), original)
        let items = original.map { TodoItem(id: $0, title: $0, category: $0 == "hidden" ? "其他" : "Payments", scheduledDate: "2026-11-04") }
        let visible = TodoList.items(items, on: "2026-11-04", scope: .day, category: "Payments")
        let order = TaskOrder.moving("a", to: "b", in: original)
        expectEqual(TaskOrder.arrange(visible, using: order).map(\.id), ["b", "a", "c"])
        expectEqual(TaskOrder.arrange(items, using: order).first, items[1])
    }

    func testRichTaskTextBoldItalicRoundTripAndPlainFallback() throws {
        // Plain text and unpaired asterisks remain verbatim.
        for plain in ["完成初稿", "2*3=6", "a ** b", "\\alpha + \\beta", "model_v2_final"] {
            expectEqual(RichTaskText.parse(plain), [StyledTextRun(plain)])
            expectEqual(RichTaskText.serialize([StyledTextRun(plain)]), plain)
            expectEqual(RichTaskText.plainText(plain), plain)
        }
        // Basic bold, italic, bold+italic, and partial runs.
        expectEqual(RichTaskText.parse("修改 **Nature** *2026* ***初稿***"), [
            StyledTextRun("修改 "),
            StyledTextRun("Nature", bold: true),
            StyledTextRun(" "),
            StyledTextRun("2026", italic: true),
            StyledTextRun(" "),
            StyledTextRun("初稿", bold: true, italic: true)
        ])
        // All 16 adjacent style transitions round-trip losslessly.
        let styles: [(Bool, Bool)] = [(false, false), (true, false), (false, true), (true, true)]
        for (b1, i1) in styles {
            for (b2, i2) in styles where (b1, i1) != (b2, i2) {
                let runs = [StyledTextRun("甲A1", bold: b1, italic: i1), StyledTextRun("乙B2", bold: b2, italic: i2)]
                let encoded = RichTaskText.serialize(runs)
                expectEqual(RichTaskText.parse(encoded), runs)
            }
        }
        // Literal asterisks and trailing backslashes inside styled runs round-trip cleanly.
        let tricky = [
            StyledTextRun("a*b*c"),
            StyledTextRun("foo\\", bold: true),
            StyledTextRun("x*y", italic: true),
            StyledTextRun("end\\*", bold: true, italic: true)
        ]
        let trickyEncoded = RichTaskText.serialize(tricky)
        expectEqual(RichTaskText.parse(trickyEncoded), tricky)
        // Literal plain text containing accidental pairs escapes cleanly on serialize.
        let plainAccidental = [StyledTextRun("a*b*c")]
        let escapedPlain = RichTaskText.serialize(plainAccidental)
        expectEqual(RichTaskText.parse(escapedPlain), plainAccidental)
        // Whitespace trimming preserves formatting and rejects whitespace-only markup.
        expectEqual(RichTaskText.trimmed("  **重点**  "), "**重点**")
        expectEqual(RichTaskText.trimmed("**  重要  **"), "**重要**")
        expectEqual(RichTaskText.trimmed("**   **"), "")
        expectEqual(RichTaskText.trimmed("*  \n  *"), "")
        // Pure consecutive asterisks with no enclosed text stay literal.
        expectEqual(RichTaskText.plainText("****"), "****")
        // Delivery and Todo validation reject markup-only titles; Calendar strips markers.
        var emptyMarkup = task("markup-empty")
        emptyMarkup.title = "**   **"
        expectThrows(try DeliveryStoreSnapshot.decode(wire(.init(revision: 1, tasks: [emptyMarkup]))))
        var styled = task("styled-task")
        styled.title = "完成 **Nature** *评审*"
        expectEqual(try DeliveryStoreSnapshot.decode(wire(.init(revision: 1, tasks: [styled]))).tasks.first?.title, styled.title)
        let calTasks = CalendarSyncTask.localTasks(research: [styled], daily: [
            TodoItem(id: "daily-styled", title: "***加急*** 报销", scheduledDate: "2026-12-04")
        ])
        expectEqual(calTasks.first(where: { $0.id == "styled-task" })?.title, "完成 Nature 评审")
        expectEqual(calTasks.first(where: { $0.id == "daily-styled" })?.title, "加急 报销")
    }
}

let suite = CoreChecks()
let checks: [(String, () throws -> Void)] = [
    ("LLM 配置校验、提示词构造、OpenAI/Anthropic 结构化提取解析", suite.testLLMConfigValidationAndTaskExtractionParsing),
    ("职业模板预设目录、JSON 导入导出往返", suite.testBoardTemplatesCatalogAndShareableJSON),
    ("自定义板块配色显隐、可选日历设置、本机项目目录持久化", suite.testBoardPreferencesAndOptionalSettingsPersistence),
    ("富文本加粗斜体解析往返、字面星号与日历纯文本", suite.testRichTaskTextBoldItalicRoundTripAndPlainFallback),
    ("子待办旧文件兼容、持久化和无效写入保护", suite.testSubtaskPersistenceAndLegacyCompatibility),
    ("子待办联动父项、日期、日历及跨机并发", suite.testSubtaskParentCompletion),
    ("子待办并发增改与删除冲突保留", suite.testSubtaskIndependentMergeAndConflicts),
    ("子待办按各自完成日计数、不重复计算父项", suite.testSubtaskCalendarUsesEachCompletionDay),
    ("补录完成日期与原有逾期任务区分", suite.testBackfilledCompletionUsesPlannedDay),
    ("三板块独立计数、原完成日期及移回重归属", suite.testCalendarThreeBoardsUseActualCompletionDay),
    ("三板块旧格式兼容、并发归属和移回", suite.testBoardPlacementCompatibilityAndMerge),
    ("近期高亮日期边界、完成状态及午夜切换", suite.testUpcomingTaskHighlightsAcrossMidnight),
    ("各板块完成状态及进行中状态区分", suite.testFinishedStatesAcrossRecordFields),
    ("科研离线保存重启及实际完成日期", suite.testOfflineResearchPersistsAndCountsActualCompletion),
    ("科研待办删除保留远端并发编辑", suite.testResearchDeletionWaitsForUnchangedServerTask),
    ("科研三向合并与响应遗失恢复", suite.testResearchThreeWayMergeAndLostResponseRecovery),
    ("同步期间编辑和撤回保留", suite.testResearchEditsDuringSyncAndRevertAreRetained),
    ("Google改期三向比较与并发保护", suite.testCalendarThreeWayDatesPreserveConcurrentChanges),
    ("日历稳定标记与用户备注保留", suite.testCalendarManagedNotesPreserveUserNotesAndStableIdentity),
    ("日历全天及北京时间协议", suite.testCalendarEventTimesAndWireFormat),
    ("日历关联持久化与账号保护", suite.testCalendarLinkPersistenceAndWrongAccountProtection),
    ("弹窗日历周日对齐与闰月跨年", suite.testMonthGridSundayAlignmentLeapYearAndYearBoundary),
    ("GUI启动锁互斥与退出释放", suite.testInstanceLockReleaseAndPersistentFile),
    ("往返解析与保留其他待办", suite.testRoundTripAndPreserveOtherNotes),
    ("同步修改冲突", suite.testConcurrentManagedEditIsRejected),
    ("损坏区段保护", suite.testInvalidBlocksAreNotOverwritten),
    ("完成凭据与产出存档", suite.testCompletionRequiresEvidenceAndArchivesFinishedGoal),
    ("严格日期与北京时间", suite.testDateParsingDoesNotInventDeadlines),
    ("真实接口格式与错误", suite.testSourceErrorsAreNotEmptySuccess),
    ("截止日期筛选", suite.testUpcomingExcludesExpiredAndSubmittedAndUncertainDates),
    ("多任务接口完整性", suite.testMultiTaskContractRejectsDuplicateOrMalformedState),
    ("跨日任务保留", suite.testUnfinishedTasksPersistAcrossDays),
    ("按实际完成日期统计数量", suite.testCountsUseActualCompletionNotPlannedDate),
    ("日历跨度与星期对齐", suite.testCalendarWeekdaysAndSpan),
    ("日常待办独立保存与重启读取", suite.testDailyTodoPersistenceAndIndependentEdits),
    ("待办日期分类与跨日保留", suite.testDailyTodoDatesCategoriesAndBacklog),
    ("日常状态筛选保留日期与分类", suite.testDailyStatusFiltersRespectDateAndCategory),
    ("默认全部日期与可选日期筛选", suite.testDailyDateFilterIsOptionalAndCombinesWithStatus),
    ("待办完成撤回与删除恢复", suite.testDailyTodoCompletionDeletionAndRestore),
    ("待办文件损坏保护", suite.testDailyTodoInvalidFileIsPreserved),
    ("旧分类英文迁移保留事项与历史", suite.testLegacyCategoryMigrationPreservesTasksAndHistory),
    ("空分类及内置分类改名删除持久化", suite.testCategoryCatalogPersistsUnusedAndRenamedDefaults),
    ("分类改名迁移保留并发事项与完成记录", suite.testCategoryRenameAndRemovalPreserveTaskFieldsAndConcurrentEdits),
    ("分类无效调整与陈旧目录原子保护", suite.testInvalidCategoryChangesAreAtomicAndRejectStaleCatalog),
    ("损坏分类目录保留原文件", suite.testMalformedCategoryCatalogPreservesOriginalFile),
    ("工作日历两类完成独立计数", suite.testWorkCalendarCountsBothKindsOnActualBeijingDate),
    ("工作日历取完成日期和计划日期中较早的一天", suite.testWorkCalendarUsesEarlierOfPlannedAndCompletedDays),
    ("工作日历颜色随完成数量加深", suite.testWorkCalendarDarkerForMoreCompletions),
    ("排序保留任务内容与新增事项", suite.testSavedOrderPreservesTasksAndNewItems),
    ("双向排序与筛选事项保留", suite.testReorderBothDirectionsAndFilteredLists)
]
for (name, run) in checks {
    let previousCount = failures.count
    do { try run() } catch { failures.append("\(name): \(error)") }
    print("\(failures.count == previousCount ? "通过" : "失败")：\(name)")
}
if !failures.isEmpty {
    failures.forEach { fputs($0 + "\n", stderr) }; exit(1)
}
print("共 \(checks.count) 组检查通过")
