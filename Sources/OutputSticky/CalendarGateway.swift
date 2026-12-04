import Foundation
import EventKit
import StickyCore

struct CalendarOption: Identifiable, Equatable, Sendable {
    let id: String
    let sourceID: String
    let title: String
    let sourceTitle: String
    let isCalDAV: Bool

    var displayLabel: String {
        if sourceTitle.isEmpty || sourceTitle == title { return title }
        return "\(title) (\(sourceTitle))"
    }
}

struct CalendarRemoteItem {
    let key: String
    let eventID: String
    let externalID: String
    let day: String
    let notes: String
}

struct CalendarGatewaySnapshot {
    let calendarID: String
    let sourceID: String
    let calendarName: String
    let sourceTitle: String
    let events: [SharedCalendarEvent]
    let coverageStart: String
    let coverageEnd: String
    let legacyOpportunityKeys: Set<String>
}

/// EventKit objects stay on this executor; only value snapshots cross into the UI.
actor CalendarGateway {
    private let store = EKEventStore()
    private var calendar: EKCalendar?
    private var indexed: [String: [EKEvent]] = [:]

    // Every write commits before returning. Keep EventKit working objects only for one sync.
    func releaseWorkingSet() {
        indexed.removeAll(keepingCapacity: false)
        calendar = nil
        store.reset()
    }

    func authorized() -> Bool {
        if #available(macOS 14, *) { return EKEventStore.authorizationStatus(for: .event) == .fullAccess }
        return EKEventStore.authorizationStatus(for: .event) == .authorized
    }

    func requestAccess() async throws -> Bool {
        if authorized() { return true }
        guard Self.shouldRequestAccess(for: EKEventStore.authorizationStatus(for: .event)) else { return false }
        if #available(macOS 14, *) { return try await store.requestFullAccessToEvents() }
        return try await withCheckedThrowingContinuation { continuation in
            store.requestAccess(to: .event) { allowed, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: allowed) }
            }
        }
    }

    nonisolated static func shouldRequestAccess(for status: EKAuthorizationStatus) -> Bool {
        if status == .notDetermined { return true }
        if #available(macOS 14, *) { return status == .writeOnly }
        return false
    }

    func availableCalendars(preferCalDAV: Bool = false) -> [CalendarOption] {
        guard authorized() else { return [] }
        store.refreshSourcesIfNecessary()
        let allWritable = store.calendars(for: .event).filter(\.allowsContentModifications)
        let pool: [EKCalendar]
        if preferCalDAV {
            let caldav = allWritable.filter { $0.source.sourceType == .calDAV }
            pool = caldav.isEmpty ? allWritable : caldav
        } else {
            pool = allWritable
        }
        return pool.map {
            CalendarOption(
                id: $0.calendarIdentifier,
                sourceID: $0.source.sourceIdentifier,
                title: $0.title,
                sourceTitle: $0.source.title,
                isCalDAV: $0.source.sourceType == .calDAV
            )
        }.sorted { lhs, rhs in
            if lhs.isCalDAV != rhs.isCalDAV { return lhs.isCalDAV }
            if lhs.sourceTitle != rhs.sourceTitle { return lhs.sourceTitle < rhs.sourceTitle }
            return lhs.title < rhs.title
        }
    }

    private func selectCalendar(binding: CalendarLinkStore, settings: CalendarSyncSettings, preferCalDAV: Bool) throws -> EKCalendar {
        guard authorized() else {
            throw WorkbenchFailure.message("请允许\(AppProfile.current.appName)访问系统日历")
        }
        store.refreshSourcesIfNecessary()
        let allWritable = store.calendars(for: .event).filter(\.allowsContentModifications)
        let caldavWritable = allWritable.filter { $0.source.sourceType == .calDAV }
        let searchOrder = preferCalDAV ? [caldavWritable, allWritable] : [allWritable]

        for pool in searchOrder where !pool.isEmpty {
            if !settings.calendarID.isEmpty, let chosen = pool.first(where: {
                $0.calendarIdentifier == settings.calendarID && (settings.sourceID.isEmpty || $0.source.sourceIdentifier == settings.sourceID)
            }) { return chosen }

            if !binding.calendarID.isEmpty, let saved = pool.first(where: {
                $0.calendarIdentifier == binding.calendarID && (binding.sourceID.isEmpty || $0.source.sourceIdentifier == binding.sourceID)
            }) { return saved }

            let hint = (!settings.accountHint.isEmpty ? settings.accountHint : binding.account)
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !hint.isEmpty {
                let matches = pool.filter { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == hint }
                if matches.count == 1, let selected = matches.first { return selected }
                if matches.count > 1 {
                    throw WorkbenchFailure.message("发现多个同名日历「\(hint)」，请在日历面板中重新选择目标日历")
                }
            }
        }
        throw WorkbenchFailure.message("未选定可写的系统日历，请在日历面板或板块设置中选择日历")
    }

    func read(binding: CalendarLinkStore, settings: CalendarSyncSettings, preferCalDAV: Bool, days: [String]) throws -> CalendarGatewaySnapshot {
        let selected = try selectCalendar(binding: binding, settings: settings, preferCalDAV: preferCalDAV)
        calendar = selected; indexed = [:]
        let today = WorkbenchDate.calendar.startOfDay(for: Date())
        let lower = WorkbenchDate.calendar.date(byAdding: .year, value: -1, to: today)!
        let upper = WorkbenchDate.calendar.date(byAdding: .year, value: 1, to: today)!
        var all = store.events(matching: store.predicateForEvents(withStart: lower, end: upper, calendars: [selected]))
        for day in Set(days) {
            guard let start = WorkbenchDate.completeDate(day), start < lower || start >= upper,
                  let end = WorkbenchDate.calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            all += store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: [selected]))
        }
        var seen = Set<String>()
        var legacy = Set<String>()
        for event in all {
            let occurrence = (event.eventIdentifier ?? "") + "/" + String(event.startDate.timeIntervalSince1970)
            guard seen.insert(occurrence).inserted else { continue }
            if let key = managedKey(event) {
                indexed[key, default: []].append(event)
                if (event.notes ?? "").contains("[research-workbench:events:") { legacy.insert(key) }
            }
        }
        let end = WorkbenchDate.calendar.date(byAdding: .day, value: 31, to: today)!
        let upcoming = store.events(matching: store.predicateForEvents(withStart: today, end: end, calendars: [selected]))
        var exported = [String: SharedCalendarEvent]()
        for event in upcoming where event.status != .canceled {
            let base = event.calendarItemExternalIdentifier ?? event.eventIdentifier ?? ""
            guard !base.isEmpty, event.endDate > event.startDate else { continue }
            let id = base + "/" + String(event.startDate.timeIntervalSince1970)
            let start: SharedEventTime, finish: SharedEventTime
            if event.isAllDay {
                start = SharedEventTime(date: WorkbenchDate.key(event.startDate))
                finish = SharedEventTime(date: SharedEventTime.allDayEnd(start: event.startDate, end: event.endDate))
            } else {
                start = SharedEventTime(timestamp: String(event.startDate.timeIntervalSince1970))
                finish = SharedEventTime(timestamp: String(event.endDate.timeIntervalSince1970))
            }
            let link = event.url.flatMap { ["https", "http"].contains($0.scheme?.lowercased() ?? "") ? $0.absoluteString : nil } ?? ""
            exported[id] = SharedCalendarEvent(id: id, summary: event.title ?? "未命名日程", calendarName: selected.title,
                startTime: start, endTime: finish, location: event.location ?? "", appLink: link)
        }
        return CalendarGatewaySnapshot(calendarID: selected.calendarIdentifier, sourceID: selected.source.sourceIdentifier,
            calendarName: selected.title, sourceTitle: selected.source.title,
            events: exported.values.sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) },
            coverageStart: WorkbenchDate.key(today), coverageEnd: WorkbenchDate.key(end), legacyOpportunityKeys: legacy)
    }

    private func managedKey(_ event: EKEvent) -> String? {
        let notes = event.notes ?? ""
        if let key = CalendarSyncTask.managedKey(in: notes) { return key }
        let prefix = "[research-workbench:events:"
        if let first = notes.range(of: prefix), let last = notes[first.upperBound...].firstIndex(of: "]") {
            let id = String(notes[first.upperBound..<last])
            if !id.isEmpty, id.count <= 200, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) {
                return "opportunity/" + id
            }
        }
        return nil
    }

    private func ownedEvent(key: String, link: CalendarSyncLink?) throws -> EKEvent? {
        guard let calendar else { throw WorkbenchFailure.message("系统日历尚未读取") }
        var matches = indexed[key] ?? []
        if let link {
            if let exact = store.event(withIdentifier: link.eventID), exact.calendar.calendarIdentifier == calendar.calendarIdentifier,
               managedKey(exact) == key { matches.append(exact) }
            if !link.externalID.isEmpty {
                matches += store.calendarItems(withExternalIdentifier: link.externalID).compactMap { $0 as? EKEvent }.filter {
                    $0.calendar.calendarIdentifier == calendar.calendarIdentifier && managedKey($0) == key
                }
            }
        }
        var seen = Set<String>()
        matches = matches.filter { seen.insert(($0.eventIdentifier ?? "") + "/" + String($0.startDate.timeIntervalSince1970)).inserted }
        guard matches.count <= 1 else { throw WorkbenchFailure.message("同一待办关联了多个日程，已暂停该项同步：\(key)") }
        if let event = matches.first, event.hasRecurrenceRules || event.isDetached {
            throw WorkbenchFailure.message("这项待办的日程已设为重复日程，请在系统日历中核对：\(event.title ?? key)")
        }
        return matches.first
    }

    func item(key: String, link: CalendarSyncLink?) throws -> CalendarRemoteItem? {
        guard let event = try ownedEvent(key: key, link: link) else { return nil }
        return CalendarRemoteItem(key: key, eventID: event.eventIdentifier ?? "", externalID: event.calendarItemExternalIdentifier ?? "",
            day: WorkbenchDate.key(event.startDate), notes: event.notes ?? "")
    }

    func write(_ task: CalendarSyncTask, link: CalendarSyncLink?, expectedDay: String?) throws -> CalendarSyncLink {
        guard CalendarSyncTask.managedKey(in: task.noteBlock) == task.key else {
            throw WorkbenchFailure.message("这项待办的 ID 超出日历同步支持范围，已保留原记录：\(task.title)")
        }
        guard let calendar, let planned = WorkbenchDate.completeDate(task.day) else { throw WorkbenchFailure.message("待办计划日期有误") }
        let found = try ownedEvent(key: task.key, link: link)
        guard found != nil || link == nil else { throw WorkbenchFailure.message("关联日程暂时未读到，已保留待办：\(task.title)") }
        if let found, let expectedDay, WorkbenchDate.key(found.startDate) != expectedDay {
            throw WorkbenchFailure.message("日历中的日期正在更新，请刷新核对：\(task.title)")
        }
        let event = found ?? EKEvent(eventStore: store)
        var changed = found == nil
        var requestedAllDay = found == nil
        if found == nil {
            event.calendar = calendar; event.availability = .free
            event.startDate = planned
            event.endDate = WorkbenchDate.calendar.date(byAdding: .day, value: 1, to: planned)!
            event.timeZone = nil; event.isAllDay = true
        } else if link?.allDayInitialized != true, !event.isAllDay,
                  event.startDate == WorkbenchDate.calendar.startOfDay(for: event.startDate),
                  event.endDate.timeIntervalSince(event.startDate) == 86400 {
            event.startDate = planned
            event.endDate = WorkbenchDate.calendar.date(byAdding: .day, value: 1, to: planned)!
            event.timeZone = nil; event.isAllDay = true
            requestedAllDay = true; changed = true
        } else if WorkbenchDate.key(event.startDate) != task.day {
            let difference = WorkbenchDate.calendar.dateComponents([.day], from: WorkbenchDate.calendar.startOfDay(for: event.startDate), to: planned).day!
            let start = WorkbenchDate.calendar.date(byAdding: .day, value: difference, to: event.startDate)!
            let end = WorkbenchDate.calendar.date(byAdding: .day, value: difference, to: event.endDate)!
            let wasAllDay = event.isAllDay
            event.startDate = start; event.endDate = end; changed = true
            if wasAllDay { event.timeZone = nil; event.isAllDay = true; requestedAllDay = true }
        }
        if event.title != task.eventTitle { event.title = task.eventTitle; changed = true }
        let notes = task.notes(preserving: event.notes ?? "")
        if event.notes != notes { event.notes = notes; changed = true }
        if task.kind == .opportunity, !task.url.isEmpty, let url = URL(string: task.url), ["http", "https"].contains(url.scheme ?? ""), event.url != url {
            event.url = url; changed = true
        }
        if changed { try store.save(event, span: .thisEvent, commit: true) }
        guard let id = event.eventIdentifier, let verified = store.event(withIdentifier: id),
              verified.calendar.calendarIdentifier == calendar.calendarIdentifier,
              managedKey(verified) == task.key, WorkbenchDate.key(verified.startDate) == task.day,
              verified.title == task.eventTitle, !requestedAllDay || verified.isAllDay else {
            throw WorkbenchFailure.message("日历保存回读不同，请核对日期、全天格式：\(task.title)")
        }
        indexed[task.key] = [verified]
        return CalendarSyncLink(eventID: id, externalID: verified.calendarItemExternalIdentifier ?? "", localDay: task.day, remoteDay: task.day, allDayInitialized: true)
    }

    func remove(key: String, link: CalendarSyncLink?) throws {
        guard let event = try ownedEvent(key: key, link: link) else { return }
        try store.remove(event, span: .thisEvent, commit: true)
        indexed.removeValue(forKey: key)
    }
}
