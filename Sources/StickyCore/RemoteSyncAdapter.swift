import Foundation

public enum SyncMode: String, Codable, Equatable {
    case localOnly
    case remoteHTTP
}

public struct RemoteSyncSettings: Codable, Equatable {
    public var version: Int = 1
    public var mode: SyncMode
    public var endpointURL: String

    public init(mode: SyncMode = .localOnly, endpointURL: String = "") {
        self.mode = mode
        self.endpointURL = endpointURL
    }
}

public struct LocalProjectItem: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct LocalProjectsState: Codable, Equatable {
    public var version: Int = 1
    public var items: [LocalProjectItem]

    public init(items: [LocalProjectItem]) {
        self.items = items
    }
}

/// Optional extension protocol for external sync backends (HTTP workbench, WebDAV, iCloud, Notion, Feishu).
public protocol RemoteTaskSyncAdapter: Sendable {
    func fetchSnapshot() async throws -> WorkbenchSnapshot
    func fetchDeliveries() async throws -> DeliveryStoreSnapshot
    func synchronizeTask(_ task: DeliveryTask, revision: Int) async throws -> DeliveryStoreSnapshot
    func deleteTask(_ id: String, revision: Int) async throws -> DeliveryStoreSnapshot
    func fetchDesktopState() async throws -> DesktopSnapshot
    func saveDesktopState(_ data: DesktopData, revision: Int) async throws -> DesktopSnapshot
}

public struct LocalProjectsStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func read(defaultName: String) throws -> [LocalProjectItem] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [LocalProjectItem(id: "default-project", name: defaultName)]
        }
        let decoded = try JSONDecoder().decode(LocalProjectsState.self, from: Data(contentsOf: url))
        guard decoded.version == 1 else {
            throw WorkbenchFailure.message("本地项目目录版本不支持，已保留原文件")
        }
        let valid = decoded.items.filter { !$0.id.isEmpty && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return valid.isEmpty ? [LocalProjectItem(id: "default-project", name: defaultName)] : valid
    }

    public func save(_ items: [LocalProjectItem]) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(LocalProjectsState(items: items))
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
