import Foundation
import StickyCore

enum AppConfiguration {
    static var baseURL = URL(string: "http://127.0.0.1:9527")!
    static var isFixture = false
    static var fixtureSupportURL: URL? {
        guard isFixture, let path = ProcessInfo.processInfo.environment["STICKY_FIXTURE_SUPPORT"], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

struct WorkbenchClient: RemoteTaskSyncAdapter {
    let base: URL
    private let session: URLSession
    init(base: URL = AppConfiguration.baseURL) {
        self.base = base
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config)
    }
    private func request(_ path: String, body: Data? = nil) async throws -> Data {
        let url = URL(string: path, relativeTo: base)!
        var request = URLRequest(url: url)
        if let body = body {
            request.httpMethod = "POST"; request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WorkbenchFailure.message("工作台响应格式不符")
        }
        // Parse the server's actual error instead of hiding it behind a status code.
        _ = try checkedObject(bytes)
        guard (200..<300).contains(http.statusCode) else {
            throw WorkbenchFailure.message("工作台返回 HTTP \(http.statusCode)")
        }
        return bytes
    }
    func desktopState() async throws -> DesktopSnapshot {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let value = try decoder.decode(DesktopSnapshot.self, from: await request("/api/sticky-state"))
        try value.data?.validate()
        guard value.revision >= 0 else { throw WorkbenchFailure.message("多机同步版本有误") }
        return value
    }
    func saveDesktopState(_ data: DesktopData, revision: Int) async throws -> DesktopSnapshot {
        try data.validate()
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let value = try decoder.decode(DesktopSnapshot.self, from: await request("/api/sticky-state", body: encoder.encode(DesktopSnapshot(revision: revision, data: data))))
        try value.data?.validate()
        return value
    }
    func snapshot() async throws -> WorkbenchSnapshot { try await WorkbenchSnapshot.decode(request("/api/all")) }
    func deliveries() async throws -> DeliveryStoreSnapshot {
        try await DeliveryStoreSnapshot.decode(request("/api/deliveries"))
    }
    func upsert(_ draft: DeliveryDraft, project: ProjectChoice, revision: Int) async throws -> DeliveryStoreSnapshot {
        let task: [String: Any] = ["id": draft.id, "title": draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            "project_id": project.recordID, "project_type": project.type, "project_name": project.name,
            "due_date": draft.dueDate]
        return try await mutate(["revision": revision, "operation": "upsert", "task": task])
    }
    func complete(_ id: String, completed: Bool, revision: Int) async throws -> DeliveryStoreSnapshot {
        try await mutate(["revision": revision, "operation": "set_completed", "id": id, "completed": completed])
    }
    func deleteResearchTask(_ id: String, revision: Int) async throws -> DeliveryStoreSnapshot {
        try await mutate(["revision": revision, "operation": "delete_task", "id": id])
    }
    func synchronize(_ task: DeliveryTask, revision: Int) async throws -> DeliveryStoreSnapshot {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(task))
        return try await mutate(["revision": revision, "operation": "sync_task", "task": object])
    }
    func fetchSnapshot() async throws -> WorkbenchSnapshot { try await snapshot() }
    func fetchDeliveries() async throws -> DeliveryStoreSnapshot { try await deliveries() }
    func synchronizeTask(_ task: DeliveryTask, revision: Int) async throws -> DeliveryStoreSnapshot { try await synchronize(task, revision: revision) }
    func deleteTask(_ id: String, revision: Int) async throws -> DeliveryStoreSnapshot { try await deleteResearchTask(id, revision: revision) }
    func fetchDesktopState() async throws -> DesktopSnapshot { try await desktopState() }
    func calendarDeadlines(account: String) async throws -> CalendarDeadlineResponse {
        let response = try JSONDecoder().decode(CalendarDeadlineResponse.self, from: await request("/api/calendar/bridge"))
        if !account.isEmpty {
            guard response.account == account else { throw WorkbenchFailure.message("工作台日历账号不同于当前配置日历") }
        }
        return response
    }
    func publishCalendar(_ snapshot: CalendarGatewaySnapshot, account: String) async throws {
        let resolvedAccount = account.isEmpty ? snapshot.calendarName : account
        let payload = CalendarBridgePayload(account: resolvedAccount, calendarName: snapshot.calendarName,
            calendarID: snapshot.calendarID, coverageStart: snapshot.coverageStart, coverageEnd: snapshot.coverageEnd,
            status: "connected", error: nil, events: snapshot.events)
        _ = try await request("/api/calendar/bridge", body: JSONEncoder().encode(payload))
    }
    func publishCalendarError(_ message: String, account: String) async {
        guard !account.isEmpty else { return }
        let payload: [String: String] = ["account": account, "status": "error", "error": message]
        guard let body = try? JSONEncoder().encode(payload) else { return }
        _ = try? await request("/api/calendar/bridge", body: body)
    }
    private func mutate(_ payload: [String: Any]) async throws -> DeliveryStoreSnapshot {
        let body = try JSONSerialization.data(withJSONObject: payload)
        return try await DeliveryStoreSnapshot.decode(request("/api/deliveries", body: body))
    }
}

struct CalendarDeadlineResponse: Decodable {
    let account: String
    let deadlines: [CalendarDeadline]
}
struct CalendarDeadline: Decodable {
    let id: String
    let name: String
    let deadline: String
    let url: String
    let activityType: String?
    enum CodingKeys: String, CodingKey {
        case id = "record_id", name, deadline, url, activityType = "activity_type"
    }
}
private struct CalendarBridgePayload: Encodable {
    let account: String
    let calendarName: String
    let calendarID: String
    let coverageStart: String
    let coverageEnd: String
    let status: String
    let error: String?
    let events: [SharedCalendarEvent]
    enum CodingKeys: String, CodingKey {
        case account, calendarName = "calendar_name", calendarID = "calendar_id"
        case coverageStart = "coverage_start", coverageEnd = "coverage_end", status, error, events
    }
}
