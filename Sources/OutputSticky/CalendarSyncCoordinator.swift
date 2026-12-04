import Foundation
import Combine
import StickyCore

@MainActor final class CalendarSyncCoordinator: ObservableObject {
    @Published var settings: CalendarSyncSettings
    @Published var availableCalendars: [CalendarOption] = []
    @Published var events: [SharedCalendarEvent] = []
    @Published var statusText = "连接系统日历"
    @Published var error = ""
    @Published var isSyncing = false
    @Published var connected = false
    @Published var lastSyncedAt: Date?
    @Published var lastSynchronizedLocalTasks: [CalendarSyncTask]?
    var onNeedsSync: (() -> Void)?
    var updateResearchDate: ((String, String, String) async throws -> Void)?
    var updateDailyDate: ((String, String, String) throws -> Void)?
    private let gateway = CalendarGateway()
    private let client: WorkbenchClient?
    private let syncMode: SyncMode
    private let support: URL
    private var linksURL: URL { support.appendingPathComponent("google-calendar-links.json") }
    private var settingsURL: URL { support.appendingPathComponent("calendar-settings.json") }
    private var settingsStore: CalendarSettingsStore { CalendarSettingsStore(url: settingsURL) }

    var account: String { settings.displayAccount }

    init(support: URL, client: WorkbenchClient?, syncMode: SyncMode = AppProfile.current.defaultSyncMode) {
        self.support = support
        self.client = client
        self.syncMode = syncMode
        let loaded = (try? CalendarSettingsStore(url: support.appendingPathComponent("calendar-settings.json"))
            .read(legacyLinksURL: support.appendingPathComponent("google-calendar-links.json"),
                  defaultEnabled: AppProfile.current.defaultCalendarEnabled))
            ?? CalendarSyncSettings(enabled: AppProfile.current.defaultCalendarEnabled)
        self.settings = loaded
        self.statusText = loaded.enabled ? "连接系统日历" : "未开启系统日历同步"
    }

    func setEnabled(_ enabled: Bool) async {
        settings.enabled = enabled
        persistSettings()
        if !enabled {
            connected = false
            events = []
            error = ""
            lastSynchronizedLocalTasks = nil
            statusText = "未开启系统日历同步"
            return
        }
        statusText = "连接系统日历"
        await connect()
    }

    func loadAvailableCalendars() async {
        guard !AppConfiguration.isFixture else { return }
        availableCalendars = await gateway.availableCalendars(preferCalDAV: AppProfile.current.preferCalDAVCalendars)
    }

    func selectCalendar(_ option: CalendarOption) {
        let changed = settings.calendarID != option.id || settings.sourceID != option.sourceID
        settings.enabled = true
        settings.calendarID = option.id
        settings.sourceID = option.sourceID
        settings.calendarTitle = option.title
        settings.sourceTitle = option.sourceTitle
        settings.accountHint = option.title
        persistSettings()
        if changed, FileManager.default.fileExists(atPath: linksURL.path) {
            var fresh = CalendarLinkStore(account: option.title)
            fresh.calendarID = option.id
            fresh.sourceID = option.sourceID
            try? fresh.save(at: linksURL)
        }
        error = ""
        onNeedsSync?()
    }

    func connect() async {
        guard !AppConfiguration.isFixture, !isSyncing else { return }
        if !settings.enabled {
            settings.enabled = true
            persistSettings()
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            guard try await gateway.requestAccess() else {
                error = "请在系统设置的日历隐私权限中允许\(AppProfile.current.appName)访问日历"; return
            }
            availableCalendars = await gateway.availableCalendars(preferCalDAV: AppProfile.current.preferCalDAVCalendars)
            if settings.calendarID.isEmpty && settings.accountHint.isEmpty, availableCalendars.count == 1, let only = availableCalendars.first {
                settings.calendarID = only.id
                settings.sourceID = only.sourceID
                settings.calendarTitle = only.title
                settings.sourceTitle = only.sourceTitle
                settings.accountHint = only.title
                persistSettings()
            }
            error = ""; onNeedsSync?()
        } catch { self.error = "申请日历访问失败：\(error.localizedDescription)" }
    }

    func synchronize(research: [DeliveryTask], daily: [TodoItem],
                     workbenchAvailable: Bool = true, networkAvailable: Bool = true) async {
        guard !AppConfiguration.isFixture, !isSyncing else { return }
        if !settings.enabled {
            connected = false
            events = []
            error = ""
            statusText = "未开启系统日历同步"
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        await synchronizeWorkingSet(research: research, daily: daily,
                                    workbenchAvailable: workbenchAvailable, networkAvailable: networkAvailable)
        await gateway.releaseWorkingSet()
    }

    private func persistSettings() {
        try? settingsStore.save(settings)
    }

    private func synchronizeWorkingSet(research: [DeliveryTask], daily: [TodoItem],
                                       workbenchAvailable: Bool, networkAvailable: Bool) async {
        lastSynchronizedLocalTasks = nil
        let bridgeEnabled = syncMode == .remoteHTTP && client != nil
        guard await gateway.authorized() else {
            if connected && bridgeEnabled && workbenchAvailable && networkAvailable {
                await client?.publishCalendarError("\(AppProfile.current.appName)的系统日历访问已关闭", account: account)
            }
            connected = false; statusText = "连接系统日历"
            return
        }
        error = ""
        do {
            availableCalendars = await gateway.availableCalendars(preferCalDAV: AppProfile.current.preferCalDAVCalendars)
            var tasks = CalendarSyncTask.localTasks(research: research, daily: daily)
            var workbenchWarnings = [String]()
            var opportunitiesAreAuthoritative = false
            if bridgeEnabled && workbenchAvailable && networkAvailable, let client {
                do {
                    let deadlines = try await client.calendarDeadlines(account: account)
                    tasks += deadlines.deadlines.map { CalendarSyncTask(kind: .opportunity, id: $0.id,
                        title: "【截止】" + $0.name, day: $0.deadline,
                        detail: $0.activityType.map { "类型：" + $0 } ?? "", url: $0.url) }
                    opportunitiesAreAuthoritative = true
                } catch {
                    workbenchWarnings.append("工作台同步失败，会议征稿日程已保留：\(error.localizedDescription)")
                }
            }
            let expectedAccount = settings.accountHint.isEmpty ? nil : settings.accountHint
            var binding = try CalendarLinkStore.read(at: linksURL, expectedAccount: expectedAccount)
            let before = try await gateway.read(
                binding: binding,
                settings: settings,
                preferCalDAV: AppProfile.current.preferCalDAVCalendars,
                days: tasks.map(\.day)
            )
            connected = true
            binding.calendarID = before.calendarID
            binding.sourceID = before.sourceID
            if binding.account.isEmpty { binding.account = before.calendarName }
            try binding.save(at: linksURL)
            if settings.calendarID != before.calendarID || settings.sourceID != before.sourceID || settings.calendarTitle != before.calendarName || settings.sourceTitle != before.sourceTitle {
                settings.calendarID = before.calendarID
                settings.sourceID = before.sourceID
                settings.calendarTitle = before.calendarName
                settings.sourceTitle = before.sourceTitle
                if settings.accountHint.isEmpty { settings.accountHint = binding.account }
                persistSettings()
            }
            var warnings = [String]()
            var synchronizedLocalTasks = [CalendarSyncTask]()
            for original in tasks {
                var task = original
                var updated: CalendarSyncLink?
                do {
                    let remote = try await gateway.item(key: task.key, link: binding.links[task.key])
                    var base = binding.links[task.key]
                    if base == nil, let remote, let prior = CalendarSyncTask.sourceDay(in: remote.notes) {
                        base = CalendarSyncLink(eventID: remote.eventID, externalID: remote.externalID, localDay: prior, remoteDay: prior)
                    }
                    let decision = task.kind == .opportunity ? CalendarDateDecision.push
                        : CalendarDateSync.decide(local: task.day, remote: remote?.day, link: base)
                    switch decision {
                    case .conflict:
                        warnings.append("「\(task.title)」两端日期同时改变（便签 \(task.day)，日历 \(remote?.day ?? "")），请统一日期再刷新")
                        continue
                    case .missing:
                        warnings.append("「\(task.title)」的关联日程暂时未读到，待办已保留")
                        continue
                    case .pull(let date):
                        if task.kind == .research {
                            guard let updateResearchDate else { throw WorkbenchFailure.message("板块一改期回写未就绪") }
                            try await updateResearchDate(task.id, task.day, date)
                        } else {
                            guard let updateDailyDate else { throw WorkbenchFailure.message("日常改期回写未就绪") }
                            try updateDailyDate(task.id, task.day, date)
                        }
                        task.day = date
                    case .create, .push, .unchanged: break
                    }
                    updated = try await gateway.write(task, link: binding.links[task.key], expectedDay: remote?.day)
                } catch {
                    warnings.append("「\(task.title)」同步失败：\(error.localizedDescription)")
                }
                if let updated {
                    binding.links[task.key] = updated
                    try binding.save(at: linksURL)
                    if task.kind != .opportunity { synchronizedLocalTasks.append(task) }
                }
            }
            let currentKeys = Set(tasks.map(\.key))
            var removals = Set(binding.links.keys.filter { $0.hasPrefix("daily/") && !currentKeys.contains($0) })
            if opportunitiesAreAuthoritative {
                removals.formUnion(binding.links.keys.filter { $0.hasPrefix("opportunity/") && !currentKeys.contains($0) })
                removals.formUnion(before.legacyOpportunityKeys.subtracting(currentKeys))
            }
            for key in removals {
                do {
                    try await gateway.remove(key: key, link: binding.links[key])
                } catch { warnings.append("已删除事项的日程同步失败：\(error.localizedDescription)"); continue }
                binding.links.removeValue(forKey: key); try binding.save(at: linksURL)
            }
            let after = try await gateway.read(
                binding: binding,
                settings: settings,
                preferCalDAV: AppProfile.current.preferCalDAVCalendars,
                days: tasks.map(\.day)
            )
            events = after.events
            lastSyncedAt = Date()
            if bridgeEnabled {
                if workbenchAvailable && networkAvailable, let client {
                    do { try await client.publishCalendar(after, account: binding.account) }
                    catch { workbenchWarnings.append("工作台同步失败，系统日历已保存：\(error.localizedDescription)") }
                } else if networkAvailable {
                    workbenchWarnings.append("工作台未连接，日程快照等待同步")
                }
            }
            error = (warnings + workbenchWarnings).joined(separator: "\n")
            if error.isEmpty && (!bridgeEnabled || (workbenchAvailable && networkAvailable)) {
                lastSynchronizedLocalTasks = synchronizedLocalTasks.sorted { $0.key < $1.key }
            }
            if warnings.isEmpty {
                statusText = "系统日历已更新 " + WorkbenchDate.display(lastSyncedAt!, format: "HH:mm")
                    + (bridgeEnabled && !networkAvailable ? " · 等待联网" : "")
            } else { statusText = "日历同步需处理" }
        } catch {
            self.error = "日历同步失败：\(error.localizedDescription)"
            statusText = "系统日历同步中断"
            if bridgeEnabled && workbenchAvailable && networkAvailable {
                await client?.publishCalendarError(self.error, account: account)
            }
        }
    }
}
