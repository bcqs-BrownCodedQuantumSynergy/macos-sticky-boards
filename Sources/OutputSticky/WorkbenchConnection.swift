import Foundation

/// Optional SSH connection owned by this app. Uses this Mac's SSH config/agent; no embedded keys.
@MainActor final class WorkbenchConnection {
    private var process: Process?
    private let configuration: URL
    init(support: URL) { configuration = support.appendingPathComponent("connection.json") }
    struct Configuration: Codable {
        let sshHost: String
        let remotePort: Int
    }
    func stop() { if process?.isRunning == true { process?.terminate() }; process = nil }
    func ensureConnected() async {
        guard !AppConfiguration.isFixture, AppConfiguration.baseURL == URL(string: "http://127.0.0.1:9527")!,
              let data = try? Data(contentsOf: configuration),
              let value = try? JSONDecoder().decode(Configuration.self, from: data),
              !value.sshHost.isEmpty, !value.sshHost.hasPrefix("-"),
              value.sshHost.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,64,95].contains($0) }),
              (1...65535).contains(value.remotePort), process?.isRunning != true else { return }
        // Reuse an already open workbench connection, including one managed outside this app.
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1; config.timeoutIntervalForResource = 1
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let url = URL(string: "http://127.0.0.1:9527/api/sticky-state")!
        if let (_, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 { return }
        let task = Process(); task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        task.arguments = ["-N", "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
                          "-o", "ConnectTimeout=5", "-o", "ExitOnForwardFailure=yes", "-o", "ServerAliveInterval=30",
                          "-o", "ServerAliveCountMax=2", "-L", "127.0.0.1:9527:127.0.0.1:\(value.remotePort)", value.sshHost]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice; task.standardError = FileHandle.nullDevice
        do { try task.run(); process = task } catch { return }
        for _ in 0..<8 {
            if let (_, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 { return }
            if !task.isRunning { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }
}
