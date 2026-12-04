import SwiftUI
import StickyCore

struct PolicyItem: Identifiable {
    var research: DeliveryTask?
    var daily: TodoItem?
    var id: String { research.map { "research/" + $0.id } ?? "daily/" + daily!.id }
    var title: String { research?.title ?? daily!.title }
    var completed: Bool { research?.completed ?? daily!.completed }
    var completionDay: String { research?.completionDay ?? daily?.completedAt.map { WorkbenchDate.key($0) } ?? "" }
}

extension AppModel {
    var policyItems: [PolicyItem] {
        let values = tasks.filter { taskBoards.policyResearchIDs.contains($0.id) }.map { PolicyItem(research: $0) }
            + orderedTodos(todos.filter { taskBoards.policyDailyIDs.contains($0.id) }).map { PolicyItem(daily: $0) }
        return TaskOrder.scheduled(TaskOrder.arrange(values, using: taskBoards.policyOrder),
            completed: { $0.completed }, deadline: { _ in "" }, completionDay: { $0.completionDay })
    }
    func placePolicy(researchID: String? = nil, dailyID: String? = nil, enabled: Bool = true) {
        guard !desktopJournalFailed else { desktopSyncError = "板块归属文件读取失败，请核对多机同步"; return }
        if let id = researchID {
            taskBoards.policyResearchIDs.removeAll { $0 == id }
            if enabled { taskBoards.policyResearchIDs.append(id) }
        }
        if let id = dailyID {
            taskBoards.policyDailyIDs.removeAll { $0 == id }
            if enabled { taskBoards.policyDailyIDs.append(id) }
        }
        noteDesktopChange()
    }
    func movePolicy(_ source: String, to target: String) {
        guard !desktopJournalFailed,
              let a = policyItems.first(where: { $0.id == source }), let b = policyItems.first(where: { $0.id == target }),
              a.completed == b.completed, !a.completed || a.completionDay == b.completionDay else { return }
        taskBoards.policyOrder = TaskOrder.moving(source, to: target, in: policyItems.map(\.id))
        noteDesktopChange()
    }
    func editPolicy(_ item: PolicyItem) {
        if let task = item.research { beginEditing(task) }
        else if let task = item.daily { beginEditingTodo(task) }
    }
    func togglePolicy(_ item: PolicyItem) {
        if let task = item.research { Task { await toggleCompletion(task) } }
        else if let task = item.daily { toggleTodo(task) }
    }
}

struct PolicyView: View {
    @ObservedObject var model: AppModel
    @State private var filter: TaskStatusFilter = .all
    private var visible: [PolicyItem] { model.policyItems.filter { filter.includes(completed: $0.completed) } }
    private var policyTitle: String { model.boardPreferences.title(for: .policy) }
    private var researchTitle: String { model.boardPreferences.title(for: .research) }
    private var dailyTitle: String { model.boardPreferences.title(for: .daily) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(policyTitle).subtleDepth().font(StickyFont.bold(12)).fixedSize()
                Spacer(minLength: 0)
                Button { Task { await model.beginAddingWithLatestChoices(policy: true) } } label: {
                    Label("新增任务", systemImage: "plus")
                }
                .buttonStyle(PrimaryButton()).fixedSize()
                .disabled(model.saving || model.researchReadFailed || model.desktopJournalFailed)
                .accessibilityLabel("新增\(policyTitle)")
            }
            .overlay { CompactFilter(title: "\(policyTitle)状态", options: [TaskStatusFilter.all, .unfinished, .completed], selection: $filter) }
            .padding(.horizontal, 14).padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if visible.isEmpty {
                        Text("暂无\(filter == .all ? "" : filter.rawValue)\(policyTitle)，点击“新增任务”添加。")
                            .font(StickyFont.regular(12)).foregroundStyle(Ink.muted)
                    }
                    ReorderableTaskRows(items: visible, enabled: !model.saving && !model.researchReadFailed && !model.todoReadFailed && !model.desktopJournalFailed,
                                        move: { model.movePolicy($0, to: $1) }) { item, number in
                        HStack(spacing: 6) {
                            number
                            Button { model.togglePolicy(item) } label: { TaskCompletionMark(completed: item.completed) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(item.completed ? "已完成，标为未完成" : "未完成，标为已完成")：\(RichTaskText.plainText(item.title))")
                            Button { model.editPolicy(item) } label: {
                                Text(StickyFont.attributed(item.title, size: 11)).strikethrough(item.completed).subtleDepth()
                                    .foregroundStyle(item.completed ? Ink.muted : Ink.main)
                                    .lineLimit(1).truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(RichTaskText.plainText(item.title) + "\n点击编辑，拖动排序")
                        }
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(FrostedSurface())
                        .disabled(model.saving || (item.research != nil ? model.researchReadFailed : model.todoReadFailed))
                        .contextMenu {
                            Button("编辑") { model.editPolicy(item) }
                            Button(item.completed ? "标为未完成" : "标为已完成") { model.togglePolicy(item) }
                            if let task = item.research {
                                Button("移回\(researchTitle)") { model.placePolicy(researchID: task.id, enabled: false) }
                            } else if let task = item.daily {
                                Button("移回\(dailyTitle)") { model.placePolicy(dailyID: task.id, enabled: false) }
                                Button("删除", role: .destructive) { model.deleteTodo(task) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 6)
            }
        }
        .onChange(of: model.editingTask) { showing in
            if !showing && model.editingPolicy && model.editingNewTask { filter = .all }
        }
    }
}
