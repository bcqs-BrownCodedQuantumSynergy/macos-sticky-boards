import SwiftUI
import StickyCore

/// Subtasks belong to the draft; saving/cancelling the parent applies to the whole detail form.
struct TodoSubtasksEditor: View {
    @ObservedObject var model: AppModel
    @StateObject private var formatController = RichTextFormatController()

    private var orderedSubtasks: [TodoSubtask] {
        let subtasks = model.todoDraft.subtasks
        return subtasks.filter { !$0.completed } + subtasks.filter(\.completed)
    }

    private func titleBinding(for subtask: TodoSubtask) -> Binding<String> {
        Binding(
            get: { model.todoDraft.subtasks.first { $0.id == subtask.id }?.title ?? subtask.title },
            set: { title in
                guard let index = model.todoDraft.subtasks.firstIndex(where: { $0.id == subtask.id }) else { return }
                model.todoDraft.subtasks[index].title = title
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("子待办").font(StickyFont.bold(12))
                if !model.todoDraft.subtasks.isEmpty {
                    Text(StickyFont.plainAttributed("已完成 \(model.todoDraft.subtasks.filter(\.completed).count) / \(model.todoDraft.subtasks.count)", size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                RichFormatButtons(controller: formatController)
            }
            if !model.todoDraft.subtasks.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(orderedSubtasks) { subtask in
                            HStack(spacing: 8) {
                                Button {
                                    guard let index = model.todoDraft.subtasks.firstIndex(where: { $0.id == subtask.id }) else { return }
                                    let completed = model.todoDraft.subtasks[index].completed
                                    model.todoDraft.subtasks[index].setCompleted(!completed, at: Date())
                                } label: {
                                    Label(subtask.completed ? "已完成" : "未完成",
                                          systemImage: subtask.completed ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(subtask.completed ? Ink.completed : Ink.muted)
                                        .font(StickyFont.regular(11))
                                        .frame(width: 70, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(subtask.completed ? "已完成" : "未完成")子待办：\(RichTaskText.plainText(subtask.title))")
                                RichSingleLineField(
                                    placeholder: "子待办内容",
                                    text: titleBinding(for: subtask),
                                    controller: formatController,
                                    accessibilityLabel: "子待办内容：\(RichTaskText.plainText(subtask.title))"
                                )
                                Button {
                                    model.removeDraftSubtask(id: subtask.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .frame(width: 25, height: 26)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Ink.muted)
                                .help("删除子待办")
                                .accessibilityLabel("删除子待办：\(RichTaskText.plainText(subtask.title))")
                            }
                            .contextMenu {
                                Button("删除子待办", role: .destructive) {
                                    model.removeDraftSubtask(id: subtask.id)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: min(CGFloat(model.todoDraft.subtasks.count) * 33 + 4, 170))
            }
            HStack(spacing: 8) {
                RichSingleLineField(
                    placeholder: "新建子待办",
                    text: $model.todoDraft.newSubtaskTitle,
                    controller: formatController,
                    accessibilityLabel: "新建子待办",
                    onSubmit: { model.appendDraftSubtask() }
                )
                Button(action: model.appendDraftSubtask) {
                    Label("添加", systemImage: "plus")
                }
                .disabled(RichTaskText.plainText(model.todoDraft.newSubtaskTitle).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || model.todoDraft.subtasks.count >= 1000)
                .accessibilityLabel("添加子待办")
            }
            Text("子待办的编辑和删除随待办一起保存。")
                .font(StickyFont.regular(10)).foregroundStyle(.secondary)
        }
    }
}
