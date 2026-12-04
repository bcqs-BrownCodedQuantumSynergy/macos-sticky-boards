import Foundation

/// Board placement is independent of original storage, task identity and calendar history.
public struct TaskBoards: Codable, Equatable {
    public var policyResearchIDs: [String]
    public var policyDailyIDs: [String]
    public var policyOrder: [String]
    public var policyDailyProjects: [String: String]? = nil
    public var policyResearchProjects: [String: String]? = nil
    public var policyProjects: [String: String]? = nil
    public var policyCatalogVersion: Int? = 1
    public init(policyResearchIDs: [String] = [], policyDailyIDs: [String] = [], policyOrder: [String] = []) {
        self.policyResearchIDs = policyResearchIDs; self.policyDailyIDs = policyDailyIDs; self.policyOrder = policyOrder
    }
    public func validate() throws {
        try DesktopData.validateOrder(policyResearchIDs)
        try DesktopData.validateOrder(policyDailyIDs)
        try DesktopData.validateOrder(policyOrder)
        guard [policyDailyProjects, policyResearchProjects, policyProjects].allSatisfy({ ($0 ?? [:]).allSatisfy { !$0.key.isEmpty && !$0.value.isEmpty } }) else {
            throw TodoFailure.message("政策研究工作关联格式有误")
        }
    }
    public mutating func coalescePolicyProjects() {
        let projects = policyProjects ?? [:]
        var aliases = [String: String](), canonical = [String: String](), names = [String: String]()
        for id in projects.keys.sorted() {
            let name = projects[id]!, key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let existing = names[key] { aliases[id] = existing }
            else { names[key] = id; canonical[id] = name }
        }
        policyProjects = canonical.isEmpty ? nil : canonical
        policyResearchProjects = policyResearchProjects?.mapValues { aliases[$0] ?? $0 }
        policyDailyProjects = policyDailyProjects?.mapValues { aliases[$0] ?? $0 }
    }
    public static func mergedMembership(base: [String], local: [String], remote: [String]) -> [String] {
        let b = Set(base), l = Set(local), r = Set(remote)
        return b.union(l).union(r).filter { id in
            l.contains(id) == b.contains(id) ? r.contains(id) : l.contains(id)
        }.sorted()
    }
}
