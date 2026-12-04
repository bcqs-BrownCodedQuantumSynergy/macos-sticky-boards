import SwiftUI
import StickyCore

struct PolicyProjectEntry: Identifiable {
    var id: String
    var name: String
}

extension AppModel {
    var policyProjectChoices: [PolicyProjectEntry] {
        (taskBoards.policyProjects ?? [:]).map { PolicyProjectEntry(id: $0.key, name: $0.value) }
            .sorted { $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func savePolicyProjects(baseline: [String: String], updated: [String: String]) throws {
        guard !desktopJournalFailed else { throw TodoFailure.message("板块归属文件读取失败，原项目已保留") }
        guard (taskBoards.policyProjects ?? [:]) == baseline else { throw TodoFailure.message("项目目录已有变化，请重新打开管理项目") }
        let names = updated.values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard names.allSatisfy({ !$0.isEmpty && $0.count <= 100 }),
              Set(names.map { $0.lowercased() }).count == names.count else {
            throw TodoFailure.message("请填写不重复的项目名称，最多100字")
        }
        let removed = Set(baseline.keys).subtracting(updated.keys)
        var next = taskBoards
        next.policyProjects = updated.isEmpty ? nil : updated.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        for key in removed {
            next.policyResearchProjects = next.policyResearchProjects?.filter { $0.value != key }
            next.policyDailyProjects = next.policyDailyProjects?.filter { $0.value != key }
        }
        taskBoards = next
        noteDesktopChange()
        if desktopJournalFailed { throw TodoFailure.message(desktopSyncError) }
    }
}

struct PolicyProjectField: View {
    @ObservedObject var model: AppModel
    @Binding var selection: String
    @State private var managing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("所属项目").font(StickyFont.regular(11)).foregroundStyle(.secondary)
            Menu {
                Button("无所属项目") { selection = "" }
                ForEach(model.policyProjectChoices) { project in
                    Button(project.name) { selection = project.id }
                }
                Divider()
                Button("管理项目…") { managing = true }
            } label: {
                HStack {
                    Text(model.taskBoards.policyProjects?[selection] ?? "无所属项目")
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 9))
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(FrostedSurface(cornerRadius: 5))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .accessibilityLabel("政策研究工作所属项目")
            .accessibilityValue(model.taskBoards.policyProjects?[selection] ?? "无所属项目")
        }
        .sheet(isPresented: $managing) { PolicyProjectManager(model: model) }
        .onChange(of: model.taskBoards.policyProjects) { projects in
            if !selection.isEmpty && projects?[selection] == nil { selection = "" }
        }
    }
}

private struct PolicyProjectManager: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var baseline: [String: String]
    @State private var entries: [PolicyProjectEntry]
    @State private var newName = ""
    @State private var error = ""
    init(model: AppModel) {
        self.model = model
        _baseline = State(initialValue: model.taskBoards.policyProjects ?? [:])
        _entries = State(initialValue: model.policyProjectChoices)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("管理政策项目").font(StickyFont.bold(19))
            Text("项目目录独立于理论研究工作。移除项目时，相关政策研究工作改为无所属项目，任务保留。")
                .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)
            HStack {
                TextField("项目名称", text: $newName).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("新增政策项目名称").onSubmit(add)
                Button("添加", action: add).disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Divider()
            ScrollView {
                VStack(spacing: 8) {
                    if entries.isEmpty { Text("暂无项目，可在上方添加。").foregroundStyle(Ink.muted) }
                    ForEach($entries) { $entry in
                        HStack {
                            TextField("项目名称", text: $entry.name).textFieldStyle(.roundedBorder)
                                .accessibilityLabel("政策项目名称")
                            Button("移除") { let id = entry.id; entries.removeAll { $0.id == id } }
                        }
                    }
                }
            }.frame(height: 160)
            if !error.isEmpty { Text(error).foregroundStyle(Ink.unfinished).font(StickyFont.regular(11)) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存调整") {
                    do {
                        try model.savePolicyProjects(baseline: baseline, updated: Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.name) }))
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .font(StickyFont.regular(12)).padding(20).frame(width: 380)
        .background(Ink.paper).foregroundStyle(Ink.main).tint(Ink.accent).quietFocusAppearance()
    }
    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100 else { error = "请填写100字以内的项目名称"; return }
        guard !entries.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name.lowercased() }) else {
            error = "项目名称已存在"; return
        }
        entries.append(PolicyProjectEntry(id: "policy-" + UUID().uuidString.lowercased(), name: name))
        newName = ""; error = ""
    }
}
