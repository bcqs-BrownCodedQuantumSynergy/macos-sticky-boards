import SwiftUI
import StickyCore

struct CategoryManagerView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var baseline: [TodoCategory]
    @State private var draft: [TodoCategory]
    @State private var replacements: [String: String] = [:]
    @State private var newName = ""
    @State private var error = ""
    @State private var deleting: TodoCategory?

    init(model: AppModel) {
        self.model = model
        _baseline = State(initialValue: model.todoCategoryCatalog)
        _draft = State(initialValue: model.todoCategoryCatalog)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("管理分类").font(StickyFont.bold(19))
            Text("分类名称使用英文。修改会在保存时一起生效。")
                .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)
            HStack(spacing: 8) {
                TextField("New category", text: $newName)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("新增分类名称")
                    .onSubmit(addCategory)
                Button("新增", action: addCategory)
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Divider()
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach($draft) { $entry in
                        HStack(spacing: 8) {
                            Circle().fill(TodoCategoryPalette.gradient(for: TodoCategoryPalette.accent(for: entry.colorKey, catalog: draft)))
                                .overlay(Circle().strokeBorder(Ink.muted.opacity(0.35), lineWidth: 0.5))
                                .frame(width: 11, height: 11).accessibilityHidden(true)
                            TextField("English name", text: $entry.name)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("分类名称：\(entry.name)")
                                .accessibilityIdentifier("todo-category-name-" + entry.id)
                            Text("\(itemCount(in: entry.id)) 项")
                                .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                                .frame(width: 34, alignment: .trailing)
                            Button { beginDeleting(entry) } label: {
                                Image(systemName: "trash").frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain).foregroundStyle(Ink.muted)
                            .help("删除分类")
                            .accessibilityLabel("删除分类：\(entry.name)")
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .frame(height: min(240, max(90, CGFloat(draft.count) * 35)))
            if !error.isEmpty {
                Text(error).font(StickyFont.regular(11)).foregroundStyle(Ink.unfinished)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存调整", action: save).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .font(StickyFont.regular(12))
        .padding(20).frame(width: 380).fixedSize(horizontal: false, vertical: true)
        .background(Ink.paper).foregroundStyle(Ink.main).tint(Ink.accent)
        .quietFocusAppearance()
        .sheet(item: $deleting) { entry in
            CategoryRemovalView(category: entry, choices: draft.filter { $0.id != entry.id },
                                itemCount: itemCount(in: entry.id)) { target in
                replacements[entry.id] = target
                draft.removeAll { $0.id == entry.id }
                deleting = nil
                error = ""
            }
        }
    }

    private func addCategory() {
        do {
            let name = try TodoCategoryRules.validatedName(newName)
            guard !draft.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame }) else {
                throw TodoFailure.message("这个分类名称已存在")
            }
            draft.append(TodoCategory(name: name))
            newName = ""; error = ""
        } catch { self.error = error.localizedDescription }
    }

    private func beginDeleting(_ entry: TodoCategory) {
        guard draft.count > 1 else { error = "请至少保留一个分类"; return }
        deleting = entry
    }

    private func itemCount(in categoryID: String) -> Int {
        let source = Dictionary(uniqueKeysWithValues: baseline.map { ($0.name.lowercased(), $0.id) })
        return model.todos.filter { item in
            guard var id = source[item.category.lowercased()] else { return false }
            var seen = Set<String>()
            while let replacement = replacements[id], seen.insert(id).inserted { id = replacement }
            return id == categoryID
        }.count
    }

    private func save() {
        do {
            try model.saveTodoCategories(baseline: baseline, updated: draft, replacements: replacements)
        } catch { self.error = error.localizedDescription }
    }
}

private struct CategoryRemovalView: View {
    let category: TodoCategory
    let choices: [TodoCategory]
    let itemCount: Int
    let remove: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var replacementID: String

    init(category: TodoCategory, choices: [TodoCategory], itemCount: Int, remove: @escaping (String) -> Void) {
        self.category = category; self.choices = choices; self.itemCount = itemCount; self.remove = remove
        _replacementID = State(initialValue: choices.first { $0.name.caseInsensitiveCompare("Tasks") == .orderedSame }?.id ?? choices.first?.id ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("删除分类？").font(StickyFont.bold(17))
            Text(category.name).font(StickyFont.regular(12))
            Text("此分类下的 \(itemCount) 项待办将移至所选分类，事项内容和完成状态保留。")
                .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            Picker("待办移至", selection: $replacementID) {
                ForEach(choices) { entry in Text(entry.name).tag(entry.id) }
            }
            .accessibilityLabel("删除分类的待办迁移去向")
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("删除分类") { remove(replacementID) }
                    .buttonStyle(.borderedProminent).tint(Ink.unfinished)
                    .disabled(replacementID.isEmpty)
            }
        }
        .font(StickyFont.regular(12))
        .padding(20).frame(width: 340).fixedSize(horizontal: false, vertical: true)
        .background(Ink.paper).foregroundStyle(Ink.main)
        .quietFocusAppearance()
    }
}
